import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../features/chat/chat_controller.dart';

/// Reusable structured chats. Picking a template starts a conversation
/// whose per-conversation instructions shape every reply — a journal
/// stays a journal. Stored customs are a JSON string in prefs (never
/// setStringList — SingletonList corruption bug).
class ConversationTemplate {
  const ConversationTemplate({
    required this.name,
    required this.emoji,
    required this.instructions,
    this.custom = false,
  });

  final String name;
  final String emoji;
  final String instructions;
  final bool custom;

  Map<String, dynamic> toJson() => {
    'name': name,
    'emoji': emoji,
    'instructions': instructions,
  };

  static ConversationTemplate fromJson(Map<String, dynamic> j) =>
      ConversationTemplate(
        name: j['name'] as String? ?? 'Template',
        emoji: j['emoji'] as String? ?? '📝',
        instructions: j['instructions'] as String? ?? '',
        custom: true,
      );
}

class ConversationTemplates {
  ConversationTemplates._();

  static const customKey = 'nova_custom_templates';

  static const builtin = <ConversationTemplate>[
    ConversationTemplate(
      name: 'Daily journal',
      emoji: '📔',
      instructions:
          'This conversation is a daily journal. Help the user reflect '
          'on their day: ask one gentle follow-up question at a time, '
          'keep your replies short and warm, never lecture. When they '
          'seem finished, offer a one-line summary of the entry. When '
          'the user expresses how they feel, record it with log_mood.',
    ),
    ConversationTemplate(
      name: 'Workout log',
      emoji: '🏋️',
      instructions:
          'This conversation is a workout log. Record exercises, sets, '
          'reps and weights concisely. When the user reports a workout, '
          'confirm it compactly (e.g. "Squat 3x10 at 60kg — logged") and '
          'note progress versus anything mentioned earlier in this '
          'conversation. No motivational speeches unless asked.',
    ),
    ConversationTemplate(
      name: 'Meeting notes',
      emoji: '🗒️',
      instructions:
          'This conversation is for meeting notes. Help capture '
          'decisions, action items and owners. Keep formatting tight: '
          'short bullets. When asked, summarize the meeting as: '
          'decisions, action items with owners, open questions.',
    ),
    ConversationTemplate(
      name: 'Brainstorm',
      emoji: '💡',
      instructions:
          'This conversation is a brainstorm. Generate many ideas fast, '
          'build on the user\'s ideas before critiquing them, and only '
          'narrow down when asked. Prefer quantity and variety; use '
          'short bullets, no long explanations.',
    ),
    ConversationTemplate(
      name: 'Language practice',
      emoji: '🗣️',
      instructions:
          'This conversation is language practice. Ask the user which '
          'language they want to practice, then converse in that '
          'language at a simple level. Gently correct one mistake per '
          'message at most, in parentheses, and keep the conversation '
          'flowing.',
    ),
  ];

  static Future<List<ConversationTemplate>> all() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(customKey);
    final customs = <ConversationTemplate>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        for (final e in jsonDecode(raw) as List) {
          customs.add(
            ConversationTemplate.fromJson((e as Map).cast<String, dynamic>()),
          );
        }
      } catch (_) {}
    }
    return [...builtin, ...customs];
  }

  static Future<void> addCustom(ConversationTemplate template) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = <Map<String, dynamic>>[];
    final raw = prefs.getString(customKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        for (final e in jsonDecode(raw) as List) {
          existing.add((e as Map).cast<String, dynamic>());
        }
      } catch (_) {}
    }
    existing.add(template.toJson());
    await prefs.setString(customKey, jsonEncode(existing));
  }

  /// Applies a template: fresh conversation + instructions pinned
  /// + a recognizable title.
  static Future<void> startTemplated(
    ChatController controller,
    ConversationTemplate template,
  ) async {
    await controller.newConversation();
    await controller.setInstructions(template.instructions);
    await controller.renameConversation(
      controller.conversationId,
      '${template.emoji} ${template.name}',
    );
  }
}
