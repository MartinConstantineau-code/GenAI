import '../achievements/achievements_service.dart';
import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../notifications/quiet_hours.dart';
import '../notifications/reminder_service.dart';

/// User-defined recurring automations: a prompt Nova runs on a schedule —
/// "every weekday morning, summarize my calendar" chains through the agent
/// tool loop like any typed message. Stored as a JSON string (never
/// setStringList — see memory note on the SingletonList corruption bug).
class Routine {
  Routine({
    required this.id,
    required this.prompt,
    required this.hour,
    required this.minute,
    required this.weekdays,
    this.enabled = true,
  });

  final String id;
  final String prompt;
  final int hour;
  final int minute;

  /// 1 = Monday … 7 = Sunday (DateTime.weekday numbering).
  final List<int> weekdays;
  final bool enabled;

  Map<String, dynamic> toJson() => {
    'id': id,
    'prompt': prompt,
    'hour': hour,
    'minute': minute,
    'weekdays': weekdays,
    'enabled': enabled,
  };

  static Routine fromJson(Map<String, dynamic> j) => Routine(
    id: j['id'] as String,
    prompt: j['prompt'] as String,
    hour: j['hour'] as int,
    minute: j['minute'] as int,
    weekdays: (j['weekdays'] as List).cast<int>(),
    enabled: j['enabled'] as bool? ?? true,
  );
}

class RoutineService {
  RoutineService._();

  static final instance = RoutineService._();
  static const _key = 'nova_routines';
  static const payloadPrefix = 'routine|';
  static const _idBase = 6000;
  static const _maxRoutines = 10;

  static Future<List<Routine>> all() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => Routine.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveAll(List<Routine> routines) async {
    if (routines.isNotEmpty) AchievementsService.unlock('routines_first');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(routines.map((r) => r.toJson()).toList()),
    );
  }

  /// Replaces every routine alarm — ids are deterministic per routine
  /// index + weekday, so stale entries can't survive edits. Called on
  /// every startup and after any edit, same contract as event alerts.
  Future<void> scheduleAll({bool askPermission = false}) async {
    final ok = askPermission
        ? await ReminderService.instance.initialize()
        : await ReminderService.instance.initializeCore();
    if (!ok) return;
    final fln = FlutterLocalNotificationsPlugin();
    await fln.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    for (var i = 0; i < _maxRoutines * 7; i++) {
      await fln.cancel(id: _idBase + i);
    }
    final routines = await all();
    for (var r = 0; r < routines.length && r < _maxRoutines; r++) {
      final routine = routines[r];
      if (!routine.enabled) continue;
      for (final weekday in routine.weekdays) {
        if (weekday < 1 || weekday > 7) continue;
        final first = _nextInstance(routine.hour, routine.minute, weekday);
        await fln.zonedSchedule(
          id: _idBase + r * 7 + (weekday - 1),
          title: 'Nova routine',
          body: routine.prompt,
          scheduledDate: first,
          payload: '$payloadPrefix${routine.prompt}',
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'nova_routines',
              'Routines',
              channelDescription: 'Scheduled routines you created',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        );
      }
    }
  }

  static tz.TZDateTime _nextInstance(int hour, int minute, int weekday) {
    final now = tz.TZDateTime.now(tz.local);
    var d = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    while (d.weekday != weekday || d.isBefore(now)) {
      d = d.add(const Duration(days: 1));
    }
    return d;
  }

  /// One-shot scheduled prompt — the agent's schedule_message tool.
  /// Fires a single notification at now + [minutes]; tapping it runs
  /// the prompt in a fresh conversation (payload prefix schedmsg|).
  static const schedPrefix = 'schedmsg|';
  static const _onceIdBase = 9000;

  Future<Map<String, dynamic>> scheduleOnce(
    String prompt,
    double minutes,
  ) async {
    final ok = await ReminderService.instance.initializeCore();
    if (!ok) return {'error': 'notifications unavailable'};
    final fln = FlutterLocalNotificationsPlugin();
    await fln.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    final id = DateTime.now().millisecondsSinceEpoch % 500;
    final rawWhen = tz.TZDateTime.now(tz.local).add(
      Duration(milliseconds: (minutes * 60000).round()),
    );
    // Smart timing: a scheduled message landing in quiet hours shifts
    // to the morning rather than waking anyone — it is Nova-initiated
    // (deferrable), unlike explicit user reminders.
    final when = await QuietHours.adjust(rawWhen);
    await fln.zonedSchedule(
      id: _onceIdBase + id,
      title: 'Nova — scheduled message',
      body: prompt,
      scheduledDate: when,
      payload: '$schedPrefix$prompt',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'nova_routines',
          'Routines',
          channelDescription: 'Scheduled routines you created',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
    final at = DateTime.now().add(
      Duration(milliseconds: (minutes * 60000).round()),
    );
    return {
      'scheduled': prompt,
      'fires_at':
          '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
    };
  }
}
