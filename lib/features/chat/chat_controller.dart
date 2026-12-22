import 'dart:convert';
import 'dart:io';

import '../../core/imagegen/image_gen_service.dart';
import '../../core/memory/memory_service.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/usage/usage_stats.dart';
import '../../core/achievements/achievements_service.dart';
import '../../core/wellbeing/wellbeing_service.dart';
import '../../core/translation/translation_service.dart';

import 'package:battery_plus/battery_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/inference/inference_service.dart';
import '../models/message.dart';
import '../../core/rag/rag_service.dart';
import 'history_store.dart';


/// Raw exception strings are hostile UI copy ("Exception: ClientException:
/// Connection closed..."). This maps the common ones to plain language.
String friendlyError(Object e, String prefix) {
  final raw = e.toString();
  final lower = raw.toLowerCase();
  if (lower.contains('socketexception') ||
      lower.contains('connection closed') ||
      lower.contains('failed host lookup')) {
    return '$prefix — no network connection.';
  }
  if (lower.contains('out of memory') || lower.contains('oom')) {
    return '$prefix — the device ran out of memory. Try a smaller model.';
  }
  if (lower.contains('cancelled') || lower.contains('canceled')) {
    return '$prefix — cancelled.';
  }
  // Strip the noisy "Exception: " prefix chains, keep one line.
  var clean = raw.replaceAll(RegExp(r'^(Exception: ?)+'), '').trim();
  if (clean.length > 140) clean = '${clean.substring(0, 140)}…';
  return '$prefix: $clean';
}

class ChatController extends ChangeNotifier {
  ChatController(this._inference);

  static const _kActiveConversation = 'active_conversation';

  final InferenceService _inference;

  final List<ChatMessage> messages = [];
  List<ConversationMeta> conversations = [];
  String conversationId = '';
  String conversationTitle = 'New conversation';
  bool generating = false;
  int? downloadProgress;
  String? error;
  int _counter = 0;

  /// Called once when an assistant reply finishes streaming.
  void Function(String text)? onReplyComplete;

  /// Voice-first launch (home widget): the composer registers its toggle
  /// here; if the trigger arrives before the composer is built, it stays
  /// pending and is consumed in the composer's initState.
  void Function()? voiceAutostartHandler;
  bool voiceAutostartPending = false;

  /// Widget mic-note tap: registered by the chat screen, fired by the
  /// widget channel — records a voice note whose transcript autosends.
  void Function()? voiceNoteHandler;

  void triggerVoiceNote() => voiceNoteHandler?.call();

  void triggerVoiceAutostart() {
    final handler = voiceAutostartHandler;
    if (handler != null) {
      handler();
    } else {
      voiceAutostartPending = true;
    }
  }

  /// Content shared into Nova from another app: starts a fresh
  /// conversation and sends it as a user message so the model reacts
  /// immediately. Images become image attachments; text rides as the
  /// prompt (a lone URL is still just text — the model decides what
  /// to do with it).
  Future<void> sendShared(String? text, List<String> files) async {
    await newConversation();
    if (files.isEmpty) {
      await send(text ?? '');
      return;
    }
    // One message per image so vision context accumulates them all;
    // the text question rides on the last one.
    for (var i = 0; i < files.length; i++) {
      final isLast = i == files.length - 1;
      await send(
        isLast ? (text ?? '') : '',
        imagePath: files[i],
      );
      // Wait for each turn so ordering is deterministic.
      while (generating) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }

  Future<void> disposeService() => _inference.dispose();

  Future<void> loadHistory() async {
    conversations = await HistoryStore.instance.loadConversations();
    final prefs = await SharedPreferences.getInstance();
    var active = prefs.getString(_kActiveConversation) ?? '';
    if (active.isEmpty && conversations.isNotEmpty) {
      active = conversations.first.id;
    }
    if (active.isEmpty) {
      await newConversation(notify: false);
    } else {
      await switchTo(active, notify: false);
    }
    notifyListeners();
  }

  Future<void> newConversation({bool notify = true}) async {
    await _inference.resetContext();
    conversationId = 'conv_${DateTime.now().millisecondsSinceEpoch}';
    conversationTitle = 'New conversation';
    messages.clear();
    error = null;
    _counter = 0;
    await HistoryStore.instance.upsertConversation(
      conversationId,
      conversationTitle,
    );
    conversations = await HistoryStore.instance.loadConversations();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kActiveConversation, conversationId);
    if (notify) notifyListeners();
  }

