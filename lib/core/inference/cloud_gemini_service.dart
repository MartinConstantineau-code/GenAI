import 'dart:typed_data';

import 'package:google_generative_ai/google_generative_ai.dart';

import '../../features/models/message.dart' as app;
import 'inference_service.dart';

/// Cloud fallback using the Gemini API with the user's own key.
/// Opt-in only — nothing leaves the device unless this backend is selected.
class CloudGeminiService implements InferenceService {
  CloudGeminiService({required this.apiKey});

  final String apiKey;
  GenerativeModel? _model;

  @override
  String get name => 'gemini-cloud';

  @override
  Future<bool> isReady() async => apiKey.isNotEmpty;

  @override
  Future<void> initialize({void Function(int progress)? onProgress}) async {
    _model ??= GenerativeModel(model: 'gemini-2.0-flash', apiKey: apiKey);
  }

  @override
  Stream<String> generate(
    List<app.ChatMessage> history,
    String prompt, {
    Uint8List? imageBytes,
  }) async* {
    final model = _model;
    if (model == null) {
      throw StateError(
        'Gemini not initialized — enter an API key in Settings.',
      );
    }
    final contents = [
      for (final m in history.where((m) => m.text.isNotEmpty))
        Content(m.role == app.MessageRole.user ? 'user' : 'model', [
          TextPart(m.text),
        ]),
      Content('user', [
        TextPart(prompt),
        if (imageBytes != null) DataPart('image/jpeg', imageBytes),
      ]),
    ];
    await for (final chunk in model.generateContentStream(contents)) {
      final text = chunk.text;
      if (text != null) yield text;
    }
  }

  @override
  Future<void> resetContext({List<app.ChatMessage>? replay}) async {}

  @override
  Future<void> dispose() async {
    _model = null;
  }
}
