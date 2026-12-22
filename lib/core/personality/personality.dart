import 'package:shared_preferences/shared_preferences.dart';

import '../focus/focus_mode.dart';

/// User-chosen personality for the assistant: display name + tone.
/// Both are injected into the system instruction at chat creation, so
/// changes apply to new chats (the engine pins instructions per chat).
class Personality {
  static const nameKey = 'nova_assistant_name';
  static const toneKey = 'nova_tone';

  static const tones = {
    'concise': 'Answer in as few words as possible. No pleasantries.',
    'friendly':
        'Answer briefly in plain sentences unless asked for detail. '
            'Be warm and conversational.',
    'formal':
        'Answer with precise, complete sentences. '
            'Use a professional, formal register.',
  };

  static Future<String> assistantName() async {
    final prefs = await SharedPreferences.getInstance();
    final name = (prefs.getString(nameKey) ?? '').trim();
    return name.isEmpty ? 'Nova' : name;
  }

  static Future<String> tone() async {
    final prefs = await SharedPreferences.getInstance();
    final t = prefs.getString(toneKey) ?? 'friendly';
    return tones.containsKey(t) ? t : 'friendly';
  }

  /// The base system instruction, tuned for small on-device models:
  /// short, imperative, no nuance they can't hold. Every rule here exists
  /// because its failure mode was observed in testing (invented weather,
  /// guessing math, asking the user for personal details after a tool
  /// error).
  static Future<String> buildSystemInstruction() async {
    final name = await assistantName();
    final toneKey = await tone();
    final toneLine = tones[toneKey]!;
    final focus = await _focusInstructions;
    return 'You are $name, a private assistant running on the user\'s '
        'device. $toneLine '
        'When a tool can answer — time, math, reminders, battery, location, '
        'navigation, search, images — call it; never guess values a tool '
        'provides. Never invent facts, weather, news, prices or events. '
        'Never ask for phone numbers, emails or passwords. '
        'When a tool fails, say so in one short sentence and stop.'
        '$focus';
  }

  /// Active focus-mode instructions, empty when no mode is set — read
  /// fresh at chat creation like everything else here.
  static Future<String> get _focusInstructions async {
    final mode = await FocusMode.active();
    if (mode.instructions.isEmpty) return '';
    return '\n\nFocus mode (${mode.name}): ${mode.instructions}';
  }
}