  Future<void> switchTo(String id, {bool notify = true}) async {
    await _inference.resetContext();
    conversationId = id;
    messages
      ..clear()
      ..addAll(await HistoryStore.instance.load(id));
    _counter = messages.length;
    error = null;
    final meta = conversations.where((c) => c.id == id);
    conversationTitle = meta.isEmpty ? 'Conversation' : meta.first.title;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kActiveConversation, id);
    if (notify) notifyListeners();
  }

  Future<void> renameConversation(String id, String title) async {
    if (title.trim().isEmpty) return;
    await HistoryStore.instance.renameConversation(id, title.trim());
    conversations = await HistoryStore.instance.loadConversations();
    if (id == conversationId) conversationTitle = title.trim();
    notifyListeners();
  }

  Future<void> setPinned(String id, bool pinned) async {
    await HistoryStore.instance.setPinned(id, pinned);
    conversations = await HistoryStore.instance.loadConversations();
    notifyListeners();
  }

  Future<void> setFolder(String id, String? folder) async {
    await HistoryStore.instance.setFolder(id, folder);
    conversations = await HistoryStore.instance.loadConversations();
    notifyListeners();
  }

  Future<void> deleteConversation(String id) async {
    await HistoryStore.instance.deleteConversation(id);
    conversations = await HistoryStore.instance.loadConversations();
    if (id == conversationId) {
      if (conversations.isNotEmpty) {
        await switchTo(conversations.first.id);
      } else {
        await newConversation();
      }
      return;
    }
    notifyListeners();
  }

  /// Start the model download/initialization ahead of the first message
  /// — called right after onboarding so the model is ready (or nearly)
  /// by the time the user types. Fire-and-forget: failures surface
  /// normally on first send, which retries initialization anyway.
  Future<void>? _warmUpFuture;

  Future<void> warmUp() {
    return _warmUpFuture ??= _warmUp();
  }

  Future<void> _warmUp() async {
    if (await _inference.isReady()) return;
    try {
      await _inference.initialize(
        onProgress: (p) {
          downloadProgress = p;
          notifyListeners();
        },
      );
    } catch (_) {
      // Retried on first send — nothing to do here.
    }
    downloadProgress = null;
    notifyListeners();
  }

  void _persist(ChatMessage m) {
    HistoryStore.instance.upsert(
      m,
      conversationId,
      messages.indexWhere((x) => x.id == m.id),
    );
    HistoryStore.instance.touchConversation(conversationId);
  }

  /// Remember the last prompts for the composer's history picker —
  /// JSON string, never setStringList (SingletonList corruption).
  static const promptHistoryKey = 'nova_prompt_history';

  static Future<void> _trackPrompt(String prompt) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(promptHistoryKey) ?? '[]';
      final list = (jsonDecode(raw) as List).cast<String>();
      list.remove(prompt);
      list.insert(0, prompt);
      if (list.length > 30) list.removeRange(30, list.length);
      await prefs.setString(promptHistoryKey, jsonEncode(list));
    } catch (_) {}
  }

  static Future<List<String>> promptHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(promptHistoryKey) ?? '[]';
      return (jsonDecode(raw) as List).cast<String>();
    } catch (_) {
      return [];
    }
  }

  Future<bool> send(
    String prompt, {
    String? imagePath,
    String? attachmentPath,
    String? attachmentName,
    String? attachmentType,
  }) async {
    final trimmed = prompt.trim();
    if ((trimmed.isEmpty && imagePath == null && attachmentPath == null) ||
        generating) {
      return false;
    }

    error = null;
    generating = true;
    messages.add(
      ChatMessage(
        id: '${conversationId}_u${_counter++}',
        role: MessageRole.user,
        text: trimmed,
        createdAt: DateTime.now(),
        imagePath: imagePath,
        attachmentPath: attachmentPath,
        attachmentName: attachmentName,
        attachmentType: attachmentType,
      ),
    );
    _persist(messages[messages.length - 1]);
    UsageStats.trackMessageSent();
    UsageStats.totalMessagesSent().then(AchievementsService.checkMessageCount);
    if (imagePath != null) AchievementsService.unlock('vision_first');
    if (attachmentType == 'voice') AchievementsService.unlock('voice_first');
    // Journal streaks: a user message in a journal-templated chat
    // counts the day as journaled.
    if (conversationTitle.startsWith('📔')) WellbeingService.markJournaled();
    if (trimmed.isNotEmpty) _trackPrompt(trimmed);
    const genericTitles = {'New conversation', 'Conversation'};
    if (genericTitles.contains(conversationTitle) && trimmed.isNotEmpty) {
      conversationTitle = smartTitle(trimmed);
      HistoryStore.instance.upsertConversation(
        conversationId,
        conversationTitle,
      );
      conversations = await HistoryStore.instance.loadConversations();
    }
    // Text-file attachments ride along as hidden context: the model
    // sees the file content, the user bubble stays clean.
    String? attachmentContext;
    if (attachmentType == 'file' && attachmentPath != null) {
      try {
        var content = await File(attachmentPath).readAsString();
        if (content.length > 4000) {
          content = '${content.substring(0, 4000)}\n[…truncated]';
        }
        attachmentContext = content;
      } catch (_) {}
    }
    await _generateFor(
      trimmed,
      imagePath,
      attachmentContext: attachmentContext,
      attachmentName: attachmentName,
    );
    return true;
  }

  /// Run one assistant turn for [trimmed]: appends the streaming placeholder,
  /// initializes the backend if needed, streams tokens, persists the result.
  /// Shared by [send], [regenerate] and edit-resend.
  Future<void> _generateFor(
    String trimmed,
    String? imagePath, {
    bool useRag = true,
    String? attachmentContext,
    String? attachmentName,
  }) async {
    generating = true;
    final genStart = DateTime.now();
    // Battery capture is fire-and-forget: the plugin call can hang on
    // odd platforms (and in tests), so it must never block generation.
    // By the time the reply completes the value is either captured or
    // the sample is skipped — cost metrics are approximate anyway.
    var batteryBefore = -1;
    Battery().batteryLevel.then((v) => batteryBefore = v).catchError((_) => -1);
    final pending = ChatMessage(
      id: '${conversationId}_a${_counter++}',
      role: MessageRole.assistant,
      text: '',
      createdAt: DateTime.now(),
      isStreaming: true,
    );
    messages.add(pending);
    notifyListeners();

    // RAG: ground the reply in imported documents when relevant chunks exist.
    // The user-visible message stays clean; the model sees context + question.
    var effectivePrompt = trimmed;
    var sources = <String>[];
    if (useRag && RagService.instance.isReady) {
      final hits = await RagService.instance.retrieve(trimmed);
      if (hits.isNotEmpty) {
        sources = {
          for (final h in hits)
            if (h.document.isNotEmpty) h.document,
        }.toList(growable: false);
        final excerpts = [
          for (final h in hits)
            h.document.isNotEmpty
                ? '[From ${h.document}]\n${h.content}'
                : h.content,
        ];
        effectivePrompt =
            'Use the following document excerpts to answer, and mention '
            'which document the information comes from.\n\n'
            '---\n${excerpts.join('\n---\n')}\n---\n\n'
            'Question: $trimmed';
      }
    }

    final memoryBlock = await MemoryService.promptBlock();
    if (memoryBlock.isNotEmpty) {
      effectivePrompt = '$memoryBlock$effectivePrompt';
    }

    // Per-conversation custom instructions apply to every turn.
    try {
      final instructions =
          await HistoryStore.instance.instructionsFor(conversationId);
      if ((instructions ?? '').trim().isNotEmpty) {
        effectivePrompt = '[Instructions for this conversation: '
            '${instructions!.trim()}]\n\n$effectivePrompt';
      }
    } catch (_) {}

    if (attachmentContext != null) {
      final label = (attachmentName ?? 'file').trim();
      effectivePrompt = 'The user attached a file "$label" with this '
          'content:\n---\n$attachmentContext\n---\n\n$effectivePrompt';
      if (trimmed.isEmpty) {
        effectivePrompt = '${effectivePrompt}Summarize this file briefly.';
      }
    }

    if (_warmUpFuture != null && !await _inference.isReady()) {
      await _warmUpFuture;
    }
    if (!await _inference.isReady()) {
      // Progress events can outlive initialization (the download stream
      // delivers trailing updates after install() has returned) — without
      // this guard the banner sticks at 100% for the rest of the session.
      var initializing = true;
      try {
        await _inference.initialize(
          onProgress: (p) {
            if (!initializing) return;
            downloadProgress = p;
            notifyListeners();
          },
        );
      } catch (e) {
        initializing = false;
        error = friendlyError(e, 'Model setup failed');
        messages.removeWhere((m) => m.id == pending.id);
        HistoryStore.instance.delete(pending.id);
        generating = false;
        downloadProgress = null;
        notifyListeners();
        return;
      }
      initializing = false;
    }
    downloadProgress = null;

    final buffer = StringBuffer();
    try {
      final imageBytes = imagePath != null
          ? await File(imagePath).readAsBytes()
          : null;
      await for (final token in _inference.generate(
        List.unmodifiable(messages),
        effectivePrompt,
        imageBytes: imageBytes,
      )) {
        buffer.write(token);
        // Belt and braces: stray trailing install-progress events can
        // re-arm the banner after initialization; the first token means
        // the model is loaded, so the banner is wrong from here on.
        if (downloadProgress != null) {
          downloadProgress = null;
        }
        final i = messages.indexWhere((m) => m.id == pending.id);
        if (i >= 0) {
          messages[i] = messages[i].copyWith(text: buffer.toString());
          notifyListeners();
        }
      }
    } catch (e) {
      error = friendlyError(e, 'Inference failed');
    } finally {
      final i = messages.indexWhere((m) => m.id == pending.id);
      if (i >= 0) {
        // A generate_image tool call during this turn leaves its file path
        // behind; attach it so the bubble renders the image.
        final generated = ImageGenService.lastImagePath;
        ImageGenService.lastImagePath = null;
        var finalText = messages[i].text;
        if (finalText.trim().isEmpty && error != null) {
          // Failed generations shouldn't leave ghost-empty bubbles — the
          // bubble itself carries the problem, not just the banner.
          finalText = '⚠ $error';
        } else if (finalText.trim().isEmpty && generated == null) {
          // A generation can also end empty without throwing — typically a
          // small model looping on tool calls until the turn cap. Never
          // leave a ghost-empty bubble.
          finalText =
              "⚠ I couldn't produce a reply — the model may be too small "
              'for this request. Try rephrasing, or a larger model in Settings.';
        }
        messages[i] = messages[i].copyWith(
          text: finalText,
          isStreaming: false,
          sources: sources,
          imagePath: generated,
        );
        _persist(messages[i]);
        if (messages[i].text.isNotEmpty) {
          onReplyComplete?.call(messages[i].text);
          _publishToWidget(messages[i].text);
          final costMs = DateTime.now().difference(genStart).inMilliseconds;
          UsageStats.trackReply(messages[i].text, costMs);
          if (batteryBefore >= 0) {
            final before = batteryBefore;
            final tokens = (messages[i].text.length / 4).ceil();
            // Same fire-and-forget discipline — the after-reading lands
            // whenever the plugin answers, or the sample is dropped.
            Battery().batteryLevel.then((after) {
              UsageStats.trackReplyCost(
                genMs: costMs,
                estTokens: tokens,
                batteryBefore: before,
                batteryAfter: after,
              );
            }).catchError((_) {});
          }
          // Knowledge base: every completed exchange joins the
          // retrieval index, so questions can be answered from past
          // chats. Only when the embedding index is ALREADY ready —
          // indexing must never trigger a surprise model download for
          // users who never imported documents.
          if (RagService.instance.isReady) {
            final userMsg = i > 0 ? messages[i - 1].text : '';
            RagService.instance.indexChatExchange(
              messages[i].id,
              userMsg,
              messages[i].text,
            );
          }
        }
      }
      generating = false;
      notifyListeners();
    }
  }

  /// Mirror the latest reply into shared preferences and poke the home
  /// widget over the platform channel. Best-effort: the channel doesn't
  /// exist on desktop or in tests, and the widget is Android-only.
  static const _widgetChannel = MethodChannel('nova/widget');

  Future<void> _publishToWidget(String text) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Strip markdown-ish noise; the widget is plain text.
      final plain = text.replaceAll(RegExp('[#*`]'), '').trim();
      await prefs.setString('nova_last_reply', plain);
      // The conversation widget renders the recent thread — last few
      // non-empty messages as role/text pairs, markdown stripped.
      final recent = messages
          .where((m) => m.text.trim().isNotEmpty && !m.isStreaming)
          .toList()
          .reversed
          .take(5)
          .toList()
          .reversed
          .map(
            (m) => {
              'role': m.role == MessageRole.user ? 'user' : 'assistant',
              'text': m.text.replaceAll(RegExp('[#*`]'), '').trim(),
            },
          )
          .toList();
      await prefs.setString('nova_recent_messages', jsonEncode(recent));
      await _widgetChannel.invokeMethod<void>('update');
    } catch (_) {}
  }

  /// Generate an assistant reply without a user bubble — for proactive
  /// output like the morning briefing, where the prompt comes from Nova
  /// itself rather than anything the user typed.
  /// Posts a locally-computed answer as an assistant message — used
  /// when a feature (offline translation) produces the reply without
  /// the model. Same persistence path as a generated reply.
  void _insertLocalReply(String text) {
    final msg = ChatMessage(
      id: '${conversationId}_a${_counter++}',
      role: MessageRole.assistant,
      text: text,
      createdAt: DateTime.now(),
    );
    messages.add(msg);
    _persist(msg);
    notifyListeners();
  }

  /// On-device translation: the model detects the source language
  /// itself — foreign text comes back in English, English text in
  /// French (the user's locale family). Runs as an assistant turn so
  /// it streams like any reply and stays in the conversation.
  Future<void> translateMessage(String text) async {
    if (generating) return;
    final snippet = text.length > 2000 ? text.substring(0, 2000) : text;
    // Real translation packs first: ML Kit runs fully offline and is a
    // proper translation model. The result posts as an assistant message
    // through the normal streaming path's persistence — inserted directly
    // since nothing streams. Falls back to the LLM when offline packs
    // can't handle it (undetected/unsupported language pair).
    final source = await TranslationService.instance.identify(snippet);
    if (source != null && source != 'en') {
      final translated = await TranslationService.instance.translate(
        snippet,
        targetCode: 'en',
        sourceCode: source,
      );
      if (translated != null) {
        _insertLocalReply(
          '(translated from $source, on-device)\n$translated',
        );
        return;
      }
    } else if (source == 'en') {
      final translated = await TranslationService.instance.translate(
        snippet,
        targetCode: 'fr',
        sourceCode: 'en',
      );
      if (translated != null) {
        _insertLocalReply('(traduit en français, on-device)\n$translated');
        return;
      }
    }
    await generateSystem(
      'Translate this text. If it is not in English, translate it to '
      'English. If it is already in English, translate it to French. '
      'Output ONLY the translation, one line naming the detected source '
      'language first in the form "(detected: X)". Text:\n"$snippet"',
    );
  }

  /// On-device personalization: reviews this conversation for durable
  /// user preferences, habits and facts and stores them through the
  /// existing remember/memory pipeline. This is the honest substitute
  /// for weight fine-tuning — llama.cpp/flutter_edge_ai run inference
  /// only, so learning happens in the memory layer, not in the model.
  Future<void> learnPreferences() async {
    if (generating) return;
    await generateSystem(
      'Review this entire conversation carefully. Extract durable facts '
      'about the user: preferences, habits, routines, dislikes, recurring '
      'context (work, family, places). For each fact worth keeping '
      'long-term, call the remember tool. Do not store one-off requests '
      'or temporary states. When done, reply with one short sentence '
      'summarizing what you learned, or say there was nothing new to learn.',
    );
  }

  Future<void> generateSystem(String prompt) async {
    if (generating) return;
    // No retrieval: grounding a proactive briefing in whatever random
    // documents happen to match produces nonsense. Memory still applies —
    // personalization is the point of the briefing.
    await _generateFor(prompt, null, useRag: false);
  }

  /// Remove the last assistant answer and generate a fresh one for the
  /// same user turn. The model context is rebuilt from the truncated
  /// history so it never sees the discarded answer.
  Future<void> regenerate() async {
    if (generating) return;
    final ai = messages.lastIndexWhere((m) => m.role == MessageRole.assistant);
    if (ai < 0) return;
    var ui = -1;
    for (var i = ai - 1; i >= 0; i--) {
      if (messages[i].role == MessageRole.user) {
        ui = i;
        break;
      }
    }
    if (ui < 0) return;
    final userMessage = messages[ui];
    for (final m in messages.sublist(ui + 1)) {
      HistoryStore.instance.delete(m.id);
    }
    messages.removeRange(ui + 1, messages.length);
    error = null;
    notifyListeners();
    await _inference.resetContext(replay: List.unmodifiable(messages));
    await _generateFor(userMessage.text, userMessage.imagePath);
  }

  /// Truncate the conversation at [messageId] (inclusive) and return the
  /// message text for the composer — the user edits and sends it again.
  Future<String?> editFrom(String messageId) async {
    if (generating) return null;
    final i = messages.indexWhere((m) => m.id == messageId);
    if (i < 0 || messages[i].role != MessageRole.user) return null;
    final text = messages[i].text;
    for (final m in messages.sublist(i)) {
      HistoryStore.instance.delete(m.id);
    }
    messages.removeRange(i, messages.length);
    error = null;
    notifyListeners();
    await _inference.resetContext(replay: List.unmodifiable(messages));
    return text;
  }

  /// Non-destructive alternative to edit-and-resend: copies the
  /// conversation up to and including [messageId] into a new conversation
  /// and switches to it. The original is untouched.
  Future<void> forkFrom(String messageId) async {
    if (generating) return;
    final i = messages.indexWhere((m) => m.id == messageId);
    if (i < 0) return;
    final branch = messages
        .sublist(0, i + 1)
        .where((m) => !m.isStreaming)
        .toList();
    final sourceTitle = conversationTitle;
    await newConversation();
    conversationTitle = 'Fork: $sourceTitle';
    await HistoryStore.instance.upsertConversation(
      conversationId,
      conversationTitle,
    );
    conversations = await HistoryStore.instance.loadConversations();
    for (final m in branch) {
      final copy = ChatMessage(
        id: '${conversationId}_f${_counter++}',
        role: m.role,
        text: m.text,
        createdAt: m.createdAt,
        imagePath: m.imagePath,
        sources: m.sources,
      );
      messages.add(copy);
      _persist(copy);
    }
    // Rebuild the model's context around the branch — same treatment as
    // switching conversations, since the engine owns its transcript.
    await _inference.resetContext(replay: List.unmodifiable(messages));
    notifyListeners();
  }

  /// Heuristic conversation title from the first user message: strips
  /// question scaffolding and filler, capitalizes, truncates at a word
  /// boundary. Cheap and deterministic — a model-generated title would
  /// cost an extra inference turn inside the user's context.
  static String smartTitle(String text) {
    var t = text.trim().replaceAll('\n', ' ');
    t = t.replaceFirst(
      RegExp(
        r'^(hey nova,?|please|can you|could you|would you|what is|what are|'
        r"what's|whats|how do i|how can i|how to|tell me|explain|why is|"
        r'why are|when is|where is)\s+',
        caseSensitive: false,
      ),
      '',
    );
    t = t.trim();
    if (t.isEmpty) t = text.trim();
    if (t.length > 40) {
      final cut = t.substring(0, 40);
      final lastSpace = cut.lastIndexOf(' ');
      t = '${lastSpace > 20 ? cut.substring(0, lastSpace) : cut}…';
    }
    if (t.endsWith('?')) t = t.substring(0, t.length - 1);
    return t.isEmpty
        ? 'Conversation'
        : t[0].toUpperCase() + t.substring(1);
  }

  /// On-demand summary of the current conversation, generated as a
  /// system turn — appears in the chat like a briefing does.
  Future<void> summarize() async {
    if (generating) return;
    await generateSystem(
      'Summarize this conversation so far in 3-5 short bullet points: '
      'what was asked, what was answered, anything left open. '
      'Use plain sentences, no markdown headers.',
    );
  }

  /// Plain-text transcript for copy/export.
  String transcript() {
    final buf = StringBuffer('# $conversationTitle\n\n');
    for (final m in messages) {
      if (m.isStreaming) continue;
      final who = m.role == MessageRole.user ? 'You' : 'Nova';
      buf.writeln('**$who:** ${m.text}\n');
      if (m.sources.isNotEmpty) {
        buf.writeln('_Sources: ${m.sources.join(', ')}_\n');
      }
    }
    return buf.toString();
  }

  Future<void> toggleStar(String messageId) async {
    final i = messages.indexWhere((m) => m.id == messageId);
    if (i < 0) return;
    final next = !messages[i].starred;
    messages[i] = messages[i].copyWith(starred: next);
    await HistoryStore.instance.setStarred(messageId, next);
    notifyListeners();
  }

  /// Per-conversation custom instructions; null/empty clears them.
  Future<void> setInstructions(String? text) async {
    final v = (text ?? '').trim().isEmpty ? null : text!.trim();
    await HistoryStore.instance.setInstructions(conversationId, v);
    conversations = await HistoryStore.instance.loadConversations();
    notifyListeners();
  }

  void dismissError() {
    error = null;
    notifyListeners();
  }
}
