import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';

import '../../features/models/message.dart' as app;
import 'nova_tools.dart';
import 'inference_service.dart';
import '../personality/personality.dart';

/// On-device inference using flutter_edge_ai (LiteRT-LM).
///
/// The model file (a `.litertlm` bundle) is downloaded once from
/// HuggingFace — anonymous for litert-community models. After that
/// everything runs offline. The engine is model-agnostic: Gemma, Qwen,
/// Phi and Llama bundles all run through LiteRT-LM.
class LocalGemmaService implements InferenceService {
  LocalGemmaService({required this.modelUrl, this.huggingFaceToken});

  /// Default: Qwen2-VL-2B — vision + text, downloads anonymously from
  /// litert-community (no HuggingFace token needed). One model covers
  /// both plain chat and image input.
  static const defaultModelUrl =
      'https://huggingface.co/litert-community/Qwen2-VL-2B/resolve/main/Qwen2-VL-2B.litertlm';

  final String modelUrl;
  final String? huggingFaceToken;

  @override
  String get name => 'on-device';

  InferenceModel? _model;
  InferenceChat? _chat;

  /// Infer the model family from the download URL so chat-template
  /// formatting matches the model being installed.
  static ModelType _familyFor(String url) {
    final u = url.toLowerCase();
    if (u.contains('qwen3')) return ModelType.qwen3;
    if (u.contains('qwen')) return ModelType.qwen;
    if (u.contains('gemma-4') || u.contains('gemma4')) return ModelType.gemma4;
    if (u.contains('gemma')) return ModelType.gemmaIt;
    if (u.contains('phi')) return ModelType.phi;
    if (u.contains('llama')) return ModelType.llama;
    return ModelType.general;
  }

  @override
  Future<bool> isReady() async {
    // Cheap check only: the real test is whether initialization succeeds.
    return _chat != null;
  }

  @override
  Future<void> initialize({void Function(int progress)? onProgress}) async {
    if (_chat != null) return;

    var builder = FlutterEdgeAi.installModel(
      modelType: _familyFor(modelUrl),
      fileType: modelUrl.endsWith('.litertlm')
          ? ModelFileType.litertlm
          : modelUrl.endsWith('.gguf')
          ? ModelFileType.gguf
          : ModelFileType.task,
    ).fromNetwork(modelUrl);
    if (onProgress != null) {
      builder = builder.withProgress(onProgress);
    }
    await builder.install();

    // No preferredBackend override: LiteRT-LM picks the best available
    // backend per device (GPU/NPU on real phones, CPU elsewhere) and
    // falls back automatically when one fails to initialize.
    // Vision is only requested for .litertlm models — GGUF vision needs
    // projector plumbing Nova doesn't ship.
    final vision = modelUrl.endsWith('.litertlm');
    _model = await FlutterEdgeAi.getActiveModel(
      maxTokens: 2048,
      supportImage: vision,
    );
    _chat = await _model!.openChat(
      // Lower than the 0.8 default: small models hallucinate tool results
      // and drift off-task at high temperature. 0.4 keeps answers natural
      // while making tool calls markedly more reliable.
      temperature: 0.4,
      topK: 40,
      topP: 0.95,
      tokenBuffer: 256,
      supportImage: vision,
      tools: await NovaTools.activeDefinitions(),
      // Built fresh from settings at each initialization — personality
      // changes apply to the next chat the engine opens.
      systemInstruction: await Personality.buildSystemInstruction(),
    );
  }

  @override
  Stream<String> generate(
    List<app.ChatMessage> history,
    String prompt, {
    Uint8List? imageBytes,
  }) async* {
    final chat = _chat;
    if (chat == null) {
      throw StateError('Local model not initialized');
    }

    // LiteRT-LM keeps its own conversation state inside the chat object, so
    // we only forward the new user turn — not the whole history.
    if (imageBytes != null) {
      await chat.addQueryChunk(
        Message.withImage(text: prompt, imageBytes: imageBytes, isUser: true),
      );
    } else {
      await chat.addQueryChunk(Message.text(text: prompt, isUser: true));
    }

    await for (final response in chat.generateChatResponseWithTools(
      onToolCall: (call) async => NovaTools.execute(call.name, call.args),
    )) {
      if (response is TextResponse) {
        yield response.token;
      }
    }
  }

  @override
  Future<void> resetContext({List<app.ChatMessage>? replay}) async {
    final chat = _chat;
    if (chat == null) return;
    if (replay == null) {
      await chat.clearHistory();
      return;
    }
    final turns = <Message>[];
    for (final m in replay) {
      if (m.isStreaming || m.text.trim().isEmpty) continue;
      final isUser = m.role == app.MessageRole.user;
      if (isUser && m.imagePath != null) {
        try {
          final bytes = await File(m.imagePath!).readAsBytes();
          turns.add(
            Message.withImage(text: m.text, imageBytes: bytes, isUser: true),
          );
          continue;
        } catch (_) {}
      }
      turns.add(Message.text(text: m.text, isUser: isUser));
    }
    await chat.clearHistory(replayHistory: turns);
  }

  @override
  Future<void> dispose() async {
    await _chat?.close();
    await _model?.close();
    _chat = null;
    _model = null;
  }
}
