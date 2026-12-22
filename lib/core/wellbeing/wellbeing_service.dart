import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../achievements/achievements_service.dart';

/// Journaling streaks and mood tracking. A day counts as journaled when
/// the user sends a message in a journal-templated conversation. Moods
/// are logged by the model through the log_mood tool when the user
/// shares feelings — stored locally, never anywhere else.
class WellbeingService {
  WellbeingService._();

  static const _daysKey = 'nova_journal_days';
  static const _moodsKey = 'nova_mood_log';

  /// Mark today as journaled. Idempotent per day.
  static Future<void> markJournaled() async {
    final prefs = await SharedPreferences.getInstance();
    final days = await _days(prefs);
    final today = _dayKey(DateTime.now());
    if (!days.contains(today)) {
      days.add(today);
      await prefs.setString(_daysKey, jsonEncode(days));
      AchievementsService.checkJournalStreak(await streak());
    }
  }

  static String _dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

  static Future<List<String>> _days(SharedPreferences prefs) async {
    try {
      return (jsonDecode(prefs.getString(_daysKey) ?? '[]') as List)
          .cast<String>();
    } catch (_) {
      return [];
    }
  }

  /// Consecutive days journaled ending today or yesterday — missing
  /// today doesn't break a streak until tomorrow.
  static Future<int> streak() async {
    final prefs = await SharedPreferences.getInstance();
    final days = await _days(prefs);
    if (days.isEmpty) return 0;
    final set = days.toSet();
    var streak = 0;
    var cursor = DateTime.now();
    // Allow the streak to start yesterday when today hasn't happened yet.
    if (!set.contains(_dayKey(cursor))) {
      cursor = cursor.subtract(const Duration(days: 1));
      if (!set.contains(_dayKey(cursor))) return 0;
    }
    while (set.contains(_dayKey(cursor))) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  static Future<int> totalJournalDays() async {
    final prefs = await SharedPreferences.getInstance();
    return (await _days(prefs)).length;
  }

  /// Log a mood entry — 1 (low) to 5 (great) with a short note.
  static Future<void> logMood(int mood, String note) async {
    final prefs = await SharedPreferences.getInstance();
    List<dynamic> entries;
    try {
      entries = jsonDecode(prefs.getString(_moodsKey) ?? '[]') as List;
    } catch (_) {
      entries = [];
    }
    AchievementsService.unlock('mood_first');
    entries.add({
      'at': DateTime.now().millisecondsSinceEpoch,
      'mood': mood.clamp(1, 5),
      'note': note.length > 140 ? note.substring(0, 140) : note,
    });
    // Cap: a year of daily entries.
    if (entries.length > 400) entries = entries.sublist(entries.length - 400);
    await prefs.setString(_moodsKey, jsonEncode(entries));
  }

  static Future<List<Map<String, dynamic>>> moods({int limit = 30}) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final entries = (jsonDecode(prefs.getString(_moodsKey) ?? '[]') as List)
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
      return entries.reversed.take(limit).toList();
    } catch (_) {
      return [];
    }
  }

  /// Average mood over the entries in the last [days] days, null when
  /// nothing is logged — display distinguishes "no data" from a number.
  static Future<double?> averageMood({int days = 7}) async {
    final cutoff = DateTime.now().subtract(Duration(days: days));
    final all = await moods(limit: 400);
    final recent = all.where((e) {
      final at = e['at'] as int? ?? 0;
      return DateTime.fromMillisecondsSinceEpoch(at).isAfter(cutoff);
    }).toList();
    if (recent.isEmpty) return null;
    final sum = recent.fold<int>(0, (s, e) => s + (e['mood'] as int? ?? 0));
    return sum / recent.length;
  }

  /// Mood insights computed locally — no inference needed:
  /// per-weekday averages (which days run high/low), the week-over-week
  /// trend, and whether journaling days correlate with better moods.
  static Future<Map<String, dynamic>> insights() async {
    final all = await moods(limit: 400);
    final out = <String, dynamic>{};
    if (all.length < 3) return out;

    // Per-weekday averages.
    final byWeekday = <int, List<int>>{};
    for (final e in all) {
      final at = DateTime.fromMillisecondsSinceEpoch(e['at'] as int? ?? 0);
      byWeekday.putIfAbsent(at.weekday, () => []).add(e['mood'] as int? ?? 3);
    }
    const names = {
      1: 'Mon', 2: 'Tue', 3: 'Wed', 4: 'Thu', 5: 'Fri', 6: 'Sat', 7: 'Sun',
    };
    final weekdayAvgs = <String, double>{};
    byWeekday.forEach((day, values) {
      if (values.isNotEmpty) {
        weekdayAvgs[names[day]!] =
            values.reduce((a, b) => a + b) / values.length;
      }
    });
    out['weekdays'] = weekdayAvgs;

    // Trend: last 7 days vs the 7 before.
    final now = DateTime.now();
    double? avgBetween(int older, int newer) {
      final entries = all.where((e) {
        final at = DateTime.fromMillisecondsSinceEpoch(e['at'] as int? ?? 0);
        final age = now.difference(at).inDays;
        return age >= newer && age < older;
      }).toList();
      if (entries.isEmpty) return null;
      return entries.fold<int>(0, (s, e) => s + (e['mood'] as int? ?? 0)) /
          entries.length;
    }

    final thisWeek = avgBetween(7, 0);
    final lastWeek = avgBetween(14, 7);
    if (thisWeek != null && lastWeek != null) {
      out['trend'] = thisWeek - lastWeek;
    }

    // Journal correlation: mood on journaled days vs other days.
    final prefs = await SharedPreferences.getInstance();
    final days = (await _days(prefs)).toSet();
    double? avgFor(bool journaled) {
      final entries = all.where((e) {
        final at = DateTime.fromMillisecondsSinceEpoch(e['at'] as int? ?? 0);
        return days.contains(_dayKey(at)) == journaled;
      }).toList();
      if (entries.isEmpty) return null;
      return entries.fold<int>(0, (s, e) => s + (e['mood'] as int? ?? 0)) /
          entries.length;
    }

    final onJournal = avgFor(true);
    final offJournal = avgFor(false);
    if (onJournal != null && offJournal != null) {
      out['journalEffect'] = onJournal - offJournal;
    }
    return out;
  }

  /// Facts block for the weekly wellbeing reflection prompt.
  static Future<String> weeklyFacts() async {
    final parts = <String>[];
    final avg = await averageMood(days: 7);
    final entries = await moods(limit: 400);
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    final week = entries.where((e) {
      final at = DateTime.fromMillisecondsSinceEpoch(e['at'] as int? ?? 0);
      return at.isAfter(cutoff);
    }).toList();
    final streakNow = await streak();
    if (avg != null) {
      parts.add('Average mood this week: ' + avg.toStringAsFixed(1) + '/5 '
          'across ' + week.length.toString() + ' check-ins.');
    }
    if (week.isNotEmpty) {
      final notes = week
          .map((e) => e['note'] as String? ?? '')
          .where((n) => n.isNotEmpty)
          .take(6)
          .join('; ');
      if (notes.isNotEmpty) parts.add('Mood notes this week: ' + notes);
    }
    parts.add('Current journal streak: ' + streakNow.toString() + ' days.');
    final ins = await insights();
    final trend = ins['trend'] as double?;
    if (trend != null) {
      parts.add(trend > 0.2
          ? 'Mood is trending up versus last week.'
          : trend < -0.2
              ? 'Mood is trending down versus last week.'
              : 'Mood is steady versus last week.');
    }
    return parts.join(' ');
  }
}
