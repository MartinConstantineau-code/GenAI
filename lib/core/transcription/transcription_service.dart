import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// On-device voice-note transcription via sherpa-onnx + whisper tiny
/// (int8, multilingual). The model (~75MB) downloads once on first use;
/// everything after that is offline.
class TranscriptionService {
  TranscriptionService._();

  static final instance = TranscriptionService._();

  /// Null = idle, 0-100 = downloading the speech model (first use).
  static final downloadProgress = ValueNotifier<int?>(null);

  // Individual files mirrored on HuggingFace — direct downloads, no
  // archive extraction (pure-Dart bzip2 of 116MB takes minutes even on
  // real phones; streaming straight to disk does not).
  static const _baseUrl =
      'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-tiny/'
      'resolve/main';
  static const _files = {
    'tiny-encoder.int8.onnx': 'encoder.int8.onnx',
    'tiny-decoder.int8.onnx': 'decoder.int8.onnx',
    'tiny-tokens.txt': 'tokens.txt',
  };

  sherpa.OfflineRecognizer? _recognizer;
  bool _bindingsReady = false;

  Future<Directory> _modelDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/asr/whisper-tiny');
  }

  Future<bool> get isDownloaded async {
    final dir = await _modelDir();
    return File('${dir.path}/encoder.int8.onnx').existsSync() &&
        File('${dir.path}/decoder.int8.onnx').existsSync() &&
        File('${dir.path}/tokens.txt').existsSync();
  }

  /// Download the whisper-tiny model files straight to disk.
  /// Idempotent: existing files mean an instant return.
  Future<void> ensureModel() async {
    if (await isDownloaded) return;
    final dir = await _modelDir();
    dir.createSync(recursive: true);

    downloadProgress.value = 0;
    try {
      var done = 0;
      for (final entry in _files.entries) {
        final request = http.Request(
          'GET',
          Uri.parse('$_baseUrl/${entry.key}'),
        );
        final response = await request.send();
        if (response.statusCode != 200) {
          throw StateError('model download failed: ${response.statusCode}');
        }
        // Stream to a temp file — never buffered in memory.
        final tmp = File('${dir.path}/${entry.value}.part');
        final sink = tmp.openWrite();
        final total = response.contentLength ?? 0;
        var received = 0;
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final fileFrac = received / total;
            downloadProgress.value =
                ((done + fileFrac) / _files.length * 100).round();
          }
        }
        await sink.close();
        tmp.renameSync('${dir.path}/${entry.value}');
        done++;
      }
      downloadProgress.value = 100;
    } finally {
      downloadProgress.value = null;
    }
  }

  void _initBindings() {
    if (_bindingsReady) return;
    sherpa.initBindings();
    _bindingsReady = true;
  }

  /// Transcribe a WAV voice note. Returns '' on any failure — a voice
  /// note without a transcript still plays back fine.
  Future<String> transcribe(String wavPath) async {
    try {
      await ensureModel();
      _initBindings();
      final dir = await _modelDir();
      _recognizer ??= await sherpa.OfflineRecognizer.createAsync(
        sherpa.OfflineRecognizerConfig(
          model: sherpa.OfflineModelConfig(
            whisper: sherpa.OfflineWhisperModelConfig(
              encoder: '${dir.path}/encoder.int8.onnx',
              decoder: '${dir.path}/decoder.int8.onnx',
            ),
            tokens: '${dir.path}/tokens.txt',
            modelType: 'whisper',
            numThreads: 2,
          ),
        ),
      );
      final recognizer = _recognizer!;
      final wave = sherpa.readWave(wavPath);
      if (wave.samples.isEmpty) return '';
      final stream = recognizer.createStream();
      try {
        stream.acceptWaveform(
          samples: wave.samples,
          sampleRate: wave.sampleRate,
        );
        recognizer.decode(stream);
        return recognizer.getResult(stream).text.trim();
      } finally {
        stream.free();
      }
    } catch (_) {
      return '';
    }
  }
}
