// The image generation role is experimental in flutter_edge_ai 2.x.
// ignore_for_file: experimental_member_use

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On-device text-to-image through stable-diffusion.cpp (SD-Turbo, 1-step
/// turbo distillation — fast enough for phone CPUs). The checkpoint and its
/// TAESD decoder download anonymously from HuggingFace on first use.
///
/// Honest limits: Android x86_64 (emulators) has no image runtime at all,
/// and a 512px one-step image takes ~13s on a Galaxy S24 CPU — minutes on
/// weaker phones. First use downloads ~700MB; progress and cancel surface
/// through [installProgress]/[busy] and [cancel].
class ImageGenService {
  ImageGenService._();

  static const checkpointUrl =
      'https://huggingface.co/Green-Sky/SD-Turbo-GGUF/resolve/main/sd_turbo-f16-q8_0.gguf';
  static const taesdUrl =
      'https://huggingface.co/madebyollin/taesd/resolve/main/diffusion_pytorch_model.safetensors';

  /// Path of the most recent generated image, consumed by the chat
  /// controller after the assistant turn ends.
  static String? lastImagePath;

  /// 0-100 while the image model downloads, null otherwise. The chat
  /// banner listens to this.
  static final ValueNotifier<int?> installProgress = ValueNotifier(null);

  /// True while a generation (sampling) is running — indeterminate
  /// progress, but cancellable.
  static final ValueNotifier<bool> busy = ValueNotifier(false);

  static CancelToken? _installToken;
  static Future<void> Function()? _cancelGeneration;

  /// Cancels whatever is active: the model download or the running
  /// generation. Safe to call when idle.
  static void cancel() {
    _installToken?.cancel();
    final cancelGen = _cancelGeneration;
    if (cancelGen != null) cancelGen();
  }

  static const _sizeKey = 'nova_image_size';
  static const _stepsKey = 'nova_image_steps';

  /// User-tunable defaults: 512px and 1 step are the SD-Turbo sweet spot;
  /// smaller is faster, more steps marginally refine.
  static Future<(int size, int steps)> settings() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      prefs.getInt(_sizeKey) ?? 512,
      prefs.getInt(_stepsKey) ?? 1,
    );
  }

  static Future<void> saveSettings(int size, int steps) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_sizeKey, size);
    await prefs.setInt(_stepsKey, steps);
  }

  static Future<void> _ensureInstalled() async {
    if (FlutterEdgeAi.hasActiveImageGenerator()) return;
    final token = CancelToken();
    _installToken = token;
    installProgress.value = 0;
    try {
      await FlutterEdgeAi.installImageGenerator()
          .fromNetwork(checkpointUrl, role: const ModelFileRole('checkpoint'))
          .fromNetwork(
            taesdUrl,
            filename: 'taesd.safetensors',
            role: const ModelFileRole('taesd'),
          )
          .withProgress((p) => installProgress.value = p)
          .withCancelToken(token)
          .install();
    } finally {
      installProgress.value = null;
      _installToken = null;
    }
  }

  /// Generate one image for [prompt] and save it into app storage.
  /// Returns the saved file path.
  static Future<String> generate(String prompt) async {
    await _ensureInstalled();
    final (size, steps) = await settings();
    final generator = await FlutterEdgeAi.getActiveImageGenerator(
      defaults: ImageGenConfig(
        width: size,
        height: size,
        steps: steps,
        guidanceScale: 1,
      ),
    );
    busy.value = true;
    try {
      final task = generator.generate(TextToImageRequest(prompt: prompt));
      _cancelGeneration = task.cancel;
      final images = await task.result;
      if (images.isEmpty) throw StateError('no image produced');
      final png = images.first.toPng();
      final dir = await getApplicationDocumentsDirectory();
      final out = Directory('${dir.path}/images')..createSync(recursive: true);
      final path =
          '${out.path}/gen_${DateTime.now().millisecondsSinceEpoch}.png';
      await File(path).writeAsBytes(png, flush: true);
      lastImagePath = path;
      return path;
    } finally {
      busy.value = false;
      _cancelGeneration = null;
    }
  }
}
