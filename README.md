# GenAI Assistant

Local-first, cross-platform GenAI chat app. Android-first release target.

## Platform support (validated 2026-12)

| Platform | Status |
| --- | --- |
| Android arm64 (phones) | Primary target — everything works: chat, vision, voice, tools, RAG, image generation |
| Android x86_64 (emulator) | UI and llama.cpp GGUF chat work; LiteRT-LM/vision and image generation have no x86 runtime (upstream limitation) |
| Linux x64 | Builds and runs. Inference needs glibc ≥ 2.38 (Ubuntu 24.04+): llamadart's prebuilt binaries require it — on Ubuntu 22.04 the model load fails with `GLIBC_2.38 not found` |
| iOS / macOS | Not validated — no Apple hardware in the build environment. Image generation explicitly unsupported upstream (no companion package) |
| Web / Windows | Not validated; the app depends on dart:io-native runtimes |

**Image generation note:** first use downloads SD-Turbo + TAESD (~700MB)
with no progress UI yet; a 512px one-step image takes ~13s on a Galaxy S24
CPU — minutes on weaker phones.

## Nova as your default assistant (optional)

Nova can replace Google Assistant: Settings → Apps → Default apps →
Digital assistant app → Nova. Long-pressing home (or the corner swipe)
then opens Nova straight into voice listening.

## Google Drive backup setup (one-time, optional)

Drive sync uses the hidden `appDataFolder` scope — backups never clutter
your Drive. Google requires each app to be registered before sign-in
works:

1. Create a project at https://console.cloud.google.com and enable the
   **Google Drive API**.
2. Configure the OAuth consent screen (External, just your email as a
   test user is enough while unpublished).
3. Create an **Android OAuth client**: package `ca.dutiva.genai_assistant`
   plus the SHA-1 of the upload keystore
   (`keytool -list -v -keystore android/upload-keystore.jks`).
4. In Nova: Settings → Google Drive backup → sign in.

Without this registration, sign-in fails with a developer error — that
is Google's gate, not a bug.

## Design rules

- **On-device first** — Gemma runs on the phone via LiteRT
  ([flutter_edge_ai](https://pub.dev/packages/flutter_edge_ai)). Free, private,
  works offline.
- **Cloud Gemini is strictly opt-in** — the user's own API key, entered in
  Settings. Nothing leaves the device unless the cloud backend is selected.
- Everything must work free. Minimal dependencies, minimal technical debt,
  security first.

## Architecture

```
lib/
  core/inference/
    inference_service.dart       # backend abstraction (streaming contract)
    local_gemma_service.dart     # on-device Gemma (flutter_edge_ai)
    cloud_gemini_service.dart    # opt-in cloud fallback (user API key)
    mock_inference_service.dart  # deterministic backend for tests/dev
  features/
    chat/                        # chat screen, streaming controller, bubbles
    settings/                    # backend picker, tokens, persisted prefs
    models/message.dart
```

The chat feature depends only on the `InferenceService` contract, so backends
are swappable without touching UI.

## On-device model setup

The default model is **Qwen2.5-1.5B-Instruct** (q8, ~1.7 GB) from
litert-community — Apache-licensed, downloads anonymously, no token needed.
It downloads once on first use and runs offline afterwards.

Stronger **Gemma** `.task` bundles are gated behind the Gemma license. To use
one: accept the license on HuggingFace, create a free read token, paste it in
Settings along with the model URL.

## Development

```sh
flutter analyze
flutter test
flutter build apk --debug
```

Requires Flutter 3.50.x. Note: this Flutter version deprecates
`package:flutter/material.dart` — import `package:material_ui/material_ui.dart`
instead, and use `RadioGroup` rather than per-tile `groupValue`.

## External API for other apps (experimental)

Other Android apps can ask Nova things directly:

```kotlin
val intent = Intent("ca.dutiva.genai_assistant.ASK")
    .setPackage("ca.dutiva.genai_assistant")
    .putExtra("prompt", "what is the weather like")
    .putExtra("reply_package", packageName) // where answers go
    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
startActivity(intent)
```

Replies broadcast back as action `ca.dutiva.genai_assistant.RESPONSE`
with a `reply` string extra — if `reply_package` was set, the broadcast
is explicit to your package so only your receivers see it. Register a
manifest receiver for the action to collect answers.

## Lockscreen / always-on display

Android removed lockscreen widgets in API 21 and AOD content is
OEM-controlled. What Nova offers instead: a screen saver (dream) that
shows Nova's latest reply while charging/docked — enable under system
Settings → Display → Screen saver → Nova.

## Automation integrations (Tasker, NFC, QR)

**Tasker / MacroDroid**: fire the ASK intent as an activity launch —
action `ca.dutiva.genai_assistant.ASK`, package `ca.dutiva.genai_assistant`,
extra `prompt` (string), optional `reply_package`. Answers return as
broadcasts (see External API above) which Tasker can receive with an
intent-received event.

**NFC tags / QR codes**: write the URL `nova://ask?q=your+prompt` to a
tag or encode it in a QR code. Scanning opens Nova and runs the prompt —
put a tag on your bedside table for "morning briefing", on the door for
"what's on my calendar today".

**App shortcuts**: long-press the launcher icon for Talk / Voice note /
New chat.

## Wake word (experimental)

Settings → Voice → Always-on wake word: downloads a ~17MB archive once
(~5MB of int8 sherpa-onnx KWS models extracted), then Nova listens for
"hey Nova" whenever the chat screen is open — no button presses. Runs
fully on-device. Foreground-only by design: a persistent background
listener would need an always-on foreground service with its battery
cost; voice mode itself still has the transcript-based wake-word filter
for in-conversation use.

## Desktop (Linux) — experimental

`flutter build linux --release` produces a working desktop app — the
tablet two-pane layout engages automatically at desktop window sizes.
Enter sends messages. Packaging: see build artifacts — the release
tarball ships an install.sh that registers a proper desktop entry.

**Inference caveat**: the bundled llama.cpp libraries are upstream
prebuilts requiring glibc 2.38+ (Ubuntu 23.10+, Fedora 39+). On older
distros the UI runs but on-device inference cannot load — use a newer
distro or rebuild llamadart from source. Model downloads, chat,
settings, documents, memory and the rest of the app work everywhere.

## Web — experimental

`flutter build web` compiles and the UI renders in the browser.
In-browser WASM inference is unverified — treat the web build as a
preview surface, not a supported runtime yet.
