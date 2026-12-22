# Nova — Privacy Policy

Last updated: December 2026

## Summary

Nova generates all AI replies on your device. Your conversations, photos,
documents and voice input never leave your phone. Nova has no accounts, no
analytics, no advertising, and no tracking of any kind.

## What data Nova processes, and where

| Data | Where it goes |
|---|---|
| Chat messages | Generated replies are computed on-device. Stored only in a local database on your phone. |
| Photos you share | Processed on-device by the vision model. Never uploaded. |
| Documents you import | Indexed on-device. Never uploaded. |
| Voice input | Transcribed by Android's on-device speech recognizer. Never uploaded by Nova. |
| Web searches | Only when you ask Nova to search: the search query goes to DuckDuckGo (duckduckgo.com), which does not log or profile searches. Nothing else is sent. |
| Reminders | Scheduled locally as system notifications. Never uploaded. |

## Network access

Nova uses the network only for:

1. **Downloading AI models** (once per model, from huggingface.co — the
   download is anonymous and carries no user data)
2. **Web searches you explicitly ask for** (query text only, to DuckDuckGo)

No other connections are made. There are no analytics, crash-reporting
SDKs, or advertising SDKs in the app.

## Optional cloud backend

If you open Settings and enter your own Google Gemini API key, you can
switch inference to Google's cloud. In that mode your messages are sent to
Google's API under your own account and Google's terms. This mode is off by
default and is never enabled automatically. Your API key is stored only on
your device.

## Data retention and deletion

All data lives on your device. Clearing the app's storage (Android Settings
→ Apps → Nova → Storage → Clear data) or uninstalling the app permanently
deletes every conversation, document index, model file and setting.

## Children

Nova has no age-restricted content of its own and collects no data from
anyone, including children.

## Changes

This policy is versioned with the app source code. Material changes are
announced in the release notes.

## Contact

Open an issue at https://github.com/MartinConstantineau-code/genai-assistant
