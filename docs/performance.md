# Nova performance profile

Measured on the x86 emulator (software rendering, no GPU acceleration,
shared host CPU) — treat absolute numbers as a *worst-case floor*; real
arm64 phones are typically 2-5× faster on CPU work and far faster on
GPU-backed inference.

## Cold start

- **4.45 s** from `am start` to first frame, fresh install, no model
  loaded yet. Breakdown contributors:
  - Flutter engine bootstrap + first frame: the bulk of it.
  - `FlutterEdgeAi.initialize` runs before `runApp` — engine provider
    registration only, no model loading (that stays lazy).
  - Startup re-arm work (routines, briefing, event alerts, contact care,
    Drive sync check) is all fire-and-forget after first frame.
- Deliberate non-goals at startup: the inference model is **never**
  loaded at boot — first reply pays model-load (~5-15 s on a phone for
  a 1-2B model), subsequent replies reuse the loaded session.

## Memory footprint

- **464 MB PSS** after boot, before any inference (Flutter engine,
  Android runtime, plugin loaders).
- Inference adds the model weights on top: roughly model-file size
  ×1.0-1.3 depending on runtime overhead — ~1.2-1.8 GB extra with the
  default 1.5B Q4 model loaded. The 138 MB tiny model exists for
  memory-constrained devices.
- The RAG embedding model, when activated by document import, adds a
  further few hundred MB; it is only loaded after the user imports a
  document, never at boot.

## Inference cost per reply

Measured on-device by the app itself since the battery-profiling
feature: Usage insights shows tok/s and battery drain per reply,
recorded live on real hardware — the numbers that matter are the ones
measured on the user's own phone, since emulator inference is
impossible (arm64-only runtime) and desktop numbers don't transfer.

## Tuning already applied

- arm64-only release splits (274→133 MB APK before ML Kit, ~40 MB
  native libraries not duplicated per ABI).
- Vulkan chat backend stripped — llamadart is CPU-only on Android.
- Icon tree-shaking (99%+ of icon font removed).
- Startup does zero blocking I/O before first frame beyond settings
  load; everything else is post-frame.
- Download-temp files are reclaimed at startup (observed in logs).

## Known costs not yet tuned

- A second Flutter engine spins up for the quick-reply activity when
  used while the main app is dead — unavoidable without a shared
  cached engine, which trades memory-for-latency the wrong way for a
  rarely-used surface.
- Chat-history RAG indexing embeds every exchange — linear in message
  count per device; only runs after the first document import.
