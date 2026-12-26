# GenAI Assistant

A native Android AI assistant — Kotlin + Jetpack Compose — featuring
on-device text chat, optional cloud Gemini fallback, photo analysis,
customizable assistant modes, and opt-in cloud-synced conversation history.

## Features

- **On-device text and photo chat first** — download Qwen2-VL once (~1.7 GB) and
  LiteRT-LM streams replies locally, even without network; Gemini is the
  fallback when local inference cannot complete
- **Cloud Gemini fallback** — optional `GEMINI_API_KEY` enables cloud text
  replies and photo analysis when local inference is unavailable or fails
- **Photo analysis** — attach images from the gallery or capture with the
  camera; images travel with the conversation as vision context
- **Assistant modes** — General / Concise / Creative / Tutor / Coder, each
  with its own system instruction (brain icon in the top bar); applies to
  new conversations, persisted in DataStore
- **Conversation management** — drawer list, auto-titles from the first
  message, delete, full local history
- **Cloud sync** — optional Google sign-in syncs conversations to
  Firestore (`users/{uid}/conversations/...`), union-merged across devices
- **Encrypted backup** — Settings exports a user-chosen-passphrase backup of
  conversations, image attachments and non-secret settings, with validated
  non-destructive restore

## Setup

### 1. On-device model (recommended)

Open Settings in the app and download the local Qwen2-VL model once (~1.7 GB).
The download can be cancelled and resumed; size and SHA-256 integrity are
verified before use. It is stored in app-private storage and used for text
chat before any cloud request.

### 2. Gemini API key (optional cloud fallback)

Copy `.env.example` to `.env` and set your key:

```
GEMINI_API_KEY=your-key-here
```

In AI Studio the key is injected automatically from the Secrets panel.
Without it the app still runs: text and image chat can use the downloaded on-device
model; cloud-only failures explain what remains unavailable.

### 3. Cloud sync (optional)

Cloud sync needs a Firebase project:

1. Create a project at <https://console.firebase.google.com>, add an
   Android app with this package name: `com.aistudio.genaiassistant.mckrqp`
2. Download `google-services.json` into `app/`
3. Enable **Authentication → Google** and **Firestore Database**
4. Firestore rules for private per-user data:

```
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /users/{uid}/{document=**} {
      allow read, write: if request.auth != null && request.auth.uid == uid;
    }
  }
}
```

Then toggle Cloud sync in the app's Settings — it signs you in with
Google (Credential Manager) and syncs on every change.

The chat itself never requires Firebase — only cloud sync does.

## Architecture

```
ai/GeminiService.kt        REST+SSE streaming against the Gemini Developer API
ondevice/OnDeviceEngine.kt LiteRT-LM local model download + streaming inference
data/AssistantMode.kt      mode presets + system instructions
data/db/                   SQLCipher-encrypted Room entities, DAO, database
data/ChatRepository.kt     local persistence logic
data/SettingsRepository.kt DataStore settings
sync/CloudSync.kt          Firestore push/pull (inert without google-services.json)
sync/AuthManager.kt        Credential Manager Google sign-in → Firebase Auth
ui/                        Compose screens + ChatViewModel
```

Design notes:

- The Gemini path is plain REST streaming (server-sent events) — no
  Firebase dependency — so chat works with nothing but the API key.
- Text and image chat are local-first after the one-time model download; cloud
  Gemini is attempted only when local inference is unavailable/fails or when
  the user turns off the on-device-first preference.
- Images are stored app-privately and sent as inline JPEG base64
  (downscaled to 1024px) only when using the Gemini cloud fallback; they
  never sync to the cloud.
- Local conversation history is SQLCipher-encrypted. The database passphrase
  is random, wrapped with Android Keystore, and never stored as plaintext
  application data. Keystore wrapping is device-bound, so portable recovery
  uses the explicit encrypted backup flow rather than copying the database file.
- Settings → Encrypted backup uses PBKDF2-HMAC-SHA256 and AES-256-GCM with a
  user-chosen passphrase. Restore validates the package, inserts missing rows
  without overwriting existing rows, refuses conflicting rows atomically, and
  restores image attachments into app-private storage. Sync credentials are
  excluded and cloud sync stays off until explicitly re-enabled. Android OS
  Auto Backup is disabled so device-bound keys and sync identifiers are not
  silently copied to a provider-controlled backup service.
- Cloud sync merges per-conversation by `updatedAt` (last write wins) —
  personal sync, not collaboration.

## Building

```
./gradlew :app:assembleDebug
```

or open in Android Studio / AI Studio and run.
