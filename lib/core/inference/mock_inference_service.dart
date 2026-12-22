import 'dart:typed_data';

import '../../features/models/message.dart';
import 'inference_service.dart';

/// Deterministic echo backend for development and tests — no model download,
/// no network. Replace with [LocalGemmaService] for real on-device inference.
class MockInferenceService implements InferenceService {
  @override
  String get name => 'mock';

  @override
  Future<bool> isReady() async => true;

  @override
  Future<void> initialize({void Function(int progress)? onProgress}) async {}

  @override
  Stream<String> generate(
    List<ChatMessage> history,
    String prompt, {
    Uint8List? imageBytes,
  }) async* {
    final response =
        'This is a local mock response. Wire up flutter_gemma for on-device '
        'inference. You said: "$prompt"';
    for (final word in response.split(' ')) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      yield '$word ';
    }
  }

  @override
  Future<void> resetContext({List<ChatMessage>? replay}) async {}

  @override
  Future<void> dispose() async {}
}
