import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// On-device wake word spotting using sherpa-onnx KeywordSpotter with a
/// tiny zipformer KWS model (~5MB int8). "hey nova" is spelled with the
/// model's BPE tokens: `▁HE Y ▁NO VA`.
class WakeWordService {
  WakeWordService._();
  static final WakeWordService instance = WakeWordService._();

  static const enabledKey = 'nova_wake_word_kws';
  static const _base =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models';
  static const _tar =
      'sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2';
  static const _enc =
      'encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
  static const _dec =
      'decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx';
  static const _join =
      'joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx';

  sherpa.KeywordSpotter? _spotter;
  sherpa.OnlineStream? _stream;

  Future<Directory> modelDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'kws_model'));
  }

  Future<bool> modelReady() async {
    final dir = await modelDir();
    return await File(p.join(dir.path, _enc)).exists() &&
        await File(p.join(dir.path, 'tokens.txt')).exists();
  }

  /// Downloads the KWS model archive (~17MB once) and extracts the int8
  /// models (~5MB total). Returns null on success, error message otherwise.
  Future<String?> ensureModel({
    void Function(double progress)? onProgress,
  }) async {
    if (await modelReady()) return null;
    try {
      final dir = await modelDir();
      await dir.create(recursive: true);
      final res = await http
          .get(Uri.parse('$_base/$_tar'))
          .timeout(const Duration(minutes: 5));
      if (res.statusCode != 200) return 'Download failed (${res.statusCode})';
      onProgress?.call(0.7);
      final bz2 = BZip2Decoder().decodeBytes(res.bodyBytes);
      final tar = TarDecoder().decodeBytes(bz2);
      const wanted = [_enc, _dec, _join, 'tokens.txt'];
      for (final f in tar.files) {
        final name = p.basename(f.name);
        if (wanted.contains(name)) {
          await File(p.join(dir.path, name)).writeAsBytes(f.content as List<int>);
        }
      }
      // Custom keywords file — "hey nova" spelled in BPE tokens, plus a
      // couple of bonus keywords the model already knows well.
      await File(p.join(dir.path, 'keywords.txt')).writeAsString(
        '▁HE Y ▁NO VA\n▁HE Y ▁NO VA ▁PLEASE\n',
      );
      onProgress?.call(1);
      return await modelReady() ? null : 'Extraction incomplete';
    } catch (e) {
      return 'Model setup failed: $e';
    }
  }

  Future<bool> init() async {
    if (_spotter != null) return true;
    try {
      if (!await modelReady()) return false;
      final dir = await modelDir();
      final enc = sherpa.OnlineTransducerModelConfig(
        encoder: p.join(dir.path, _enc),
        decoder: p.join(dir.path, _dec),
        joiner: p.join(dir.path, _join),
      );
      final config = sherpa.KeywordSpotterConfig(
        model: sherpa.OnlineModelConfig(
          transducer: enc,
          tokens: p.join(dir.path, 'tokens.txt'),
          numThreads: 2,
          provider: 'cpu',
          debug: false,
        ),
        keywordsFile: p.join(dir.path, 'keywords.txt'),
        maxActivePaths: 4,
        keywordsScore: 1.5,
        keywordsThreshold: 0.25,
      );
      _spotter = sherpa.KeywordSpotter(config);
      _stream = _spotter!.createStream();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Feed 16kHz mono float samples. Returns the spotted keyword or null.
  String? acceptSamples(List<double> samples, {int sampleRate = 16000}) {
    final spotter = _spotter;
    final stream = _stream;
    if (spotter == null || stream == null) return null;
    try {
      stream.acceptWaveform(
        samples: Float32List.fromList(samples),
        sampleRate: sampleRate,
      );
      String? spotted;
      while (spotter.isReady(stream)) {
        spotter.decode(stream);
        final result = spotter.getResult(stream);
        if (result.keyword.isNotEmpty) spotted = result.keyword;
      }
      return spotted;
    } catch (_) {
      return null;
    }
  }

  void reset() {
    try {
      final stream = _stream;
      if (stream != null) _spotter?.reset(stream);
    } catch (_) {}
  }

  void dispose() {
    try {
      _stream?.free();
      _spotter?.free();
    } catch (_) {}
    _stream = null;
    _spotter = null;
  }

  static Future<bool> enabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? false;
  }
}
