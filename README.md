# Gmail Inbox for Omarchy 4

This plugin adds:

- Gmail sign-in via IMAP
- unread mail badge in the bar
- desktop notifications for new mail
- inbox preview and message reading

## What you need

You need Gmail two-step verification enabled and a Google app password. Create it at
Google Account → Security → 2-Step Verification → App passwords.

The plugin uses these settings:

- `email`
- `appPassword`
- `query` for the Gmail search filter
- `pollIntervalSec`
- `maxMessages`

## Install

This plugin lives in:

`~/.config/omarchy/plugins/pumbah.gmail/`

After adding it, rescan plugins or restart the shell.

## Notes

- Login uses Gmail IMAP over TLS (`imap.gmail.com:993`).
- The app password is never written to the plugin state file.
- New mail notifications are based on message IDs seen in the last poll.

If you want, I can also turn this into a proper git repo with install instructions and a small settings panel for the OAuth fields.
