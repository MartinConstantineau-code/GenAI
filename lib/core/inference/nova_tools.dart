import 'dart:io';
import 'dart:math' as math;

import 'package:add_2_calendar/add_2_calendar.dart';
import 'package:android_intent_plus/android_intent.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as contacts;
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'package:torch_light/torch_light.dart';

import '../imagegen/image_gen_service.dart';
import '../memory/memory_service.dart';
import '../notifications/reminder_service.dart';
import '../routines/routine_service.dart';
import '../focus/focus_mode.dart';
import '../wellbeing/wellbeing_service.dart';
import '../usage/usage_stats.dart';

/// Built-in tools Nova exposes to the on-device model. datetime, calculate
/// and battery run locally and offline; web_search needs connectivity;
/// reminders fire even after the app closes.
const _settingsChannel = MethodChannel('nova/settings');

class NovaTools {
  /// The tool list the active focus mode allows — disabled tools never
  /// reach the model at all, so it can't even try to call them.
  static Future<List<Tool>> activeDefinitions() async {
    final mode = await FocusMode.active();
    if (mode.disabledTools.isEmpty) return definitions;
    return definitions
        .where((t) => !mode.disabledTools.contains(t.name))
        .toList();
  }

  static final definitions = <Tool>[
    const Tool(
      name: 'get_current_datetime',
      description:
          'Get the current local date, time and weekday. Call this whenever '
          'the user asks about the time, date, day of week, or anything '
          'relative like "today", "tomorrow" or "in 3 days".',
      parameters: {'type': 'object', 'properties': <String, dynamic>{}},
    ),
    const Tool(
      name: 'calculate',
      description:
          'Evaluate a math expression precisely. Supports + - * / % ^ and '
          'parentheses. Call this for any arithmetic instead of computing '
          'in your head.',
      parameters: {
        'type': 'object',
        'properties': {
          'expression': {
            'type': 'string',
            'description': 'The math expression, e.g. "(42 + 17) * 3.5"',
          },
        },
        'required': ['expression'],
      },
    ),
    const Tool(
      name: 'web_search',
      description:
          'Search the web for current information. Use this when the user '
          'asks about news, facts, or anything you do not know. Returns '
          'result titles, snippets and links.',
      parameters: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': 'The search query'},
        },
        'required': ['query'],
      },
    ),
    const Tool(
      name: 'create_reminder',
      description:
          'Schedule a reminder notification. Use when the user asks to be '
          'reminded about something. Convert the requested delay to minutes.',
      parameters: {
        'type': 'object',
        'properties': {
          'text': {
            'type': 'string',
            'description': 'What to remind the user about',
          },
          'in_minutes': {
            'type': 'number',
            'description': 'Minutes from now when the reminder should fire',
          },
        },
        'required': ['text', 'in_minutes'],
      },
    ),
    const Tool(
      name: 'read_webpage',
      description:
          'Fetch and read the full text content of a web page. Use after '
          'web_search when snippets are not enough, or when the user '
          'shares a link and asks about it.',
      parameters: {
        'type': 'object',
        'properties': {
          'url': {'type': 'string', 'description': 'The page URL to fetch'},
        },
        'required': ['url'],
      },
    ),
    const Tool(
      name: 'schedule_message',
      description:
          'Schedule a prompt for yourself to act on later — use when the '
          'user asks you to do something at a future time, e.g. "in 30 '
          'minutes check the weather" or "tonight at 8, ask me about my '
          'day". The prompt fires as a notification; tapping it makes you '
          'run the prompt. NOT for simple reminders — use create_reminder '
          'for those.',
      parameters: {
        'type': 'object',
        'properties': {
          'prompt': {
            'type': 'string',
            'description': 'The instruction to run when the time comes',
          },
          'in_minutes': {
            'type': 'number',
            'description': 'Minutes from now when it should fire',
          },
        },
        'required': ['prompt', 'in_minutes'],
      },
    ),
    const Tool(
      name: 'create_routine',
      description:
          'Create a recurring automation: a prompt you will run on a '
          'schedule, e.g. "every weekday at 8am check my calendar". The '
          'prompt can include conditions ("if it rains, remind me to take '
          'an umbrella") — you evaluate them when it runs. Routines can '
          'chain: a routine prompt may use schedule_message to trigger '
          'follow-up actions.',
      parameters: {
        'type': 'object',
        'properties': {
          'prompt': {
            'type': 'string',
            'description': 'What to do each time the routine fires',
          },
          'hour': {'type': 'number', 'description': 'Hour of day, 0-23'},
          'minute': {'type': 'number', 'description': 'Minute, 0-59'},
          'weekdays': {
            'type': 'string',
            'description':
                'Comma-separated weekdays 1=Mon..7=Sun, e.g. "1,2,3,4,5" '
                'for weekdays or "1,2,3,4,5,6,7" for daily',
          },
        },
        'required': ['prompt', 'hour', 'minute', 'weekdays'],
      },
    ),
    const Tool(
      name: 'list_routines',
      description:
          'List the user\'s saved automations with their schedules. Use '
          'before running or editing one.',
      parameters: {'type': 'object', 'properties': {}},
    ),
    const Tool(
      name: 'run_routine',
      description:
          'Run one of the user\'s saved automations right now by its id. '
          'The routine\'s prompt executes immediately as if its schedule '
          'fired — you receive it as your next task.',
      parameters: {
        'type': 'object',
        'properties': {
          'id': {'type': 'string', 'description': 'Routine id from list_routines'},
        },
        'required': ['id'],
      },
    ),
    const Tool(
      name: 'delete_routine',
      description:
          'Delete a recurring automation by its prompt text. Use when the '
          'user asks to stop or remove a routine.',
      parameters: {
        'type': 'object',
        'properties': {
          'prompt_contains': {
            'type': 'string',
            'description': 'Text the routine prompt contains',
          },
        },
        'required': ['prompt_contains'],
      },
    ),
    const Tool(
      name: 'draft_message',
      description:
          'Open the SMS app with a pre-written message to a contact. Use '
          'when the user asks to text someone — the user reviews and '
          'sends it themselves, nothing sends automatically.',
      parameters: {
        'type': 'object',
        'properties': {
          'contact': {
            'type': 'string',
            'description': 'Contact name to look up',
          },
          'message': {'type': 'string', 'description': 'The draft text'},
        },
        'required': ['contact', 'message'],
      },
    ),
    const Tool(
      name: 'call_contact',
      description:
          'Open the phone dialer with a contact\'s number pre-filled. Use '
          'when the user asks to call or phone someone.',
      parameters: {
        'type': 'object',
        'properties': {
          'contact': {'type': 'string', 'description': 'Contact name'},
        },
        'required': ['contact'],
      },
    ),
    const Tool(
      name: 'log_mood',
      description:
          'Record the user\'s mood when they share how they feel — '
          'especially in journal conversations. 1 is very low, 5 is great.',
      parameters: {
        'type': 'object',
        'properties': {
          'mood': {'type': 'number', 'description': 'Mood 1-5'},
          'note': {
            'type': 'string',
            'description': 'Short reason, e.g. "tired after work"',
          },
        },
        'required': ['mood'],
      },
    ),
    const Tool(
      name: 'upcoming_birthdays',
      description:
          'List contacts with birthdays in the next 30 days. Use when the '
          'user asks about birthdays or who to congratulate soon.',
      parameters: {'type': 'object', 'properties': <String, dynamic>{}},
    ),
    const Tool(
      name: 'get_battery_level',
      description:
          'Get the device battery level as a percentage and whether it is '
          'charging. Use when the user asks about battery or charge state.',
      parameters: {'type': 'object', 'properties': <String, dynamic>{}},
    ),
    const Tool(
      name: 'open_device_settings',
      description:
          'Open a device settings panel: wifi, bluetooth, display, location, '
          'apps, battery, or general settings. Use when the user wants to '
          'change a system setting or connect to wifi/bluetooth.',
      parameters: {
        'type': 'object',
        'properties': {
          'panel': {
            'type': 'string',
            'description':
                'One of: wifi, bluetooth, display, location, apps, battery, settings',
          },
        },
        'required': ['panel'],
      },
    ),
    const Tool(
      name: 'set_volume',
      description:
          'Set the media volume as a percentage 0-100. Use when the user '
          'asks to turn the volume up, down, mute or set a level.',
      parameters: {
        'type': 'object',
        'properties': {
          'percent': {
            'type': 'integer',
            'description': 'Volume percentage 0-100',
          },
        },
        'required': ['percent'],
      },
    ),
    const Tool(
      name: 'set_brightness',
      description:
          'Set screen brightness as a percentage 1-100. Requires a one-time '
          'system permission the user grants the first time.',
      parameters: {
        'type': 'object',
        'properties': {
          'percent': {
            'type': 'integer',
            'description': 'Brightness percentage 1-100',
          },
        },
        'required': ['percent'],
      },
    ),
    const Tool(
      name: 'toggle_flashlight',
      description:
          'Turn the device flashlight (torch) on or off. Use when the user '
          'asks for light, flashlight or torch.',
      parameters: {
        'type': 'object',
        'properties': {
          'on': {
            'type': 'boolean',
            'description': 'true to turn the flashlight on, false for off',
          },
        },
        'required': ['on'],
      },
    ),
    const Tool(
      name: 'set_alarm',
      description:
          'Set an alarm in the device clock app at a given time of day. Use '
          'when the user asks for an alarm or to be woken up. Times are in '
          '24h format.',
      parameters: {
        'type': 'object',
        'properties': {
          'hour': {'type': 'number', 'description': 'Hour of day, 0-23'},
          'minute': {'type': 'number', 'description': 'Minute of hour, 0-59'},
          'label': {'type': 'string', 'description': 'Optional alarm label'},
        },
        'required': ['hour', 'minute'],
      },
    ),
    const Tool(
      name: 'add_calendar_event',
      description:
          'Open the device calendar to create an event, prefilled with '
          'title and start time. Use when the user asks to add or schedule '
          'something in their calendar.',
      parameters: {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': 'Event title'},
          'in_minutes': {
            'type': 'number',
            'description':
                'Minutes from now when the event starts. Use 60 for one '
                'hour from now, 1440 for same time tomorrow.',
          },
          'duration_minutes': {
            'type': 'number',
            'description': 'Event length in minutes, default 60',
          },
        },
        'required': ['title', 'in_minutes'],
      },
    ),
    const Tool(
      name: 'search_contacts',
      description:
          'Search the device contacts by name and return matching names '
          'with phone numbers. Use when the user asks about a contact or '
          'someone\'s phone number.',
      parameters: {
        'type': 'object',
        'properties': {
          'query': {
            'type': 'string',
            'description': 'Name or partial name to search for',
          },
        },
        'required': ['query'],
      },
    ),
    const Tool(
      name: 'where_am_i',
      description:
          'Get the user\'s current location: GPS coordinates and the nearest '
          'place or address. Use when the user asks where they are.',
      parameters: {'type': 'object', 'properties': {}},
    ),
    const Tool(
      name: 'navigate_to',
      description:
          'Open turn-by-turn navigation to a destination in the device\'s '
          'maps app. Use "home" as the destination to navigate to the '
          'user\'s saved home address.',
      parameters: {
        'type': 'object',
        'properties': {
          'destination': {
            'type': 'string',
            'description': 'Address or place name, or "home"',
          },
        },
        'required': ['destination'],
      },
    ),
    const Tool(
      name: 'generate_image',
      description:
          'Create an image from a text description and show it to the user. '
          'Use when the user asks to draw, generate or create a picture or '
          'image. The first use downloads the image model, which can take '
          'several minutes.',
      parameters: {
        'type': 'object',
        'properties': {
          'prompt': {
            'type': 'string',
            'description':
                'Detailed description of the image to create, in English',
          },
        },
        'required': ['prompt'],
      },
    ),
    const Tool(
      name: 'remember',
      description:
          'Store a fact or preference about the user permanently, across '
          'conversations. Use when the user says "remember that...", shares '
          'a lasting preference, allergy, name, unit preference, or similar. '
          'Not for temporary things.',
      parameters: {
        'type': 'object',
        'properties': {
          'fact': {
            'type': 'string',
            'description': 'One short factual sentence, e.g. "The user prefers metric units"',
          },
        },
        'required': ['fact'],
      },
    ),
    const Tool(
      name: 'forget',
      description:
          'Delete stored memories matching a query. Use when the user asks '
          'to forget something.',
      parameters: {
        'type': 'object',
        'properties': {
          'query': {
            'type': 'string',
            'description': 'Text to match against stored memories',
          },
        },
        'required': ['query'],
      },
    ),
  ];

  /// Execute one tool call by name with decoded JSON arguments.
  static Future<Map<String, dynamic>> execute(
    String name,
    Map<String, dynamic> args,
  ) async {
    UsageStats.trackTool(name);
    switch (name) {
      case 'get_current_datetime':
        final now = DateTime.now();
        const weekdays = [
          'Monday',
          'Tuesday',
          'Wednesday',
          'Thursday',
          'Friday',
          'Saturday',
          'Sunday',
        ];
        return {
          'date': now.toIso8601String().split('T').first,
          'time':
              '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
          'weekday': weekdays[now.weekday - 1],
          'timezone': now.timeZoneName,
        };
      case 'calculate':
        final expr = (args['expression'] ?? '').toString();
        try {
          final value = _eval(expr);
          return {'expression': expr, 'result': value};
        } catch (e) {
          return {'error': 'invalid expression: $expr'};
        }
      case 'web_search':
        return _webSearch((args['query'] ?? '').toString());
      case 'read_webpage':
        return _readWebpage((args['url'] ?? '').toString());
      case 'create_reminder':
        final text = (args['text'] ?? '').toString().trim();
        final minutes = (args['in_minutes'] as num?)?.toDouble() ?? 0;
        if (text.isEmpty || minutes <= 0) {
          return {'error': 'need non-empty text and positive in_minutes'};
        }
        return ReminderService.instance.schedule(text, minutes);
      case 'schedule_message':
        final prompt = (args['prompt'] ?? '').toString().trim();
        final minutes = (args['in_minutes'] as num?)?.toDouble() ?? 0;
        if (prompt.isEmpty || minutes <= 0) {
          return {'error': 'need non-empty prompt and positive in_minutes'};
        }
        return RoutineService.instance.scheduleOnce(prompt, minutes);
      case 'create_routine':
        final prompt = (args['prompt'] ?? '').toString().trim();
        final hour = (args['hour'] as num?)?.toInt() ?? 8;
        final minute = (args['minute'] as num?)?.toInt() ?? 0;
        final days = (args['weekdays'] ?? '')
            .toString()
            .split(',')
            .map((e) => int.tryParse(e.trim()) ?? 0)
            .where((d) => d >= 1 && d <= 7)
            .toList();
        if (prompt.isEmpty || days.isEmpty) {
          return {'error': 'need prompt and valid weekdays'};
        }
        final routines = await RoutineService.all();
        routines.add(
          Routine(
            id: 'r${DateTime.now().millisecondsSinceEpoch}',
            prompt: prompt,
            hour: hour.clamp(0, 23),
            minute: minute.clamp(0, 59),
            weekdays: days,
          ),
        );
        await RoutineService.saveAll(routines);
        await RoutineService.instance.scheduleAll();
        return {
          'created': prompt,
          'at':
              '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
          'weekdays': days,
        };
      case 'list_routines':
        final routines = await RoutineService.all();
        return {
          'routines': routines
              .map(
                (r) => {
                  'id': r.id,
                  'prompt': r.prompt,
                  'hour': r.hour,
                  'minute': r.minute,
                  'weekdays': r.weekdays,
                },
              )
              .toList(),
        };
      case 'run_routine':
        final id = (args['id'] ?? '').toString().trim();
        final routines = await RoutineService.all();
        final match = routines.where((r) => r.id == id);
        if (match.isEmpty) return {'error': 'no routine with that id'};
        // Executed by the controller wiring: the prompt lands as the next
        // task in the conversation loop.
        return {
          'instruction':
              'Execute this saved automation task right now: ${match.first.prompt}',
        };
      case 'delete_routine':
        final needle = (args['prompt_contains'] ?? '').toString().toLowerCase();
        final routines = await RoutineService.all();
        final kept = routines
            .where((r) => !r.prompt.toLowerCase().contains(needle))
            .toList();
        if (kept.length == routines.length) {
          return {'error': 'no routine matches'};
        }
        await RoutineService.saveAll(kept);
        await RoutineService.instance.scheduleAll();
        return {'deleted': routines.length - kept.length};
      case 'where_am_i':
        return _whereAmI();
      case 'navigate_to':
        return _navigateTo((args['destination'] ?? '').toString());
      case 'draft_message':
        return _draftMessage(
          (args['contact'] ?? '').toString(),
          (args['message'] ?? '').toString(),
        );
      case 'call_contact':
        return _callContact((args['contact'] ?? '').toString());
      case 'log_mood':
        final mood = (args['mood'] as num?)?.toInt() ?? 0;
        if (mood < 1 || mood > 5) return {'error': 'mood must be 1-5'};
        await WellbeingService.logMood(
          mood,
          (args['note'] ?? '').toString(),
        );
        return {'logged': mood};
      case 'upcoming_birthdays':
        return _upcomingBirthdays();
      case 'get_battery_level':
        final battery = Battery();
        final level = await battery.batteryLevel;
        final state = await battery.batteryState;
        return {
          'battery_percent': level,
          'charging': state == BatteryState.charging,
        };
      case 'open_device_settings':
        final panel = (args['panel'] ?? 'settings').toString();
        try {
          await _settingsChannel.invokeMethod<void>(
            'openPanel',
            {'kind': panel},
          );
          return {'opened': panel};
        } catch (_) {
          return {'error': 'could not open panel'};
        }
      case 'set_volume':
        final percent = (args['percent'] as num?)?.toInt() ?? 50;
        try {
          final applied = await _settingsChannel.invokeMethod<int>(
            'setVolume',
            {'percent': percent},
          );
          return {'volume_percent': applied};
        } catch (_) {
          return {'error': 'could not set volume'};
        }
      case 'set_brightness':
        final percent = (args['percent'] as num?)?.toInt() ?? 50;
        try {
          final applied = await _settingsChannel.invokeMethod<int>(
            'setBrightness',
            {'percent': percent},
          );
          if (applied == -1) {
            return {
              'error': 'permission needed — a settings page opened; '
                  'allow Nova to modify system settings, then ask again',
            };
          }
          return {'brightness_percent': applied};
        } catch (_) {
          return {'error': 'could not set brightness'};
        }
      case 'toggle_flashlight':
        final on = args['on'] == true;
        try {
          if (on) {
            await TorchLight.enableTorch();
          } else {
            await TorchLight.disableTorch();
          }
          return {'flashlight': on ? 'on' : 'off'};
        } catch (e) {
          return {'error': 'flashlight unavailable on this device'};
        }
      case 'set_alarm':
        final hour = (args['hour'] as num?)?.toInt();
        final minute = (args['minute'] as num?)?.toInt();
        if (hour == null ||
            minute == null ||
            hour < 0 ||
            hour > 23 ||
            minute < 0 ||
            minute > 59) {
          return {'error': 'need valid hour (0-23) and minute (0-59)'};
        }
        if (!Platform.isAndroid) {
          return {'error': 'alarms are only supported on Android'};
        }
        try {
          final intent = AndroidIntent(
            action: 'android.intent.action.SET_ALARM',
            arguments: {
              'android.intent.extra.alarm.HOUR': hour,
              'android.intent.extra.alarm.MINUTES': minute,
              'android.intent.extra.alarm.MESSAGE': (args['label'] ?? '')
                  .toString(),
              'android.intent.extra.alarm.SKIP_UI': false,
            },
          );
          await intent.launch();
          return {
            'alarm_set':
                '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
          };
        } catch (e) {
          return {'error': 'could not open the clock app'};
        }
      case 'add_calendar_event':
        final title = (args['title'] ?? '').toString().trim();
        final minutes = (args['in_minutes'] as num?)?.toDouble();
        if (title.isEmpty || minutes == null || minutes < 0) {
          return {'error': 'need non-empty title and positive in_minutes'};
        }
        final start = DateTime.now().add(Duration(minutes: minutes.round()));
        final duration = (args['duration_minutes'] as num?)?.toInt() ?? 60;
        try {
          final event = Event(
            title: title,
            startDate: start,
            endDate: start.add(Duration(minutes: duration)),
          );
          final added = await Add2Calendar.addEvent2Cal(event);
          return {
            'calendar_opened': added,
            'title': title,
            'starts': start.toIso8601String(),
          };
        } catch (e) {
          return {'error': 'calendar unavailable on this device'};
        }
      case 'search_contacts':
        final query = (args['query'] ?? '').toString().trim().toLowerCase();
        if (query.isEmpty) return {'error': 'empty query'};
        try {
          final status = await contacts.FlutterContacts.permissions.request(
            contacts.PermissionType.read,
          );
          if (status != contacts.PermissionStatus.granted &&
              status != contacts.PermissionStatus.limited) {
            return {'error': 'contacts permission denied'};
          }
          final all = await contacts.FlutterContacts.getAll(
            properties: {contacts.ContactProperty.phone},
          );
          final matches = all
              .where((c) => (c.displayName ?? '').toLowerCase().contains(query))
              .take(5)
              .map(
                (c) => {
                  'name': c.displayName ?? '',
                  'phones': c.phones.map((p) => p.number).take(2).toList(),
                },
              )
              .toList();
          if (matches.isEmpty) return {'error': 'no contacts match "$query"'};
          return {'contacts': matches};
        } catch (e) {
          return {'error': 'contacts unavailable on this device'};
        }
      case 'generate_image':
        final prompt = (args['prompt'] ?? '').toString().trim();
        if (prompt.isEmpty) return {'error': 'empty prompt'};
        try {
          final path = await ImageGenService.generate(prompt);
          return {
            'status': 'image generated and shown to the user',
            'image_path': path,
          };
        } catch (e) {
          return {'error': 'image generation failed: $e'};
        }
      case 'remember':
        final fact = (args['fact'] ?? '').toString();
        return {'status': await MemoryService.remember(fact)};
      case 'forget':
        return {
          'status': await MemoryService.forget(
            (args['query'] ?? '').toString(),
          ),
        };
      default:
        return {'error': 'unknown tool: $name'};
    }
  }

  /// DuckDuckGo Lite endpoint — no API key, no account, free. Parsed with
  /// regex because the response is stable server-rendered HTML; a failure
  /// degrades to an error result rather than crashing the tool loop.
  static const homeAddressKey = 'nova_home_address';

  static Future<Map<String, dynamic>> _whereAmI() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return {'error': 'location permission not granted'};
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: Duration(seconds: 8),
        ),
      );
      final result = <String, dynamic>{
        'latitude': double.parse(pos.latitude.toStringAsFixed(4)),
        'longitude': double.parse(pos.longitude.toStringAsFixed(4)),
      };
      // Reverse geocode via OSM Nominatim — free, keyless. One best-effort
      // request; coordinates alone are already a valid answer offline-ish.
      try {
        final res = await http
            .get(
              Uri.parse(
                'https://nominatim.openstreetmap.org/reverse?format=jsonv2'
                '&lat=${pos.latitude}&lon=${pos.longitude}&zoom=16',
              ),
              headers: {'User-Agent': 'NovaAssistant/1.0'},
            )
            .timeout(const Duration(seconds: 6));
        if (res.statusCode == 200) {
          final label = RegExp(r'"display_name"\s*:\s*"((?:[^"\\]|\\.)*)"')
              .firstMatch(res.body)
              ?.group(1);
          if (label != null) result['place'] = label;
        }
      } catch (_) {}
      return result;
    } catch (e) {
      return {'error': 'location unavailable: $e'};
    }
  }

  static Future<Map<String, dynamic>> _navigateTo(String destination) async {
    if (!Platform.isAndroid) {
      return {'error': 'navigation is only supported on Android'};
    }
    var dest = destination.trim();
    if (dest.toLowerCase() == 'home') {
      final prefs = await SharedPreferences.getInstance();
      dest = prefs.getString(homeAddressKey) ?? '';
      if (dest.isEmpty) {
        return {
          'error': 'no home address saved — the user can set one in Settings',
        };
      }
    }
    if (dest.isEmpty) return {'error': 'empty destination'};
    try {
      final intent = AndroidIntent(
        action: 'android.intent.action.VIEW',
        data: 'google.navigation:q=${Uri.encodeComponent(dest)}',
      );
      await intent.launch();
      return {'status': 'navigation started', 'destination': dest};
    } catch (e) {
      return {'error': 'no maps app available'};
    }
  }

  static Future<contacts.Contact?> _findContact(String name) async {
    final status = await contacts.FlutterContacts.permissions.request(
      contacts.PermissionType.read,
    );
    if (status != contacts.PermissionStatus.granted) return null;
    final all = await contacts.FlutterContacts.getAll(
      properties: {
        contacts.ContactProperty.name,
        contacts.ContactProperty.phone,
      },
    );
    final needle = name.toLowerCase();
    for (final c in all) {
      final dn = (c.displayName ?? '').toLowerCase();
      if (dn.contains(needle) && c.phones.isNotEmpty) {
        return c;
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>> _draftMessage(
    String name,
    String message,
  ) async {
    if (name.trim().isEmpty || message.trim().isEmpty) {
      return {'error': 'need contact and message'};
    }
    final c = await _findContact(name);
    if (c == null) return {'error': 'contact not found or no permission'};
    final number = c.phones.first.number;
    try {
      await AndroidIntent(
        action: 'android.intent.action.SENDTO',
        data:
            'smsto:$number?body=${Uri.encodeComponent(message)}',
      ).launch();
      // The body must ride the SMS URI as a query on the data string;
      // android intent encoding differs per device — fallback below.
      return {'drafted': message, 'to': c.displayName};
    } catch (_) {}
    try {
      await AndroidIntent(
        action: 'android.intent.action.SENDTO',
        data: 'smsto:$number',
        arguments: {'sms_body': message},
      ).launch();
      return {'drafted': message, 'to': c.displayName};
    } catch (e) {
      return {'error': 'no SMS app available'};
    }
  }

  static Future<Map<String, dynamic>> _callContact(String name) async {
    if (name.trim().isEmpty) return {'error': 'need a contact name'};
    final c = await _findContact(name);
    if (c == null) return {'error': 'contact not found or no permission'};
    try {
      await AndroidIntent(
        action: 'android.intent.action.DIAL',
        data: 'tel:${c.phones.first.number}',
      ).launch();
      return {'dialing': c.displayName, 'number': c.phones.first.number};
    } catch (_) {
      return {'error': 'no dialer available'};
    }
  }

  static Future<Map<String, dynamic>> _upcomingBirthdays() async {
    final status = await contacts.FlutterContacts.permissions.request(
      contacts.PermissionType.read,
    );
    if (status != contacts.PermissionStatus.granted) {
      return {'error': 'contacts permission needed'};
    }
    final all = await contacts.FlutterContacts.getAll(
      properties: {
        contacts.ContactProperty.name,
        contacts.ContactProperty.event,
      },
    );
    final now = DateTime.now();
    final out = <Map<String, dynamic>>[];
    for (final c in all) {
      for (final ev in c.events) {
        if (ev.label.label != contacts.EventLabel.birthday) continue;
        var next = DateTime(now.year, ev.month, ev.day);
        if (next.isBefore(now)) {
          next = DateTime(now.year + 1, ev.month, ev.day);
        }
        final days = next.difference(now).inDays;
        if (days <= 30) {
          out.add({
            'name': c.displayName ?? 'Unknown',
            'birthday': '${ev.month}/${ev.day}',
            'in_days': days,
          });
        }
      }
    }
    out.sort((a, b) => (a['in_days'] as int).compareTo(b['in_days'] as int));
    if (out.isEmpty) return {'birthdays': 'none in the next 30 days'};
    return {'birthdays': out};
  }

  static Future<Map<String, dynamic>> _webSearch(String query) async {
    if (query.trim().isEmpty) return {'error': 'empty query'};
    try {
      final uri = Uri.https('lite.duckduckgo.com', '/lite/', {'q': query});
      final response = await http
          .get(uri, headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 14)'})
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        return {'error': 'search failed (HTTP ${response.statusCode})'};
      }
      return parseDuckDuckGoLite(response.body);
    } catch (e) {
      return {'error': 'search unavailable: $e'};
    }
  }

  /// Fetches a page and extracts readable text: scripts, styles and
  /// tags stripped, whitespace collapsed, capped so the small context
  /// window survives it. Not a real readability engine — good enough
  /// for articles, useless for JS-rendered apps.
  static Future<Map<String, dynamic>> _readWebpage(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty || !trimmed.startsWith('http')) {
      return {'error': 'need a full http(s) url'};
    }
    try {
      final response = await http
          .get(
            Uri.parse(trimmed),
            headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 14)'},
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        return {'error': 'fetch failed (HTTP ${response.statusCode})'};
      }
      var html = response.body;
      html = html.replaceAll(
        RegExp(r'<script[^>]*>.*?</script>', dotAll: true, caseSensitive: false),
        ' ',
      );
      html = html.replaceAll(
        RegExp(r'<style[^>]*>.*?</style>', dotAll: true, caseSensitive: false),
        ' ',
      );
      html = html.replaceAll(
        RegExp(r'<(nav|header|footer|aside)[^>]*>.*?</\1>', dotAll: true, caseSensitive: false),
        ' ',
      );
      final text = _stripHtml(html);
      if (text.length < 100) return {'error': 'page has no readable text'};
      const cap = 6000;
      return {
        'url': trimmed,
        'chars': text.length,
        'content': text.length > cap ? '${text.substring(0, cap)} […truncated]' : text,
      };
    } catch (e) {
      return {'error': 'fetch failed: $e'};
    }
  }

  /// Parser split out for unit testing against captured HTML.
  static Map<String, dynamic> parseDuckDuckGoLite(String body) {
    final links = RegExp(
      'href="([^"]*uddg=([^&"]+)[^"]*)"\\s+class=\'result-link\'>(.*?)</a>',
      dotAll: true,
    ).allMatches(body).toList();
    final snippets = RegExp(
      "class='result-snippet'>(.*?)</td>",
      dotAll: true,
    ).allMatches(body).toList();
    if (links.isEmpty) return {'error': 'no results found'};
    final results = <Map<String, String>>[];
    for (var i = 0; i < links.length && i < 4; i++) {
      results.add({
        'title': _stripHtml(links[i].group(3)!),
        'snippet': i < snippets.length ? _stripHtml(snippets[i].group(1)!) : '',
        'url': Uri.decodeFull(links[i].group(2)!),
      });
    }
    return {'results': results};
  }

  static String _stripHtml(String html) => html
      .replaceAll(RegExp('<[^>]+>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&#x27;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp('\\s+'), ' ')
      .trim();

  /// Recursive-descent evaluator for + - * / % ^ ( ) and numeric literals.
  static double _eval(String input) => _Parser(_tokenize(input)).parse();

  static double _pow(double base, double exp) => math.pow(base, exp).toDouble();

  static List<String> _tokenize(String input) {
    final tokens = <String>[];
    final buf = StringBuffer();
    void flush() {
      if (buf.isNotEmpty) {
        tokens.add(buf.toString());
        buf.clear();
      }
    }

    for (final ch in input.split('')) {
      if (ch.trim().isEmpty) {
        flush();
      } else if ('+-*/%^()'.contains(ch)) {
        flush();
        tokens.add(ch);
      } else {
        buf.write(ch);
      }
    }
    flush();
    return tokens;
  }
}

class _Parser {
  _Parser(this.tokens);

  final List<String> tokens;
  int pos = 0;

  double parse() {
    final result = _expr();
    if (pos != tokens.length) throw const FormatException('trailing input');
    return result;
  }

  double _expr() {
    var value = _term();
    while (pos < tokens.length && (tokens[pos] == '+' || tokens[pos] == '-')) {
      final op = tokens[pos++];
      final rhs = _term();
      value = op == '+' ? value + rhs : value - rhs;
    }
    return value;
  }

  double _term() {
    var value = _factor();
    while (pos < tokens.length &&
        (tokens[pos] == '*' || tokens[pos] == '/' || tokens[pos] == '%')) {
      final op = tokens[pos++];
      final rhs = _factor();
      value = op == '*'
          ? value * rhs
          : op == '/'
          ? value / rhs
          : value % rhs;
    }
    return value;
  }

  double _factor() {
    final base = _unary();
    if (pos < tokens.length && tokens[pos] == '^') {
      pos++;
      return NovaTools._pow(base, _factor());
    }
    return base;
  }

  double _unary() {
    if (pos < tokens.length && tokens[pos] == '-') {
      pos++;
      return -_unary();
    }
    if (pos < tokens.length && tokens[pos] == '+') {
      pos++;
      return _unary();
    }
    if (pos >= tokens.length) throw const FormatException('unexpected end');
    final t = tokens[pos++];
    if (t == '(') {
      final v = _expr();
      if (pos >= tokens.length || tokens[pos] != ')') {
        throw const FormatException('missing )');
      }
      pos++;
      return v;
    }
    final v = double.tryParse(t);
    if (v == null) throw FormatException('bad token: $t');
    return v;
  }
}
