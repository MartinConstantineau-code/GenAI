import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

/// Smart notification timing: urgency tiers decide WHEN Nova may
/// interrupt. User-set reminders are critical — they always fire, the
/// user explicitly asked. Routines, event heads-ups and scheduled
/// messages are normal priority: inside quiet hours they shift to the
/// quiet end rather than waking anyone. Low-priority items (digest-style
/// suggestions) simply aren't posted as alarms at all.
class QuietHours {
  QuietHours._();

  static const enabledKey = 'nova_quiet_enabled';
  static const startKey = 'nova_quiet_start'; // minutes of day
  static const endKey = 'nova_quiet_end';

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? false;
  }

  static Future<(int, int)> window() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      prefs.getInt(startKey) ?? 22 * 60, // default 22:00
      prefs.getInt(endKey) ?? 7 * 60, // default 07:00
    );
  }

  /// True when [time] falls inside the quiet window. Windows crossing
  /// midnight (22:00→07:00) are the normal case and handled by the
  /// wrap-around branch.
  static bool insideWindow(
    tz.TZDateTime time,
    int startMinutes,
    int endMinutes,
  ) {
    final m = time.hour * 60 + time.minute;
    if (startMinutes == endMinutes) return false;
    if (startMinutes < endMinutes) {
      return m >= startMinutes && m < endMinutes;
    }
    return m >= startMinutes || m < endMinutes;
  }

  /// Convenience: is [time] inside the quiet window, accounting for the
  /// enabled flag — false when quiet hours are off entirely.
  static Future<bool> insideWindowNow(tz.TZDateTime time) async {
    if (!await isEnabled()) return false;
    final (start, end) = await window();
    return insideWindow(time, start, end);
  }

  /// Shift a normal-priority notification out of quiet hours: if it
  /// lands inside the window it moves to the window's end (same day or
  /// next morning, whichever the end implies). Critical notifications
  /// (user reminders) never call this.
  static Future<tz.TZDateTime> adjust(tz.TZDateTime when) async {
    if (!await isEnabled()) return when;
    final (start, end) = await window();
    if (!insideWindow(when, start, end)) return when;
    var out = tz.TZDateTime(
      tz.local,
      when.year,
      when.month,
      when.day,
      end ~/ 60,
      end % 60,
    );
    // 23:30 inside a 22:00→07:00 window: the same-day 07:00 end is
    // already past, so the real end is tomorrow morning. At 02:00 the
    // same-day end is still ahead and used as-is.
    if (out.isBefore(when)) out = out.add(const Duration(days: 1));
    return out;
  }
}
