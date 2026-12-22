import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Workspace profiles: a focus mode reshapes Nova's behavior and toolset
/// for a context — Work strips distractions, Personal is the default,
/// Study leans into explanation. The mode's instructions append to the
/// system instruction and its disabled tools never reach the model.
class FocusMode {
  const FocusMode({
    required this.id,
    required this.name,
    required this.emoji,
    required this.instructions,
    required this.disabledTools,
  });

  final String id;
  final String name;
  final String emoji;
  final String instructions;
  final List<String> disabledTools;

  static const none = FocusMode(
    id: 'none',
    name: 'No focus mode',
    emoji: '⚪',
    instructions: '',
    disabledTools: [],
  );

  static const builtin = <FocusMode>[
    FocusMode(
      id: 'personal',
      name: 'Personal',
      emoji: '🏠',
      instructions:
          'The user is in personal time. Be relaxed and warm; hobbies, '
          'family and home topics are welcome.',
      disabledTools: [],
    ),
    FocusMode(
      id: 'work',
      name: 'Work',
      emoji: '💼',
      instructions:
          'The user is working. Be efficient and professional. Keep '
          'answers factual and short. Avoid casual tangents.',
      disabledTools: ['generate_image'],
    ),
    FocusMode(
      id: 'study',
      name: 'Study',
      emoji: '📚',
      instructions:
          'The user is studying. Explain concepts step by step, use '
          'simple analogies, and check understanding with a short '
          'question at the end of explanations.',
      disabledTools: [],
    ),
    FocusMode(
      id: 'driving',
      name: 'Driving',
      emoji: '🚗',
      instructions:
          'The user is driving. Answers must be extremely short — one '
          'or two spoken sentences maximum, no lists, no markdown. '
          'Never ask follow-up questions that need reading.',
      disabledTools: ['generate_image', 'web_search', 'read_webpage'],
    ),
  ];

  static const activeKey = 'nova_focus_mode';
  static const customKey = 'nova_custom_focus_modes';

  static Future<List<FocusMode>> all() async {
    final customs = <FocusMode>[];
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(customKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        for (final e in jsonDecode(raw) as List) {
          final j = (e as Map).cast<String, dynamic>();
          customs.add(
            FocusMode(
              id: j['id'] as String? ?? 'custom',
              name: j['name'] as String? ?? 'Custom',
              emoji: j['emoji'] as String? ?? '⭐',
              instructions: j['instructions'] as String? ?? '',
              disabledTools:
                  ((j['disabledTools'] as List?) ?? const []).cast<String>(),
            ),
          );
        }
      } catch (_) {}
    }
    return [...builtin, ...customs];
  }

  static Future<FocusMode> active() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(activeKey) ?? 'none';
    if (id == 'none') return none;
    final modes = await all();
    return modes.firstWhere(
      (m) => m.id == id,
      orElse: () => none,
    );
  }

  static Future<void> setActive(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(activeKey, id);
  }
}
