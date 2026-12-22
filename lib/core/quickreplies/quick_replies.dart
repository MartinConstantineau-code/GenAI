import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// User-editable one-tap prompt templates shown above the composer.
/// JSON-string storage (never string lists — see MemoryService).
class QuickReplies {
  static const key = 'nova_quick_replies';

  static const defaults = [
    "What's on my calendar today?",
    'What can you do?',
    'Tell me a fun fact',
  ];

  static Future<List<String>> all() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return List.of(defaults);
      return (jsonDecode(raw) as List).map((e) => e.toString()).toList();
    } catch (_) {
      return List.of(defaults);
    }
  }

  static Future<void> save(List<String> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(items));
    } catch (_) {}
  }
}
