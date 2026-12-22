import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../achievements/achievements_service.dart';

/// Persistent memory of user facts and preferences across chats.
/// The model writes through the `remember`/`forget` tools; every prompt
/// carries the current list so Nova actually uses them. Stored as a plain
/// string list in SharedPreferences — small by design, user-visible in
/// Settings later if needed.
class MemoryService {
  MemoryService._();

  static const _key = 'nova_memories';
  static const maxMemories = 50;

  static List<String>? _cache;

  static Future<List<String>> all() async {
    await _load();
    return _cache!;
  }

  /// Test hook: drop the cached list so the next read hits the (mocked)
  /// preferences store again.
  static void resetCacheForTest() => _cache = null;

  static Future<void> _load() async {
    if (_cache != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      // Stored as a JSON string, not a string list: the plugin's legacy
      // string-list encoding can serialize single-element lists in a form
      // its own decoder whitelist rejects, which then breaks every prefs
      // read in the app.
      final raw = prefs.getString(_key);
      if (raw != null) {
        _cache = (jsonDecode(raw) as List).map((e) => e.toString()).toList();
        return;
      }
      // One-time migration from the legacy string-list format.
      try {
        final legacy = prefs.getStringList(_key);
        if (legacy != null) {
          _cache = legacy;
          await _persist();
          return;
        }
      } catch (_) {}
      _cache = [];
    } catch (_) {
      // Plugin unavailable (tests, unsupported platforms) — memory
      // degrades to empty rather than breaking chat.
      _cache = [];
    }
  }

  static Future<String> remember(String fact) async {
    final trimmed = fact.trim();
    if (trimmed.isEmpty) return 'empty fact, not stored';
    await _load();
    if (_cache!.any((m) => m.toLowerCase() == trimmed.toLowerCase())) {
      return 'already remembered';
    }
    if (_cache!.length >= maxMemories) {
      return 'memory full (50 facts) — forget something first';
    }
    _cache!.add(trimmed);
    if (_cache!.length >= 10) AchievementsService.unlock('memory_10');
    await _persist();
    return 'remembered';
  }

  static Future<String> forget(String query) async {
    await _load();
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return 'empty query';
    final before = _cache!.length;
    _cache!.removeWhere((m) => m.toLowerCase().contains(q));
    final removed = before - _cache!.length;
    if (removed == 0) return 'no memory matches "$query"';
    await _persist();
    return 'forgot $removed memor${removed == 1 ? 'y' : 'ies'}';
  }

  static Future<void> removeAt(int index) async {
    await _load();
    if (index < 0 || index >= _cache!.length) return;
    _cache!.removeAt(index);
    await _persist();
  }

  static Future<void> clear() async {
    _cache = [];
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(_cache!));
    } catch (_) {}
  }

  /// Merge imported facts into memory, skipping case-insensitive
  /// duplicates and respecting the cap. Returns how many were added.
  static Future<int> mergeAll(List<dynamic> facts) async {
    await _load();
    var added = 0;
    for (final f in facts) {
      final fact = f.toString().trim();
      if (fact.isEmpty) continue;
      if (_cache!.any((m) => m.toLowerCase() == fact.toLowerCase())) {
        continue;
      }
      if (_cache!.length >= maxMemories) break;
      _cache!.add(fact);
      added++;
    }
    if (added > 0) await _persist();
    return added;
  }

  /// Formatted block for prompt injection, or empty when nothing is known.
  static Future<String> promptBlock() async {
    await _load();
    if (_cache!.isEmpty) return '';
    return 'Known facts about the user (use them naturally, do not recite '
        'them):\n${_cache!.map((m) => '- $m').join('\n')}\n\n';
  }
}
