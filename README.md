# GenAI Assistant

A native Android AI assistant — Kotlin + Jetpack Compose — featuring
real-time Gemini streaming chat, photo analysis, customizable assistant
modes, and cloud-synced conversation history.

## Features

- **Streaming Gemini chat** — token-by-token replies over the Gemini
  Developer API (`gemini-2.5-flash`), persisted locally in Room
- **Photo analysis** — attach images from the gallery or capture with the
  camera; images travel with the conversation as vision context
- **Assistant modes** — General / Concise / Creative / Tutor / Coder, each
  with its own system instruction (brain icon in the top bar); applies to
  new conversations, persisted in DataStore
- **Conversation management** — drawer list, auto-titles from the first
  message, delete, full local history
- **Cloud sync** — optional Google sign-in syncs conversations to
  Firestore (`users/{uid}/conversations/...`), union-merged across devices

## Setup

### 1. Gemini API key (required for chat)

Copy `.env.example` to `.env` and set your key:

```
GEMINI_API_KEY=your-key-here
```

In AI Studio the key is injected automatically from the Secrets panel.
Without it the app runs but replies explain chat isn't configured yet.

### 2. Cloud sync (optional)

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
data/AssistantMode.kt      mode presets + system instructions
data/db/                   Room entities, DAO, database
data/ChatRepository.kt     local persistence logic
data/SettingsRepository.kt DataStore settings
sync/CloudSync.kt          Firestore push/pull (inert without google-services.json)
sync/AuthManager.kt        Credential Manager Google sign-in → Firebase Auth
ui/                        Compose screens + ChatViewModel
```

Design notes:

- The Gemini path is plain REST streaming (server-sent events) — no
  Firebase dependency — so chat works with nothing but the API key.
- Images are stored app-privately and sent as inline JPEG base64
  (downscaled to 1024px); they never sync to the cloud.
- Cloud sync merges per-conversation by `updatedAt` (last write wins) —
  personal sync, not collaboration.

## Building

```
./gradlew :app:assembleDebug
```

or open in Android Studio / AI Studio and run.
