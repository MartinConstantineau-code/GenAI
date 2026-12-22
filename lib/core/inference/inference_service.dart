import 'dart:typed_data';

import '../../features/models/message.dart';

/// Abstraction over inference backends.
///
/// The app is local-first: [LocalGemmaService] runs Gemma on-device via
/// LiteRT so the core experience is free and private. [CloudGeminiService]
/// is an opt-in fallback for heavier queries. [MockInferenceService] keeps
/// development and widget tests fast.
abstract class InferenceService {
  String get name;

  /// Whether the backend is ready to serve requests (e.g. model downloaded).
  Future<bool> isReady();

  /// Prepare the backend (download/load model, validate keys).
  /// [onProgress] reports download progress 0-100 when a model fetch
  /// is involved; it is never called for lightweight backends.
  Future<void> initialize({void Function(int progress)? onProgress});

  /// Stream tokens for a single turn given the conversation so far.
  /// [imageBytes] attaches an image to the current turn — only meaningful
  /// for vision-capable models.
  Stream<String> generate(
    List<ChatMessage> history,
    String prompt, {
    Uint8List? imageBytes,
  });

  /// Drops the model's conversational context. Called when the user
  /// switches or starts a conversation so turns don't leak across chats.
  /// When [replay] is given, the model's context is rebuilt from those
  /// messages — used after editing or regenerating history mid-conversation.
  Future<void> resetContext({List<ChatMessage>? replay});

  Future<void> dispose();
}
