#!/usr/bin/env python3
"""Gmail helper for Omarchy 4.

This helper implements a minimal desktop OAuth flow and a few Gmail API calls:
login, status, message, mark-read, and logout.

Required Google setup:
1. Enable the Gmail API in Google Cloud.
2. Create an OAuth client of type Desktop app.
3. Put the client ID and optional client secret into the plugin settings.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import html
import http.server
import json
import os
import secrets
import socket
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional

AUTH_ENDPOINT = "https://accounts.google.com/o/oauth2/v2/auth"
TOKEN_ENDPOINT = "https://oauth2.googleapis.com/token"
GMAIL_API = "https://gmail.googleapis.com/gmail/v1"
USERINFO_ENDPOINT = "https://gmail.googleapis.com/gmail/v1/users/me/profile"
SCOPES = "https://www.googleapis.com/auth/gmail.modify"
REDIRECT_HOST = "127.0.0.1"
REDIRECT_PORT = 8765


def eprint(*args: object) -> None:
    print(*args, file=sys.stderr)


def json_out(obj: Dict[str, Any]) -> None:
    print(json.dumps(obj, ensure_ascii=False))


def ensure_parent(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)


def load_state(path: Path) -> Dict[str, Any]:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {}
    except Exception:
        return {}


def save_state(path: Path, state: Dict[str, Any]) -> None:
    ensure_parent(path)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    tmp.replace(path)


def base64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def sha256(data: str) -> str:
    return hashlib.sha256(data.encode("ascii")).digest()


def request_json(
    url: str,
    method: str = "GET",
    token: Optional[str] = None,
    params: Optional[Dict[str, Any]] = None,
    data: Optional[Dict[str, Any]] = None,
    headers: Optional[Dict[str, str]] = None,
) -> Dict[str, Any]:
    if params:
      query = urllib.parse.urlencode(params, doseq=True)
      url = url + ("&" if "?" in url else "?") + query
    body = None
    req_headers = {"Accept": "application/json"}
    if token:
        req_headers["Authorization"] = f"Bearer {token}"
    if headers:
        req_headers.update(headers)
    if data is not None:
        body = json.dumps(data).encode("utf-8")
        req_headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=body, headers=req_headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as res:
            raw = res.read().decode("utf-8")
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as exc:
        try:
            payload = exc.read().decode("utf-8")
            return {"error": payload or exc.reason, "status": exc.code}
        except Exception:
            return {"error": str(exc), "status": exc.code}


def refresh_access_token(client_id: str, client_secret: str, refresh_token: str) -> Dict[str, Any]:
    payload = {
        "client_id": client_id,
        "grant_type": "refresh_token",
        "refresh_token": refresh_token,
    }
    if client_secret:
        payload["client_secret"] = client_secret
    req = urllib.request.Request(
        TOKEN_ENDPOINT,
        data=urllib.parse.urlencode(payload).encode("utf-8"),
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as res:
            return json.loads(res.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        return {"error": exc.read().decode("utf-8"), "status": exc.code}


def exchange_code(client_id: str, client_secret: str, code: str, code_verifier: str) -> Dict[str, Any]:
    payload = {
        "client_id": client_id,
        "code": code,
        "code_verifier": code_verifier,
        "grant_type": "authorization_code",
        "redirect_uri": f"http://{REDIRECT_HOST}:{REDIRECT_PORT}/callback",
    }
    if client_secret:
        payload["client_secret"] = client_secret
    req = urllib.request.Request(
        TOKEN_ENDPOINT,
        data=urllib.parse.urlencode(payload).encode("utf-8"),
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as res:
            return json.loads(res.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        return {"error": exc.read().decode("utf-8"), "status": exc.code}


def access_token_for(state_path: Path, client_id: str, client_secret: str) -> Dict[str, Any]:
    state = load_state(state_path)
    refresh_token = state.get("refresh_token")
    if not refresh_token:
        return {"error": "not_authenticated"}

    expires_at = int(state.get("expires_at") or 0)
    access_token = state.get("access_token")
    if access_token and expires_at > int(time.time()) + 60:
        return {"access_token": access_token, "state": state}

    token = refresh_access_token(client_id, client_secret, refresh_token)
    if token.get("error"):
        return token

    access_token = token.get("access_token")
    if not access_token:
        return {"error": "refresh failed"}

    state["access_token"] = access_token
    state["expires_at"] = int(time.time()) + int(token.get("expires_in") or 3600)
    if token.get("refresh_token"):
        state["refresh_token"] = token["refresh_token"]
    save_state(state_path, state)
    return {"access_token": access_token, "state": state}


def decode_base64url(value: str) -> str:
    padding = "=" * (-len(value) % 4)
    return base64.urlsafe_b64decode((value + padding).encode("ascii")).decode("utf-8", errors="replace")


def header_value(headers: List[Dict[str, str]], name: str) -> str:
    wanted = name.lower()
    for item in headers:
        if str(item.get("name", "")).lower() == wanted:
            return item.get("value", "")
    return ""


def walk_parts(part: Dict[str, Any]) -> List[Dict[str, Any]]:
    parts = [part]
    for child in part.get("parts") or []:
        parts.extend(walk_parts(child))
    return parts


def extract_text_payload(message: Dict[str, Any]) -> str:
    payload = message.get("payload") or {}
    parts = walk_parts(payload) if payload else []
    chosen = None
    for part in parts:
        mime = str(part.get("mimeType") or "")
        if mime == "text/plain" and part.get("body", {}).get("data"):
            chosen = part
            break
    if chosen is None:
        for part in parts:
            mime = str(part.get("mimeType") or "")
            if mime == "text/html" and part.get("body", {}).get("data"):
                chosen = part
                break
    if chosen is None:
        body = (payload.get("body") or {}).get("data")
        if body:
            return decode_base64url(body)
        return ""

    body = (chosen.get("body") or {}).get("data")
    if not body:
        return ""
    text = decode_base64url(body)
    if chosen.get("mimeType") == "text/html":
        return html.unescape(text)
    return text


def gmail_list(token: str, query: str, max_messages: int) -> Dict[str, Any]:
    params = {
        "maxResults": max_messages,
        "q": query,
        "labelIds": "INBOX",
    }
    listing = request_json(f"{GMAIL_API}/users/me/messages", token=token, params=params)
    if listing.get("error"):
        return listing

    messages: List[Dict[str, Any]] = []
    ids: List[str] = []
    for item in listing.get("messages") or []:
        msg_id = str(item.get("id") or "")
        if not msg_id:
            continue
        full = request_json(
            f"{GMAIL_API}/users/me/messages/{urllib.parse.quote(msg_id)}",
            token=token,
            params={"format": "metadata", "metadataHeaders": ["From", "Subject", "Date"]},
        )
        if full.get("error"):
            continue
        headers = ((full.get("payload") or {}).get("headers") or [])
        messages.append({
            "id": msg_id,
            "threadId": str(full.get("threadId") or ""),
            "from": header_value(headers, "From"),
            "subject": header_value(headers, "Subject") or "(no subject)",
            "date": header_value(headers, "Date"),
            "snippet": str(full.get("snippet") or ""),
        })
        ids.append(msg_id)

    profile = request_json(f"{USERINFO_ENDPOINT}", token=token)
    if profile.get("error"):
        profile = {}

    return {
        "authenticated": True,
        "accountEmail": profile.get("emailAddress") or "",
        "messages": messages,
        "messageIds": ids,
        "unreadCount": len(messages),
    }


def gmail_message(token: str, message_id: str) -> Dict[str, Any]:
    full = request_json(
        f"{GMAIL_API}/users/me/messages/{urllib.parse.quote(message_id)}",
        token=token,
        params={"format": "full"},
    )
    if full.get("error"):
        return full
    headers = ((full.get("payload") or {}).get("headers") or [])
    return {
        "id": message_id,
        "threadId": str(full.get("threadId") or ""),
        "from": header_value(headers, "From"),
        "subject": header_value(headers, "Subject") or "(no subject)",
        "date": header_value(headers, "Date"),
        "snippet": str(full.get("snippet") or ""),
        "body": extract_text_payload(full),
    }


def gmail_mark_read(token: str, message_id: str) -> Dict[str, Any]:
    result = request_json(
        f"{GMAIL_API}/users/me/messages/{urllib.parse.quote(message_id)}/modify",
        method="POST",
        token=token,
        data={"removeLabelIds": ["UNREAD"]},
    )
    if result.get("error"):
        return result
    return {"ok": True}


def command_login(args: argparse.Namespace) -> int:
    state_path = Path(args.state_file)
    ensure_parent(state_path)
    if not args.client_id:
        json_out({"error": "client_id required"})
        return 1

    code_verifier = base64url(secrets.token_bytes(32))
    code_challenge = base64url(sha256(code_verifier))
    auth_params = {
        "client_id": args.client_id,
        "redirect_uri": f"http://{REDIRECT_HOST}:{REDIRECT_PORT}/callback",
        "response_type": "code",
        "scope": SCOPES,
        "access_type": "offline",
        "prompt": "consent",
        "code_challenge": code_challenge,
        "code_challenge_method": "S256",
    }
    auth_url = AUTH_ENDPOINT + "?" + urllib.parse.urlencode(auth_params)

    holder: Dict[str, Any] = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # type: ignore[override]
            parsed = urllib.parse.urlparse(self.path)
            if parsed.path != "/callback":
                self.send_response(404)
                self.end_headers()
                self.wfile.write(b"Not found")
                return
            query = urllib.parse.parse_qs(parsed.query)
            holder["code"] = query.get("code", [""])[0]
            holder["error"] = query.get("error", [""])[0]
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(
                b"<html><body><h3>Gmail login complete</h3>"
                b"<p>You can close this window and return to Omarchy.</p></body></html>"
            )

        def log_message(self, format: str, *args: object) -> None:  # type: ignore[override]
            return

    server = http.server.HTTPServer((REDIRECT_HOST, REDIRECT_PORT), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()

    opened = webbrowser.open(auth_url, new=1, autoraise=True)
    if not opened:
      print(auth_url)
      eprint("Open the URL above in your browser.")

    start = time.time()
    while time.time() - start < 600:
        if holder.get("error"):
            server.shutdown()
            json_out({"error": holder["error"]})
            return 1
        if holder.get("code"):
            break
        time.sleep(0.2)

    server.shutdown()
    code = holder.get("code")
    if not code:
        json_out({"error": "login timed out"})
        return 1

    token = exchange_code(args.client_id, args.client_secret or "", code, code_verifier)
    if token.get("error"):
        json_out({"error": token.get("error"), "status": token.get("status")})
        return 1

    state = load_state(state_path)
    state["access_token"] = token.get("access_token")
    state["refresh_token"] = token.get("refresh_token", state.get("refresh_token"))
    state["expires_at"] = int(time.time()) + int(token.get("expires_in") or 3600)
    save_state(state_path, state)

    token_state = access_token_for(state_path, args.client_id, args.client_secret or "")
    if token_state.get("error"):
        json_out({"error": token_state.get("error")})
        return 1
    profile = request_json(f"{USERINFO_ENDPOINT}", token=token_state["access_token"])
    if profile.get("error"):
        profile = {}
    if profile.get("emailAddress"):
        state["account_email"] = profile["emailAddress"]
        save_state(state_path, state)
    json_out({
        "ok": True,
        "authenticated": True,
        "accountEmail": state.get("account_email") or profile.get("emailAddress") or "",
    })
    return 0


def command_status(args: argparse.Namespace) -> int:
    state_path = Path(args.state_file)
    auth = access_token_for(state_path, args.client_id, args.client_secret or "")
    if auth.get("error"):
        json_out({
            "authenticated": False,
            "needsLogin": True,
            "error": "Sign in to Gmail.",
            "messages": [],
            "messageIds": [],
            "unreadCount": 0,
        })
        return 0

    token = str(auth["access_token"])
    previous_state = load_state(state_path)
    previous_ids = list(previous_state.get("recent_ids") or [])
    listing = gmail_list(token, args.query, args.max_messages)
    if listing.get("error"):
        json_out({
            "authenticated": False,
            "needsLogin": False,
            "error": listing.get("error"),
            "messages": [],
            "messageIds": [],
            "unreadCount": 0,
        })
        return 0

    ids = list(listing.get("messageIds") or [])
    new_ids = [msg_id for msg_id in ids if msg_id not in previous_ids]
    state = load_state(state_path)
    state["recent_ids"] = ids
    state["account_email"] = listing.get("accountEmail") or state.get("account_email") or ""
    save_state(state_path, state)

    json_out({
        "authenticated": True,
        "accountEmail": listing.get("accountEmail") or "",
        "messages": listing.get("messages") or [],
        "messageIds": ids,
        "newIds": new_ids,
        "unreadCount": listing.get("unreadCount") or 0,
    })
    return 0


def command_message(args: argparse.Namespace) -> int:
    state_path = Path(args.state_file)
    auth = access_token_for(state_path, args.client_id, args.client_secret or "")
    if auth.get("error"):
        json_out({"error": "Sign in to Gmail."})
        return 0
    token = str(auth["access_token"])
    result = gmail_message(token, args.message_id)
    json_out(result)
    return 0


def command_mark_read(args: argparse.Namespace) -> int:
    state_path = Path(args.state_file)
    auth = access_token_for(state_path, args.client_id, args.client_secret or "")
    if auth.get("error"):
        json_out({"error": "Sign in to Gmail."})
        return 0
    token = str(auth["access_token"])
    result = gmail_mark_read(token, args.message_id)
    json_out(result)
    return 0


def command_logout(args: argparse.Namespace) -> int:
    state_path = Path(args.state_file)
    try:
        state_path.unlink()
    except FileNotFoundError:
        pass
    json_out({"ok": True})
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)

    def add_common(p: argparse.ArgumentParser) -> None:
        p.add_argument("--state-file", required=True)
        p.add_argument("--client-id", default="")
        p.add_argument("--client-secret", default="")

    p = sub.add_parser("login")
    add_common(p)
    p.set_defaults(func=command_login)

    p = sub.add_parser("status")
    add_common(p)
    p.add_argument("--query", default="in:inbox is:unread")
    p.add_argument("--max-messages", type=int, default=10)
    p.set_defaults(func=command_status)

    p = sub.add_parser("message")
    add_common(p)
    p.add_argument("--message-id", required=True)
    p.set_defaults(func=command_message)

    p = sub.add_parser("mark-read")
    add_common(p)
    p.add_argument("--message-id", required=True)
    p.set_defaults(func=command_mark_read)

    p = sub.add_parser("logout")
    add_common(p)
    p.set_defaults(func=command_logout)

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
