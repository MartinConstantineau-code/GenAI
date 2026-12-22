import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:record/record.dart';

import 'wake_word_service.dart';

/// Always-on wake word when the app is backgrounded or the screen is off.
///
/// Architecture: the KWS inference stays in Dart (the sherpa libs ship only
/// a C API, which Dart reaches through FFI). Android 12+ only grants mic
/// access to backgrounded apps with a running microphone-type foreground
/// service, so when the app pauses we start NovaWakeService — a shell
/// foreground service — and keep feeding the spotter here. On detection we
/// relaunch the activity with the voice autostart flag, and the normal
/// voice-mode pipeline takes over.
///
/// Honest limits: the service dies if the user force-stops or swipes the
/// app away; battery cost is real (the mic is open continuously) — this is
/// strictly opt-in.
class BackgroundWakeListener with WidgetsBindingObserver {
  BackgroundWakeListener._();
  static final BackgroundWakeListener instance = BackgroundWakeListener._();

  static const _channel = MethodChannel('nova/wakeservice');

  final _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _stream;
  bool _running = false;
  bool _enabled = false;
  bool _observerRegistered = false;

  /// Composer owns the mic while the chat screen is visible — it calls
  /// this when its own listener starts/stops so the two never double-open.
  bool foregroundListenerActive = false;

  void init() {
    if (_observerRegistered) return;
    _observerRegistered = true;
    WidgetsBinding.instance.addObserver(this);
    _refreshEnabled();
  }

  Future<void> _refreshEnabled() async {
    _enabled = await WakeWordService.enabled() &&
        await WakeWordService.instance.modelReady();
  }

  /// Called when the toggle or model state changes.
  Future<void> reload() => _refreshEnabled();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _startIfWanted();
    } else if (state == AppLifecycleState.resumed) {
      _stop();
    }
  }

  Future<void> _startIfWanted() async {
    await _refreshEnabled();
    if (!_enabled || _running) return;
    // The foreground service provides mic entitlement even when the
    // composer's own listener is the one feeding the spotter — without
    // it Android mutes background mic within seconds of screen-off.
    await _channel.invokeMethod<void>('start').catchError((_) {});
    if (foregroundListenerActive) {
      _running = true; // service-only mode; no second stream
      return;
    }
    if (!await WakeWordService.instance.init()) return;
    try {
      if (!await _recorder.hasPermission()) return;
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );
      _running = true;
      WakeWordService.instance.reset();
      _stream = stream.listen((bytes) {
        final n = bytes.length ~/ 2;
        final samples = List<double>.filled(n, 0);
        for (var i = 0; i < n; i++) {
          final v = bytes[i * 2] | (bytes[i * 2 + 1] << 8);
          final signed = v >= 32768 ? v - 65536 : v;
          samples[i] = signed / 32768.0;
        }
        final hit = WakeWordService.instance.acceptSamples(samples);
        if (hit != null) _onDetected();
      });
    } catch (_) {
      _running = false;
    }
  }

  Future<void> _onDetected() async {
    await _stop();
    // Relaunch the activity in voice mode. The engine is still alive
    // (we are running inside it), so the composer's autostart handler
    // picks the flag up as soon as the UI rebuilds.
    await _channel.invokeMethod<void>('bringToFrontVoice').catchError((_) {});
  }

  Future<void> _stop() async {
    if (!_running) return;
    _running = false;
    try {
      await _stream?.cancel();
      await _recorder.stop();
    } catch (_) {}
    _stream = null;
    await _channel.invokeMethod<void>('stop').catchError((_) {});
  }

  /// Public stop for panic-wipe / settings toggle-off.
  Future<void> stop() => _stop();
}
