#!/usr/bin/env python3
"""Small Gmail IMAP helper for the Omarchy Gmail widget.

It uses an app password, never OAuth.  The password is supplied by the
widget for each operation and is not written to the state file.
"""

from __future__ import annotations

import argparse
import email
import email.header
import email.utils
import html as html_lib
import imaplib
import json
import re
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional

HOST = "imap.gmail.com"
PORT = 993


def output(value: Dict[str, Any]) -> None:
    print(json.dumps(value, ensure_ascii=False))


def load_state(path: Path) -> Dict[str, Any]:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError, OSError):
        return {}


def save_state(path: Path, state: Dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(path)


def decode_header(value: Optional[str]) -> str:
    if not value:
        return ""
    parts = email.header.decode_header(value)
    result = []
    for part, charset in parts:
        if isinstance(part, bytes):
            result.append(part.decode(charset or "utf-8", errors="replace"))
        else:
            result.append(part)
    return "".join(result)


def html_to_text(value: str) -> str:
    value = re.sub(r"(?is)<(script|style).*?>.*?</\1>", " ", value)
    value = re.sub(r"(?i)<br\s*/?>", "\n", value)
    value = re.sub(r"(?i)</(p|div|li|tr|h[1-6])\s*>", "\n", value)
    value = re.sub(r"<[^>]+>", " ", value)
    value = html_lib.unescape(value)
    return re.sub(r"[ \t]+", " ", re.sub(r"\n{3,}", "\n\n", value)).strip()


def connect(args: argparse.Namespace) -> imaplib.IMAP4_SSL:
    if not args.email or not args.password:
        raise RuntimeError("Set your Gmail address and app password first")
    client = imaplib.IMAP4_SSL(HOST, PORT)
    client.login(args.email, args.password)
    return client


def search_criteria(query: str) -> str:
    query = (query or "").lower()
    criteria = ["UNSEEN"] if "is:unread" in query else ["ALL"]
    if "is:starred" in query:
        criteria.append("FLAGGED")
    return "(" + " ".join(criteria) + ")"


def uids(client: imaplib.IMAP4_SSL, query: str) -> List[bytes]:
    status, data = client.uid("search", None, search_criteria(query))
    if status != "OK":
        raise RuntimeError("Could not search the Gmail inbox")
    return (data[0] or b"").split()


def fetch_message(client: imaplib.IMAP4_SSL, uid: bytes, full: bool = False) -> Dict[str, Any]:
    fields = "(RFC822)" if full else "(BODY.PEEK[HEADER] BODY.PEEK[TEXT])"
    status, data = client.uid("fetch", uid, fields)
    if status != "OK":
        raise RuntimeError("Could not read message")
    raw = b""
    for item in data:
        if not isinstance(item, tuple):
            continue
        descriptor = item[0].upper()
        if (full and b"RFC822" in descriptor) or (not full and b"HEADER" in descriptor):
            raw = item[1]
            break
    message = email.message_from_bytes(raw)
    body = ""
    if full:
        html_body = ""
        if message.is_multipart():
            plain_body = ""
            for part in message.walk():
                if part.get_content_type() == "text/plain" and not part.get("Content-Disposition", "").startswith("attachment"):
                    payload = part.get_payload(decode=True)
                    if isinstance(payload, bytes) and not plain_body:
                        plain_body = payload.decode(part.get_content_charset() or "utf-8", errors="replace")
                if part.get_content_type() == "text/html" and not html_body:
                    payload = part.get_payload(decode=True)
                    if isinstance(payload, bytes):
                        html_body = payload.decode(part.get_content_charset() or "utf-8", errors="replace")
            body = plain_body
            if len(body.strip()) < 40 and html_body:
                body = html_to_text(html_body)
        else:
            payload = message.get_payload(decode=True)
            if isinstance(payload, bytes):
                raw_body = payload.decode(message.get_content_charset() or "utf-8", errors="replace")
                body = raw_body if message.get_content_type() == "text/plain" else html_to_text(raw_body)
        if not body and html_body:
            body = html_to_text(html_body)
    sender = decode_header(message.get("From") or message.get("Reply-To"))
    subject = decode_header(message.get("Subject")) or "(no subject)"
    date = decode_header(message.get("Date") or message.get("Received"))
    return {
        "id": uid.decode(),
        "threadId": uid.decode(),
        "from": sender,
        "subject": subject,
        "date": date,
        "snippet": re.sub(r"\s+", " ", body).strip()[:240],
        "body": body,
    }


def status(args: argparse.Namespace) -> None:
    client = connect(args)
    try:
        client.select("INBOX", readonly=True)
        found = uids(client, args.query)
        selected = found[-args.max_messages:][::-1]
        messages = [fetch_message(client, uid) for uid in selected]
        state = load_state(Path(args.state_file))
        old = set(str(value) for value in state.get("recent_ids", []))
        ids = [item["id"] for item in messages]
        new_ids = [value for value in ids if value not in old] if old else []
        state.update({"recent_ids": ids, "account_email": args.email})
        save_state(Path(args.state_file), state)
        output({"authenticated": True, "accountEmail": args.email, "unreadCount": len(found),
                "messages": messages, "messageIds": ids, "newIds": new_ids})
    finally:
        try:
            client.logout()
        except Exception:
            pass


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["login", "logout", "status", "message", "mark-read"])
    parser.add_argument("--state-file", required=True)
    parser.add_argument("--email", default="")
    parser.add_argument("--password", default="")
    parser.add_argument("--query", default="in:inbox is:unread")
    parser.add_argument("--max-messages", type=int, default=10)
    parser.add_argument("--message-id", default="")
    args = parser.parse_args()
    try:
        if args.action == "logout":
            path = Path(args.state_file)
            if path.exists():
                path.unlink()
            output({"authenticated": False})
            return
        if args.action == "status":
            status(args)
            return
        client = connect(args)
        try:
            if args.action == "login":
                output({"authenticated": True, "accountEmail": args.email})
            elif args.action == "message":
                client.select("INBOX", readonly=True)
                output(fetch_message(client, args.message_id.encode(), full=True))
            elif args.action == "mark-read":
                client.select("INBOX")
                result, _ = client.uid("store", args.message_id.encode(), "+FLAGS", "(\\Seen)")
                if result != "OK":
                    raise RuntimeError("Could not mark message as read")
                output({"ok": True})
        finally:
            try:
                client.logout()
            except Exception:
                pass
    except Exception as exc:
        output({"error": str(exc), "authenticated": False})


if __name__ == "__main__":
    main()
