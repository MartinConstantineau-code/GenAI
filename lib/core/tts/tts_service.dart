import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On-device text-to-speech. Uses the platform TTS engine — no network,
/// no cost, works offline like the rest of the app.
class TtsService {
  TtsService._();

  static final instance = TtsService._();

  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;

  final List<void Function()> _completionListeners = [];

  /// Registered listeners fire when an utterance finishes speaking.
  /// The continuous voice loop uses this to re-open the microphone.
  void addCompletionListener(void Function() listener) {
    _completionListeners.add(listener);
  }

  void removeCompletionListener(void Function() listener) {
    _completionListeners.remove(listener);
  }

  /// Available engine voices, for the settings picker. Each entry is a
  /// name+locale pair as exposed by the platform TTS engine.
  Future<List<Map<String, String>>> voices() async {
    await _init();
    try {
      final raw = await _tts.getVoices;
      if (raw is! List) return [];
      return raw
          .whereType<Map>()
          .map(
            (v) => {
              'name': (v['name'] ?? '').toString(),
              'locale': (v['locale'] ?? '').toString(),
            },
          )
          .where((v) => v['name']!.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Synthesizes [text] into an audio file using the platform TTS engine
  /// (no model generation involved). Returns the file path on success,
  /// null on failure. Android writes into the app files directory.
  Future<String?> synthesizeToFile(String text, String fileName) async {
    await _init();
    try {
      final name = fileName.endsWith('.wav') ? fileName : '$fileName.wav';
      final result = await _tts.synthesizeToFile(text, name);
      if (result == null) return null;
      final docs = await getApplicationDocumentsDirectory();
      final candidates = [
        '${docs.path}/$name',
        '/data/data/ca.dutiva.genai_assistant/files/$name',
      ];
      for (final path in candidates) {
        final f = File(path);
        if (await f.exists()) return f.path;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Apply the user's saved voice choice (settings key nova_tts_voice,
  /// stored as "name|locale"). Unknown/absent voices keep the default.
  Future<void> applySavedVoice() async {
    await _init();
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('nova_tts_voice');
      if (saved == null || !saved.contains('|')) return;
      final parts = saved.split('|');
      await _tts.setVoice({'name': parts[0], 'locale': parts[1]});
    } catch (_) {}
  }

  Future<void> _init() async {
    if (_initialized) return;
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    _tts.setCompletionHandler(() {
      for (final listener in List.of(_completionListeners)) {
        listener();
      }
    });
    _initialized = true;
    // applySavedVoice re-enters _init harmlessly (it is already true).
    unawaited(applySavedVoice());
  }

  /// Replies render as markdown; spoken aloud the markers are noise
  /// ("asterisk asterisk"), so reduce to plain text first.
  static String stripMarkdown(String input) => input
      .replaceAll(RegExp(r'```[\s\S]*?```'), ' code block ')
      .replaceAllMapped(RegExp(r'`([^`]*)`'), (m) => '${m[1]}')
      .replaceAllMapped(RegExp(r'\*\*([^*]*)\*\*'), (m) => '${m[1]}')
      .replaceAllMapped(RegExp(r'\*([^*]*)\*'), (m) => '${m[1]}')
      .replaceAll(RegExp(r'^#+\s*', multiLine: true), '')
      .replaceAll(RegExp(r'^\s*[-*]\s+', multiLine: true), '')
      .replaceAllMapped(
        RegExp(r'\[([^\]]*)\]\([^)]*\)'),
        (m) => '${m[1]}',
      );

  Future<void> speak(String text) async {
    final clean = stripMarkdown(text.trim());
    if (clean.isEmpty) return;
    await _init();
    await _tts.stop();
    await _tts.speak(clean);
  }

  Future<void> stop() async {
    if (!_initialized) return;
    await _tts.stop();
  }
}
