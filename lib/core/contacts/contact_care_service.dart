import 'dart:convert';

import 'package:flutter_contacts/flutter_contacts.dart' as contacts;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Contact-based care: birthdays today get an automatic heads-up
/// notification, and the user can keep a "keep in touch" list — people
/// they want to be nudged to reach out to every N days. Checked once per
/// day at startup (same re-arm moment as routines/briefings), so a phone
/// that's used daily never misses one.
class ContactCareService {
  ContactCareService._();

  static const _touchKey = 'nova_keep_in_touch';
  static const _lastRunKey = 'nova_contact_care_last';
  static const _touchLogKey = 'nova_keep_in_touch_log';

  static final _notifications = FlutterLocalNotificationsPlugin();

  /// Keep-in-touch entries: [{"name": "Mom", "days": 14}].
  static Future<List<Map<String, dynamic>>> entries() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_touchKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> addEntry(String name, int days) async {
    final list = await entries();
    list.removeWhere(
      (e) => (e['name'] as String).toLowerCase() == name.toLowerCase(),
    );
    list.add({'name': name, 'days': days});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_touchKey, jsonEncode(list));
  }

  static Future<void> removeEntry(String name) async {
    final list = await entries();
    list.removeWhere(
      (e) => (e['name'] as String).toLowerCase() == name.toLowerCase(),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_touchKey, jsonEncode(list));
  }

  /// Runs at most once per calendar day — posts birthday notifications
  /// and due keep-in-touch nudges.
  static Future<void> dailyCheck() async {
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (prefs.getString(_lastRunKey) == today) return;
    await prefs.setString(_lastRunKey, today);
    var id = 6400;
    await _checkBirthdays(id);
    id += 10;
    await _checkKeepInTouch(prefs, id);
  }

  static Future<void> _checkBirthdays(int baseId) async {
    try {
      final status = await contacts.FlutterContacts.permissions.request(
        contacts.PermissionType.read,
      );
      if (status != contacts.PermissionStatus.granted) return;
      final list = await contacts.FlutterContacts.getAll(
        properties: {contacts.ContactProperty.event},
      );
      final now = DateTime.now();
      for (final c in list) {
        for (final ev in c.events) {
          if (ev.label.label != contacts.EventLabel.birthday) continue;
          if (ev.month == now.month && ev.day == now.day) {
            final name = c.displayName ?? 'Someone';
            await _notifications.show(
              id: baseId++,
              title: '🎂 ' + name + "'s birthday today",
              body: 'Tap to have Nova draft a birthday message',
              notificationDetails: const NotificationDetails(
                android: AndroidNotificationDetails(
                  'nova_care',
                  'Contacts',
                  channelDescription: 'Birthdays and keep-in-touch nudges',
                  importance: Importance.defaultImportance,
                ),
              ),
              payload: 'birthday:' + name,
            );
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _checkKeepInTouch(
    SharedPreferences prefs,
    int baseId,
  ) async {
    final list = await entries();
    if (list.isEmpty) return;
    Map<String, dynamic> log;
    try {
      log = Map<String, dynamic>.from(
        jsonDecode(prefs.getString(_touchLogKey) ?? '{}') as Map,
      );
    } catch (_) {
      log = {};
    }
    final now = DateTime.now();
    var changed = false;
    for (final e in list) {
      final name = e['name'] as String;
      final days = (e['days'] as num).toInt();
      final lastStr = log[name] as String?;
      final last = lastStr != null ? DateTime.tryParse(lastStr) : null;
      final due = last == null || now.difference(last).inDays >= days;
      if (!due) continue;
      // First nudge marks the timer — reaching out resets it by tapping
      // the notification, which the user can also clear manually.
      log[name] = now.toIso8601String();
      changed = true;
      await _notifications.show(
        id: baseId++,
        title: 'Time to reach out to ' + name + '?',
        body: "It's been a while — tap to draft a message with Nova",
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'nova_care',
            'Contacts',
            channelDescription: 'Birthdays and keep-in-touch nudges',
            importance: Importance.defaultImportance,
          ),
        ),
        payload: 'reachout:' + name,
      );
    }
    if (changed) await prefs.setString(_touchLogKey, jsonEncode(log));
  }
}
