import 'dart:convert';

import 'package:device_calendar/device_calendar.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_contacts/flutter_contacts.dart' as contacts;
import 'package:shared_preferences/shared_preferences.dart';

/// Gathers the factual ingredients for the morning briefing: weather for
/// the user's chosen city, today's calendar events, and pending reminders.
/// Every source is optional and fails silent — the briefing must never
/// be blocked by a missing permission or a flaky network.
class BriefingData {
  static const cityKey = 'nova_briefing_city';

  /// Facts ready to paste into the briefing prompt, or empty when
  /// nothing is available.
  static const _weekdays = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday',
    'Sunday',
  ];
  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July',
    'August', 'September', 'October', 'November', 'December',
  ];

  /// Briefing section toggles — the user composes their briefing in
  /// Settings; everything defaults on.
  static const sectionKeys = {
    'weather': 'nova_bsec_weather',
    'calendar': 'nova_bsec_calendar',
    'reminders': 'nova_bsec_reminders',
    'news': 'nova_bsec_news',
    'markets': 'nova_bsec_markets',
    'notifications': 'nova_bsec_notifications',
  };

  /// Inbox triage digest: groups the notifications other apps posted
  /// (collected by NovaNotificationListener with the user's special
  /// permission) into per-app counts with the newest few titles.
  /// Consumes the log once read — entries are only digested once.
  static Future<String?> _notificationDigest(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString('notif_log');
      if (raw == null || raw.isEmpty) return null;
      await prefs.setString('notif_log', '[]');
      final list = jsonDecode(raw) as List<dynamic>;
      if (list.isEmpty) return null;
      final byApp = <String, List<Map<String, dynamic>>>{};
      for (final e in list) {
        final map = Map<String, dynamic>.from(e as Map);
        byApp.putIfAbsent(map['app'] as String? ?? 'Unknown', () => [])
            .add(map);
      }
      final chunks = <String>[];
      byApp.forEach((app, entries) {
        final newest = entries.last['title'] as String? ?? '';
        chunks.add(entries.length == 1
            ? '1 from ' + app + ' ("' + newest + '")'
            : entries.length.toString() +
                ' from ' +
                app +
                ' (latest: "' +
                newest +
                '")');
      });
      return chunks.join('; ') + '.';
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _sectionOn(SharedPreferences prefs, String key) async {
    return prefs.getBool(sectionKeys[key]!) ?? true;
  }

  static Future<String> collect() async {
    final parts = <String>[];
    // The model cannot know today's date — state it as a fact or it
    // hallucinates the weekday.
    final now = DateTime.now();
    parts.add('Today is ${_weekdays[now.weekday - 1]}, '
        '${_months[now.month - 1]} ${now.day}, ${now.year}.');
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    if (prefs != null && await _sectionOn(prefs, 'weather')) {
      final weather = await _weather();
      if (weather != null) parts.add('Weather: $weather.');
    }
    if (prefs != null && await _sectionOn(prefs, 'calendar')) {
      final events = await todayEvents();      if (events.isNotEmpty) {
        parts.add("Today's calendar events: ${events.join('; ')}.");
      }
    }
    if (prefs != null && await _sectionOn(prefs, 'reminders')) {
      final reminders = await pendingReminders();
      if (reminders.isNotEmpty) {
        parts.add('Pending reminders: ${reminders.join('; ')}.');
      }
    }
    if (prefs != null && await _sectionOn(prefs, 'news')) {
      final news = await _news();      if (news.isNotEmpty) parts.add('Top headlines: ${news.join('; ')}.');
    }
    if (prefs != null && await _sectionOn(prefs, 'markets')) {
      final markets = await _markets();      if (markets != null) parts.add('Markets: $markets.');
    }
    // Birthdays ride the calendar section — both are "what matters today".
    if (prefs != null && await _sectionOn(prefs, 'calendar')) {
      final birthdays = await _upcomingBirthdays();
      if (birthdays.isNotEmpty) {
        parts.add('Upcoming birthdays: ' + birthdays.join('; ') + '.');
      }
    }
        if (prefs != null && await _sectionOn(prefs, 'notifications')) {
      final digest = await _notificationDigest(prefs);
      if (digest != null) parts.add('Notifications since last briefing: ' + digest);
    }
    return parts.join('\n');
  }

  /// Read pending reminders as a JSON string — string lists are unsafe
  /// in shared_preferences (legacy encoding roundtrip bug), see
  /// MemoryService.
  static Future<List<String>> _readReminderEntries(
      SharedPreferences prefs) async {
    final raw = prefs.getString('nova_pending_reminders');
    if (raw != null) {
      try {
        return (jsonDecode(raw) as List).map((e) => e.toString()).toList();
      } catch (_) {
        return [];
      }
    }
    try {
      return prefs.getStringList('nova_pending_reminders') ?? [];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _writeReminderEntries(
      SharedPreferences prefs, List<String> entries) async {
    await prefs.setString('nova_pending_reminders', jsonEncode(entries));
  }

  /// Pending reminders persisted when scheduled, pruned once past.
  static Future<List<String>> pendingReminders() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = await _readReminderEntries(prefs);
      final now = DateTime.now().millisecondsSinceEpoch;
      final pending = <String>[];
      final keep = <String>[];
      for (final r in raw) {
        final at = int.tryParse(r.split('|').first) ?? 0;
        if (at > now) {
          keep.add(r);
          pending.add(r.split('|').skip(1).join('|'));
        }
      }
      if (keep.length != raw.length) {
        await _writeReminderEntries(prefs, keep);
      }
      return pending;
    } catch (_) {
      return [];
    }
  }

  static Future<void> trackReminder(String text, DateTime firesAt) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = await _readReminderEntries(prefs);
      raw.add('${firesAt.millisecondsSinceEpoch}|$text');
      await _writeReminderEntries(prefs, raw);
    } catch (_) {}
  }

  /// Drop every pending entry whose text matches — used by the
  /// "Complete" notification action.
  static Future<void> untrackReminder(String text) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = await _readReminderEntries(prefs);
      final keep = raw
          .where((r) => r.split('|').skip(1).join('|') != text)
          .toList();
      if (keep.length != raw.length) {
        await _writeReminderEntries(prefs, keep);
      }
    } catch (_) {}
  }

  /// Headlines from public RSS — CBC first (Canadian user), BBC as
  /// fallback. Both are free, keyless, plain XML. Regex parsing is
  /// deliberate: pulling in an XML library for three titles is not
  /// worth the dependency weight.
  static Future<List<String>> _news() async {
    for (final url in [
      'https://www.cbc.ca/cmlink/rss-topstories',
      'https://feeds.bbci.co.uk/news/rss.xml',
    ]) {
      try {
        final res = await http.get(Uri.parse(url));
        final titles = RegExp(
                r'<item>.*?<title>(?:<!\[CDATA\[)?(.*?)(?:\]\]>)?</title>',
                dotAll: true)
            .allMatches(res.body)
            .map((m) => m.group(1)?.trim() ?? '')
            .where((t) => t.isNotEmpty)
            .take(3)
            .toList();
        if (titles.isNotEmpty) return titles;
      } catch (_) {}
    }
    return [];
  }

  /// Crypto from CoinGecko (keyless) plus the S&P 500 from Yahoo's
  /// keyless chart endpoint. One compact line, fail-silent per leg.
  static Future<String?> _markets() async {
    final bits = <String>[];
    try {
      final res = await http.get(Uri.parse(
        'https://api.coingecko.com/api/v3/simple/price'
        '?ids=bitcoin,ethereum&vs_currencies=usd&include_24hr_change=true',
      ));
      final body = jsonDecode(res.body);
      for (final (id, sym) in [('bitcoin', 'BTC'), ('ethereum', 'ETH')]) {
        final row = body[id];
        if (row is Map) {
          final price = (row['usd'] as num).round();
          final change = (row['usd_24h_change'] as num?)?.toStringAsFixed(1);
          bits.add('$sym \$$price${change != null ? ' ($change%)' : ''}');
        }
      }
    } catch (_) {}
    try {
      final res = await http.get(
        Uri.parse(
            'https://query1.finance.yahoo.com/v8/finance/chart/%5EGSPC?interval=1d&range=1d'),
        headers: {'User-Agent': 'Mozilla/5.0'},
      );
      final meta = jsonDecode(res.body)['chart']['result'][0]['meta'];
      final price = meta['regularMarketPrice'] as num?;
      final prev = meta['chartPreviousClose'] as num?;
      if (price != null && prev != null && prev > 0) {
        final pct = ((price - prev) / prev * 100).toStringAsFixed(1);
        bits.add('S&P 500 ${price.round()} ($pct%)');
      }
    } catch (_) {}
    if (bits.isEmpty) return null;
    return bits.join(', ');
  }

  /// Open-Meteo, free and keyless. GPS first when location permission
  /// is already granted (never prompts — a briefing must not surprise-
  /// prompt), falling back to the typed city from Settings.
  static Future<String?> _weather() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      double? lat;
      double? lon;
      String place = '';
      try {
        if (await Geolocator.isLocationServiceEnabled()) {
          var perm = await Geolocator.checkPermission();
          if (perm == LocationPermission.whileInUse ||
              perm == LocationPermission.always) {
            final pos = await Geolocator.getLastKnownPosition() ??
                await Geolocator.getCurrentPosition(
                  locationSettings: const LocationSettings(
                    accuracy: LocationAccuracy.low,
                    timeLimit: Duration(seconds: 4),
                  ),
                );
            lat = pos.latitude;
            lon = pos.longitude;
            place = 'your location';
          }
        }
      } catch (_) {}
      if (lat == null || lon == null) {
        final city = prefs.getString(cityKey)?.trim() ?? '';
        if (city.isEmpty) return null;
        lat = prefs.getDouble('${cityKey}_lat');
        lon = prefs.getDouble('${cityKey}_lon');
        if (lat == null || lon == null) {
          final geo = await http.get(Uri.parse(
            'https://geocoding-api.open-meteo.com/v1/search'
            '?name=${Uri.encodeComponent(city)}&count=1',
          ));
          final results = jsonDecode(geo.body)['results'];
          if (results is! List || results.isEmpty) return null;
          lat = (results.first['latitude'] as num).toDouble();
          lon = (results.first['longitude'] as num).toDouble();
          await prefs.setDouble('${cityKey}_lat', lat);
          await prefs.setDouble('${cityKey}_lon', lon);
        }
        place = city;
      }
      final wx = await http.get(Uri.parse(
        'https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon'
        '&current=temperature_2m,weathercode'
        '&daily=temperature_2m_max,temperature_2m_min&timezone=auto',
      ));
      final body = jsonDecode(wx.body);
      final cur = body['current'];
      final daily = body['daily'];
      final temp = (cur['temperature_2m'] as num).round();
      final code = cur['weathercode'] as int;
      final hi = (daily['temperature_2m_max'] as List).first as num;
      final lo = (daily['temperature_2m_min'] as List).first as num;
      return '${_describe(code)} in $place, $temp°C now, '
          'high ${hi.round()}° low ${lo.round()}°';
    } catch (_) {
      return null;
    }
  }

  /// WMO weather codes to plain words.
  static String _describe(int code) {
    if (code == 0) return 'clear sky';
    if (code <= 2) return 'partly cloudy';
    if (code == 3) return 'overcast';
    if (code <= 48) return 'foggy';
    if (code <= 57) return 'drizzle';
    if (code <= 67) return 'rain';
    if (code <= 77) return 'snow';
    if (code <= 82) return 'rain showers';
    if (code <= 86) return 'snow showers';
    if (code >= 95) return 'thunderstorm';
    return 'mixed conditions';
  }

  /// Today's events as structured (title, start) pairs. Public so the
  /// smart-suggestions scheduler can reuse the same query.
  static Future<List<({String title, DateTime? start})>> todayEventList({bool askPermission = true}) async {
    try {
      final plugin = DeviceCalendarPlugin();
      final perm = await plugin.hasPermissions();
      var granted = perm.isSuccess && (perm.data ?? false);
      if (!granted && askPermission) {
        final req = await plugin.requestPermissions();
        granted = req.isSuccess && (req.data ?? false);
      }
      if (!granted) return [];
      final calendars = await plugin.retrieveCalendars();
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day);
      final end = start.add(const Duration(days: 1));
      final events = <({String title, DateTime? start})>[];
      for (final cal in calendars.data ?? []) {
        final result = await plugin.retrieveEvents(
          cal.id,
          RetrieveEventsParams(startDate: start, endDate: end),
        );
        for (final e in result.data ?? []) {
          final title = e.title;
          if (title == null || title.isEmpty) continue;
          events.add((title: title, start: e.start));
        }
      }
      return events;
    } catch (_) {
      return [];
    }
  }

  static Future<List<String>> todayEvents() async {
    final list = await todayEventList();
    final events = list.map((e) {
      final t = e.start;
      final time = t != null
          ? '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'
          : 'all day';
      return '$time ${e.title}';
    }).toList();
    events.sort();
    return events.take(6).toList();
  }

  /// Contacts with birthdays within a week — close enough to mention
  /// in a morning briefing, far enough to still act on.
  static Future<List<String>> _upcomingBirthdays() async {
    try {
      final status = await contacts.FlutterContacts.permissions
          .request(contacts.PermissionType.read);
      if (status != contacts.PermissionStatus.granted) return [];
      final all = await contacts.FlutterContacts.getAll(
        properties: {
          contacts.ContactProperty.name,
          contacts.ContactProperty.event,
        },
      );
      final now = DateTime.now();
      final out = <String>[];
      for (final c in all) {
        for (final ev in c.events) {
          if (ev.label.label != contacts.EventLabel.birthday) continue;
          var next = DateTime(now.year, ev.month, ev.day);
          if (next.isBefore(now)) {
            next = DateTime(now.year + 1, ev.month, ev.day);
          }
          final days = next.difference(now).inDays;
          if (days <= 7) {
            final when = days == 0 ? 'today' : 'in ' + days.toString() + ' day' + (days == 1 ? '' : 's');
            out.add((c.displayName ?? 'Unknown') + ' ' + when);
          }
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

}
