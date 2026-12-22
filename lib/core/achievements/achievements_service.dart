import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Gamification: journaling streaks, usage milestones and first-time
/// moments unlock achievements. Purely local — the point is private
/// encouragement, not comparison. Each achievement unlocks exactly once,
/// with a small celebration notification.
class AchievementsService {
  AchievementsService._();

  static const _key = 'nova_achievements';

  static final _notifications = FlutterLocalNotificationsPlugin();

  /// All defined achievements in stable order — id, title, description.
  static const catalog = <String, List<String>>{
    'first_chat': ['First conversation', 'Sent your first message to Nova'],
    'streak_3': ['Warming up', 'Journaled 3 days in a row'],
    'streak_7': ['One week strong', 'Journaled 7 days in a row'],
    'streak_30': ['Monthly ritual', 'Journaled 30 days in a row'],
    'chat_100': ['Century', 'Sent 100 messages'],
    'chat_1000': ['Power user', 'Sent 1,000 messages'],
    'mood_first': ['Self-aware', 'Logged your first mood'],
    'vision_first': ['Eyes open', 'Sent your first photo to Nova'],
    'voice_first': ['Heard', 'Sent your first voice note'],
    'doc_first': ['Bookworm', 'Imported your first document'],
    'memory_10': ['Known', 'Nova remembers 10 things about you'],
    'routines_first': ['Automated', 'Created your first routine'],
  };

  static Future<Set<String>> unlocked() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      return (jsonDecode(prefs.getString(_key) ?? '[]') as List)
          .cast<String>()
          .toSet();
    } catch (_) {
      return {};
    }
  }

  /// Unlock an achievement — silent no-op when already unlocked,
  /// celebration notification the first time.
  static Future<void> unlock(String id) async {
    final def = catalog[id];
    if (def == null) return;
    final prefs = await SharedPreferences.getInstance();
    final have = await unlocked();
    if (have.contains(id)) return;
    have.add(id);
    await prefs.setString(_key, jsonEncode(have.toList()));
    try {
      await _notifications.show(
        id: 7000 + catalog.keys.toList().indexOf(id),
        title: '🏆 ' + def[0],
        body: def[1],
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'nova_achievements',
            'Achievements',
            channelDescription: 'Milestones and streaks',
            importance: Importance.defaultImportance,
          ),
        ),
      );
    } catch (_) {}
  }

  /// Milestone checkers — called from the relevant services when the
  /// underlying counts change.
  static Future<void> checkJournalStreak(int streak) async {
    if (streak >= 3) await unlock('streak_3');
    if (streak >= 7) await unlock('streak_7');
    if (streak >= 30) await unlock('streak_30');
  }

  static Future<void> checkMessageCount(int count) async {
    if (count >= 1) await unlock('first_chat');
    if (count >= 100) await unlock('chat_100');
    if (count >= 1000) await unlock('chat_1000');
  }
}
