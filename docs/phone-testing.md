# Nova phone testing checklist

Everything on this list behaves differently on real hardware than on the
emulator — these are the paths only a physical phone can prove. Roughly
15 minutes total.

## Core inference
- [ ] Install the APK, finish onboarding, send a text message — reply streams in, speed feels reasonable (GPU backend)
- [ ] Airplane mode ON — send another message: still answers (fully offline)
- [ ] Send a photo of a document/object — Nova describes it accurately (vision)

## Voice
- [ ] Tap the mic, speak a question — transcribed correctly, reply spoken aloud
- [ ] Long-press the mic for continuous mode — hands-free back-and-forth for 3+ turns
- [ ] While Nova is speaking, tap to interrupt (barge-in) — speech stops, listening resumes
- [ ] Settings → Voice → wake word ON — in voice mode, speech not addressed to "Nova" is ignored

## Proactive features
- [ ] Settings → Morning briefing → set time 2 minutes from now — notification fires, tap it, briefing generates and speaks with real weather/calendar/news/markets
- [ ] Ask "remind me in 1 minute to stretch" — notification fires; test Snooze 10 min and Complete buttons
- [ ] Add a calendar event 35 minutes from now, restart Nova — "Leaving soon?" heads-up fires ~5 min later

## Tools
- [ ] "Where am I?" — GPS coordinates + street-level place name
- [ ] Set home address in Settings, then "directions home" — maps app opens in navigation mode
- [ ] "Set an alarm for 7 am" — clock app opens with the alarm
- [ ] "Turn on the flashlight" / "turn it off" — torch responds
- [ ] "What's my battery at?" — correct percentage

## Images
- [ ] "Draw a cat" — first use downloads the image model (~700MB, progress bar + cancel work), image renders in the chat
- [ ] Drawer → Media — all attached/generated images in a grid, tap for fullscreen zoom
- [ ] Chat overflow menu → Photos in this chat — scoped gallery

## Memory & documents
- [ ] "Remember that I like tea" → new conversation → "what do I like?" — recalls correctly
- [ ] Settings → Nova's memory — fact visible, delete works
- [ ] Documents → import a PDF → ask about its contents — answer correct with Sources citation

## Data & backup
- [ ] Settings → Export all data → share the JSON somewhere; Import backup restores it
- [ ] Google Drive backup — sign in (requires the Cloud Console setup in README), Back up now, then reinstall and Restore
- [ ] Add the home-screen widget — shows Nova's last reply; tap opens straight into voice listening
- [ ] Quick settings tile (edit the shade) — opens Nova

## Tablet/foldable (if available)
- [ ] Two-pane layout: conversation list docked left, chat right

## Battery reality check
- [ ] Use Nova normally for a day — no unusual drain in Settings → Battery

## New since batch 6-9 (added for this round of testing)
- [ ] **External API**: install any automation app (Tasker/MacroDroid), fire intent `ca.dutiva.genai_assistant.ASK` with extra `prompt` — Nova opens with the prompt sent; a `RESPONSE` broadcast returns the reply
- [ ] **NFC/deep link**: open `nova://ask?q=hello` from a browser/QR scanner — Nova runs the prompt
- [ ] **Achievements**: send your first message — 🏆 celebration notification; drawer → Achievements shows it unlocked
- [ ] **Accessibility**: Settings → Accessibility — high contrast visibly changes the theme; text-size slider scales all text live
- [ ] **Share as image**: overflow menu → Share as image — card renders, share sheet opens
- [ ] **Audio summary**: overflow → Audio summary — wav file is generated and shareable (verify it plays)
- [ ] **Wake word (big one)**: Settings → Voice → Always-on wake word ON (downloads 17MB once). With chat open, say "hey Nova" — voice mode starts hands-free. Then lock the screen / background the app with the persistent "Nova is listening" notification present, say "hey Nova" — app should relaunch into voice mode
- [ ] **Device control tools**: "set volume to 50%", "open wifi settings", "set brightness to 80%" (grants WRITE_SETTINGS once)
- [ ] **Document Q&A**: import a PDF, ask about page 2 — answer cites "p.2" style page numbers
- [ ] **Multi-device sync** (needs the Google Cloud registration): two devices merge conversations through Drive
- [ ] **Routines chaining**: "every weekday at 8am check my calendar and if there is a morning meeting remind me to leave 30 minutes before" — verify the routine is created and inspect it in Settings → Routines
- [ ] **Battery profiling**: after some use, Settings → Usage insights — tok/s and avg battery per reply show real numbers

## Known ceilings (don't report as bugs)
- Image generation is text-to-image only — no editing of existing images
- Voice notes transcribe after recording, not in real time
- Briefing alarms are battery-friendly inexact — can fire several minutes late under doze
- Lockscreen widgets impossible on modern Android — the screen saver is the closest surface
