# Gmail Inbox for Omarchy 4

This plugin adds:

- Gmail sign-in via Google OAuth
- unread mail badge in the bar
- desktop notifications for new mail
- inbox preview and message reading

## What you need

You must create a Google Cloud OAuth client of type "Desktop app" and enable the Gmail API.

The plugin uses these settings:

- `clientId`
- `clientSecret` if your OAuth client requires one
- `query` for the Gmail search filter
- `pollIntervalSec`
- `maxMessages`

## Install

This plugin lives in:

`~/.config/omarchy/plugins/pumbah.gmail/`

After adding it, rescan plugins or restart the shell.

## Notes

- First login opens the browser to Google's consent screen.
- Mail data is fetched via the Gmail API, not IMAP.
- New mail notifications are based on message IDs seen in the last poll.

If you want, I can also turn this into a proper git repo with install instructions and a small settings panel for the OAuth fields.
