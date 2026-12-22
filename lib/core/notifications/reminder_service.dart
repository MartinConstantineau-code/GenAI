import 'dart:async';
import 'quiet_hours.dart';

import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../briefing/briefing_data.dart';
import 'notification_log.dart';
import '../tts/tts_service.dart';

/// Background entry point for reminder action taps (snooze/complete) —
/// runs in a separate isolate when the app isn't in the foreground.
@pragma('vm:entry-point')
void notificationActionBackground(NotificationResponse response) {
  ReminderService.instance.handleAction(response);
}

/// Schedules local reminder notifications. Initialized lazily on first use —
/// no startup cost, no permission prompt until the user actually asks for a
/// reminder. Uses inexact scheduling so no special alarm permission is
/// needed; Android may batch short delays by a few minutes under doze.
class ReminderService {
  ReminderService._();

  static final instance = ReminderService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  int _nextId = 1;

  /// Plugin init without any permission prompt — safe at app startup.
  /// Public so schedulers re-arming alarms at startup don't trigger
  /// the permission dialog before the user ever asked for anything.
  Future<bool> initializeCore() => _initCore();

  Future<bool> _initCore() async {
    if (_initialized) return true;
    // Notifications are Android/iOS-only surfaces — on desktop the plugin
    // throws when initialized without platform settings. Everything that
    // depends on reminders simply no-ops instead of crashing the app.
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    tz_data.initializeTimeZones();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    final ok = await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (r) {
        if (r.actionId != null && r.actionId!.isNotEmpty) {
          handleAction(r);
        } else {
          _responseController.add(r);
        }
      },
      onDidReceiveBackgroundNotificationResponse: notificationActionBackground,
    );
    if (ok == false) return false;
    _initialized = true;
    return true;
  }

  /// Full init including the permission prompt — only on paths where the
  /// user actually asked for something notification-backed.
  Future<bool> initialize() async {
    if (!await _initCore()) return false;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await android?.requestNotificationsPermission();
    return true;
  }

  /// Warm taps on notifications (cold taps are read once by main via
  /// getNotificationAppLaunchDetails). Payload 'nova_morning' means the
  /// morning briefing. Created eagerly: subscribers attach before the
  /// plugin initializes, and a lazy controller would hand them a dead
  /// stream.
  final _responseController =
      StreamController<NotificationResponse>.broadcast();

  Stream<NotificationResponse> get responses => _responseController.stream;

  static const briefingPayload = 'nova_morning';
  static const _briefingId = 4242;

  /// Schedule [text] to fire [minutes] from now. Returns the tool-facing
  /// result map.
  Future<Map<String, dynamic>> schedule(String text, double minutes) async {
    if (!await initialize()) {
      return {'error': 'notifications unavailable on this device'};
    }
    final when = tz.TZDateTime.from(
      DateTime.now().add(Duration(milliseconds: (minutes * 60000).round())),
      tz.local,
    );
    await _plugin.zonedSchedule(
      id: _nextId++,
      title: 'Nova reminder',
      body: text,
      scheduledDate: when,
      payload: 'reminder|$text',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'nova_reminders',
          'Reminders',
          channelDescription: 'Reminders you asked Nova to schedule',
          importance: Importance.high,
          priority: Priority.high,
          actions: [
            AndroidNotificationAction('snooze', 'Snooze 10 min'),
            AndroidNotificationAction('done', 'Complete'),
          ],
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
    // Reminders speak up: while the process is alive the in-app timer
    // beats the notification to it and says the reminder aloud. The
    // notification stays as the visible + killed-app fallback.
    Timer(Duration(milliseconds: (minutes * 60000).round()), () {
      TtsService.instance.speak('Reminder: $text');
      NotificationLog.add('fired', text);
    });
    BriefingData.trackReminder(text, when.toLocal());
    NotificationLog.add('scheduled', text);
    return {
      'status': 'reminder scheduled',
      'text': text,
      'fires_at': when.toLocal().toIso8601String(),
    };
  }

  /// Snooze/complete taps on a reminder notification. Idempotent — both
  /// the foreground and background isolate may see the same tap.
  Future<void> handleAction(NotificationResponse response) async {
    final payload = response.payload ?? '';
    if (!payload.startsWith('reminder|')) return;
    final text = payload.substring('reminder|'.length);
    if (text.isEmpty) return;
    await _initCore();
    if (response.id != null) await _plugin.cancel(id: response.id!);
    if (response.actionId == 'snooze') {
      final when = tz.TZDateTime.from(
        DateTime.now().add(const Duration(minutes: 10)),
        tz.local,
      );
      await _plugin.zonedSchedule(
        id: _nextId++,
        title: 'Nova reminder',
        body: text,
        scheduledDate: when,
        payload: payload,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'nova_reminders',
            'Reminders',
            channelDescription: 'Reminders you asked Nova to schedule',
            importance: Importance.high,
            priority: Priority.high,
            actions: [
              AndroidNotificationAction('snooze', 'Snooze 10 min'),
              AndroidNotificationAction('done', 'Complete'),
            ],
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      await BriefingData.trackReminder(text, when.toLocal());
      NotificationLog.add('snoozed', text);
    } else if (response.actionId == 'done') {
      await BriefingData.untrackReminder(text);
      NotificationLog.add('completed', text);
    }
  }

  /// Daily repeating notification at [hour]:[minute] whose tap makes Nova
  /// generate and speak the morning briefing. Exact-alarm permission is
  /// deliberately not required — a few minutes of doze drift is fine for
  /// a briefing.
  Future<void> scheduleBriefing(int hour, int minute) async {
    if (!await initialize()) return;
    final now = tz.TZDateTime.now(tz.local);
    var first = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (first.isBefore(now)) {
      first = first.add(const Duration(days: 1));
    }
    await _plugin.zonedSchedule(
      id: _briefingId,
      title: 'Good morning',
      body: 'Tap for your Nova briefing',
      scheduledDate: first,
      payload: briefingPayload,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'nova_briefing',
          'Morning briefing',
          channelDescription: 'Your daily Nova morning briefing',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  Future<void> cancelBriefing() async {
    if (!await initialize()) return;
    await _plugin.cancel(id: _briefingId);
  }

  /// Weekly wellbeing reflection — Sunday evening by default. Nova looks
  /// back at the week's moods and journal streak and writes a gentle
  /// reflection. Same replace-by-id idempotence as the briefing.
  static const weeklyWellbeingPayload = 'wellbeing-weekly';
  static const _weeklyWellbeingId = 6300;

  Future<void> scheduleWeeklyWellbeing({
    int weekday = DateTime.sunday,
    int hour = 18,
  }) async {
    if (!await initialize()) return;
    final now = tz.TZDateTime.now(tz.local);
    var first = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
    );
    while (first.weekday != weekday || first.isBefore(now)) {
      first = first.add(const Duration(days: 1));
    }
    await _plugin.zonedSchedule(
      id: _weeklyWellbeingId,
      title: 'Your week in review',
      body: 'Tap for a gentle reflection on your week',
      scheduledDate: first,
      payload: weeklyWellbeingPayload,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'nova_wellbeing',
          'Wellbeing',
          channelDescription: 'Weekly wellbeing reflection',
          importance: Importance.defaultImportance,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );
  }

  Future<void> cancelWeeklyWellbeing() async {
    if (!await initialize()) return;
    await _plugin.cancel(id: _weeklyWellbeingId);
  }

  /// Smart suggestions: for each of today's calendar events that hasn't
  /// started yet, a "leaving soon?" heads-up notification 30 minutes
  /// before. These are real OS alarms, so they fire even with Nova dead.
  /// Re-armed on every startup — ids are a fixed range, fully replaced
  /// each time, so stale alerts can't survive a changed calendar.
  static const eventAlertBase = 5000;
  static const _maxEventAlerts = 8;

  Future<void> scheduleEventAlerts() async {
    try {
      if (!await _initCore()) return;
      for (var i = 0; i < _maxEventAlerts; i++) {
        await _plugin.cancel(id: eventAlertBase + i);
      }
      final events = await BriefingData.todayEventList(askPermission: false);
      final now = DateTime.now();
      var slot = 0;
      for (final e in events) {
        if (slot >= _maxEventAlerts) break;
        final start = e.start;
        if (start == null) continue;
        final alertAt = start.subtract(const Duration(minutes: 30));
        if (alertAt.isBefore(now)) continue;
        // Quiet hours: an event heads-up is time-critical — shifting it
        // past the event makes it useless, so during quiet hours it is
        // dropped entirely rather than deferred into noise.
        if (await QuietHours.insideWindowNow(
              tz.TZDateTime.from(alertAt, tz.local),
            )) {
          continue;
        }
        final hh = start.hour.toString().padLeft(2, '0');
        final mm = start.minute.toString().padLeft(2, '0');
        await _plugin.zonedSchedule(
          id: eventAlertBase + slot++,
          title: 'Leaving soon?',
          body: '${e.title} starts at $hh:$mm',
          scheduledDate: tz.TZDateTime.from(alertAt, tz.local),
          payload: 'nova_event',
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'nova_events',
              'Event heads-up',
              channelDescription: 'Proactive heads-up before calendar events',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
        NotificationLog.add('event', '${e.title} starts at $hh:$mm');
      }
    } catch (_) {}
  }

  /// Cold-start payload when a notification tap launched the app.
  /// Permission-free: safe to call at every startup.
  Future<String?> launchPayload() async {
    if (!await _initCore()) return null;
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp ?? false) {
      return details?.notificationResponse?.payload;
    }
    return null;
  }
}
