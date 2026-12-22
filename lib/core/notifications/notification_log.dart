import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// In-app inbox of notification events: what was scheduled, what fired,
/// what was snoozed/completed/tapped. JSON-string storage — never
/// setStringList (SingletonList corruption bug). Capped at 100 entries;
/// newest first.
///
/// Honest limit: a notification that fires while the process is dead and
/// is never interacted with leaves no trace — Android gives apps no hook
/// at post time. Everything the user touches (or that fires while Nova
/// is alive) is recorded.
class NotificationLog {
  static const _key = 'nova_notif_log';
  static const _maxEntries = 100;

  static Future<void> add(String kind, String text) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final entries = await entries_();
      entries.insert(0, {
        'kind': kind,
        'text': text,
        'at': DateTime.now().millisecondsSinceEpoch,
      });
      if (entries.length > _maxEntries) {
        entries.removeRange(_maxEntries, entries.length);
      }
      await prefs.setString(_key, jsonEncode(entries));
    } catch (_) {}
  }

  static Future<List<Map<String, dynamic>>> entries_() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<List<Map<String, dynamic>>> entries() => entries_();

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
