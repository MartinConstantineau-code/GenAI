import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Local-only usage counters: messages, estimated tokens, generation time,
/// tool calls. Nothing leaves the device — same privacy rule as everything
/// else. JSON-string storage, never setStringList.
class UsageStats {
  static const _key = 'nova_usage_stats';

  static Future<Map<String, dynamic>> _read() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Future<void> _write(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(data));
  }

  static Future<void> trackMessageSent() => _bump((d) {
    d['sent'] = (d['sent'] as int? ?? 0) + 1;
    _touchDay(d);
  });

  /// [replyText] length approximates tokens at ~4 chars per token — close
  /// enough for English prose and honest about being an estimate.
  static Future<void> trackReply(String replyText, int genMs) => _bump((d) {
    d['replies'] = (d['replies'] as int? ?? 0) + 1;
    d['est_tokens'] =
        (d['est_tokens'] as int? ?? 0) + (replyText.length / 4).ceil();
    d['gen_ms'] = (d['gen_ms'] as int? ?? 0) + genMs;
    _touchDay(d);
  });

  /// Battery/performance profiling per reply: battery drain (when the
  /// level actually moved — many devices report coarse percentages),
  /// tokens/second, generation milliseconds. Averages are derived at
  /// display time from the accumulated sums.
  static Future<void> trackReplyCost({
    required int genMs,
    required int estTokens,
    required int batteryBefore,
    required int batteryAfter,
  }) => _bump((d) {
    d['cost_samples'] = (d['cost_samples'] as int? ?? 0) + 1;
    d['cost_ms'] = (d['cost_ms'] as int? ?? 0) + genMs;
    d['cost_tokens'] = (d['cost_tokens'] as int? ?? 0) + estTokens;
    final drain = batteryBefore - batteryAfter;
    if (drain > 0) {
      d['cost_drain'] = (d['cost_drain'] as int? ?? 0) + drain;
      d['cost_drain_samples'] = (d['cost_drain_samples'] as int? ?? 0) + 1;
    }
  });

  static Future<void> trackTool(String name) => _bump((d) {
    final tools = (d['tools'] as Map? ?? {}).cast<String, dynamic>();
    tools[name] = (tools[name] as int? ?? 0) + 1;
    d['tools'] = tools;
    _touchDay(d);
  });

  static void _touchDay(Map<String, dynamic> d) {
    final now = DateTime.now();
    final today = '${now.year}-${now.month}-${now.day}';
    final days = (d['days'] as List? ?? []).cast<String>();
    if (!days.contains(today)) {
      days.add(today);
      if (days.length > 400) days.removeAt(0);
      d['days'] = days;
    }
    d['first_use'] ??= DateTime.now().millisecondsSinceEpoch;
  }

  static Future<void> _bump(void Function(Map<String, dynamic>) fn) async {
    try {
      final d = await _read();
      fn(d);
      await _write(d);
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> snapshot() => _read();

  /// Total user messages ever sent — for milestone achievements.
  static Future<int> totalMessagesSent() async {
    final d = await _read();
    return (d['sent'] as num?)?.toInt() ?? 0;
  }

  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
