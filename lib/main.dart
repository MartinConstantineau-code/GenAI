import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:flutter_edge_ai_llama/flutter_edge_ai_llama.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/backup/auto_backup_service.dart';
import 'core/backup/drive_backup_service.dart';
import 'core/security/security_service.dart';
import 'core/briefing/briefing_data.dart';
import 'core/notifications/notification_log.dart';
import 'core/notifications/reminder_service.dart';
import 'core/routines/routine_service.dart';
import 'core/contacts/contact_care_service.dart';
import 'core/wellbeing/wellbeing_service.dart';
import 'features/chat/chat_controller.dart';
import 'features/chat/chat_screen.dart';
import 'core/rag/rag_service.dart';
import 'core/tts/tts_service.dart';
import 'core/voice/background_wake.dart';
import 'features/lock/lock_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/quickreply/quick_reply_screen.dart';
import 'features/settings/settings_controller.dart';
import 'features/settings/settings_screen.dart';

/// The quick-reply surface as a standalone app — used both by the
/// quickreply initial route (widget reply bar) and tests.
Widget buildQuickReplyApp(SettingsController settings) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xFF00695C)),
    home: _QuickReplyGate(settings: settings),
  );
}

/// The quick-reply window must not bypass the app lock — when a PIN is
/// set it shows the same lock pad first, then the compact chat.
class _QuickReplyGate extends StatefulWidget {
  const _QuickReplyGate({required this.settings});

  final SettingsController settings;

  @override
  State<_QuickReplyGate> createState() => _QuickReplyGateState();
}

class _QuickReplyGateState extends State<_QuickReplyGate> {
  bool? _locked;

  @override
  void initState() {
    super.initState();
    SecurityService.isEnabled().then((enabled) {
      if (mounted) setState(() => _locked = enabled);
    });
  }

  @override
  Widget build(BuildContext context) {
    final locked = _locked;
    if (locked == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (locked) {
      return LockScreen(onUnlocked: () => setState(() => _locked = false));
    }
    return QuickReplyScreen(settings: widget.settings);
  }
}

Future<void> main() async {
  // Crash hardening: framework errors land in the log instead of the
  // red screen in release, and async escapes don't kill the process —
  // a personal assistant that disappears mid-conversation loses trust.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('nova-error: ' + details.exceptionAsString());
  };
  ErrorWidget.builder = (details) => Material(
    color: Colors.transparent,
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Text(
        'Something glitched here — the rest of Nova still works.',
        style: const TextStyle(fontSize: 12),
      ),
    ),
  );
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await SettingsController.load();
  await FlutterEdgeAi.initialize(
    inferenceEngines: const [LiteRtLmEngine(), LlamaEngineProvider()],
    embeddingBackends: const [LlamaEmbeddingBackend()],
    // ignore: experimental_member_use
    imageGenerators: const [LlamaImageGeneratorProvider()],
    huggingFaceToken: settings.huggingFaceToken.isEmpty
        ? null
        : settings.huggingFaceToken,
  );
  // The widget reply bar launches QuickReplyActivity with the
  // "quickreply" initial route — render the compact floating surface
  // instead of the full app.
  final route = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  if (route == 'quickreply') {
    runApp(buildQuickReplyApp(settings));
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  final onboardingDone = prefs.getBool(OnboardingScreen.prefKey) ?? false;
  runApp(GenAiApp(settings: settings, showOnboarding: !onboardingDone));
}

class GenAiApp extends StatefulWidget {
  const GenAiApp({
    super.key,
    required this.settings,
    this.showOnboarding = false,
  });

  final SettingsController settings;
  final bool showOnboarding;

  @override
  State<GenAiApp> createState() => _GenAiAppState();
}

class _GenAiAppState extends State<GenAiApp> with WidgetsBindingObserver {
  late ChatController _chat;
  late bool _showOnboarding = widget.showOnboarding;
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SecurityService.isEnabled().then((enabled) {
      if (enabled && mounted) setState(() => _locked = true);
    });
    // A backup older than a day means the app died before pausing once —
    // refresh it now; after that, going to background keeps it current.
    AutoBackupService.backupIfStale();
    _chat = _buildChat();
    _chat.loadHistory();
    _wireAskApi();
    // Warm up retrieval only when the user has indexed documents before —
    // the embedding model download is triggered by imports, never at startup.
    RagService.instance.initializeIfIndexed();
    widget.settings.addListener(_onSettingsChanged);
    _wireVoiceAutostart();
    _wireMorningBriefing();
  }

  /// External ask API: other apps fire ca.dutiva.genai_assistant.ASK
  /// with a prompt extra; we answer in a fresh conversation and the
  /// reply broadcasts back as ca.dutiva.genai_assistant.RESPONSE.
  static const _settingsChannel = MethodChannel('nova/settings');

  void _wireAskApi() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final prompt = await _settingsChannel.invokeMethod<String>(
          'consumeAsk',
        );
        if (prompt != null && prompt.isNotEmpty) {
          await _chat.newConversation();
          _chat.send(prompt);
        }
      } catch (_) {}
    });
  }

  /// Morning briefing: a tap on the daily notification — cold or warm —
  /// makes Nova generate a short spoken briefing as an assistant message
  /// (spoken automatically when speak-replies is on).
  late final Future<String> Function() _briefingPrompt = () async {
    final facts = await BriefingData.collect();
    final factsBlock = facts.isEmpty
        ? ''
        : '\n\nFacts for today:\n$facts\nUse them naturally — do not '
              'invent weather or events beyond these facts.';
    return 'It is morning. Give the user their morning briefing: '
        'greet them, say the date and day of the week, then cover each '
        'section that appears in the facts — weather, calendar events, '
        'pending reminders, headlines, markets — weaving in anything you '
        'remember about them, and close with one sentence of '
        'encouragement. Under 150 words, spoken style, no markdown.'
        '$factsBlock';
  };

  /// Contact-care payloads: "birthday:Name" and "reachout:Name" open a
  /// fresh chat that drafts the message — the draft_message/contact
  /// tools take it from there. Returns true when handled.
  Future<bool> _handleCarePayload(String payload) async {
    String? name;
    var kind = '';
    if (payload.startsWith('birthday:')) {
      kind = 'birthday';
      name = payload.substring('birthday:'.length);
    } else if (payload.startsWith('reachout:')) {
      kind = 'reachout';
      name = payload.substring('reachout:'.length);
    }
    if (name == null || name.isEmpty) return false;
    NotificationLog.add('care', kind + ': ' + name);
    await _chat.newConversation();
    if (kind == 'birthday') {
      _chat.send(
        'Today is ' +
            name +
            "'s birthday. Draft a warm, short birthday message I can "
                'send them, then use draft_message to open it in my SMS app.',
      );
    } else {
      _chat.send(
        "I want to reach out to " +
            name +
            " — we haven't talked in a while. Draft a friendly casual "
                'message, then use draft_message to open it in my SMS app.',
      );
    }
    return true;
  }

  Future<String> _weeklyWellbeingPrompt() async {
    final facts = await WellbeingService.weeklyFacts();
    return 'You are writing a short weekly wellbeing reflection for the user. '
        'Speak warmly, in second person, three to five sentences, plain text '
        '(no markdown — it may be read aloud). Look back at their week using '
        'these facts: ' +
        facts +
        ' Acknowledge the hard parts, celebrate the wins however small, and '
        'end with one gentle suggestion for the coming week.';
  }

  void _wireMorningBriefing() {
    Future<String> buildPrompt() => _briefingPrompt();

    ReminderService.instance.responses.listen((r) async {
      if (await _handleCarePayload(r.payload ?? '')) {
        return;
      } else if (r.payload == ReminderService.weeklyWellbeingPayload) {
        NotificationLog.add('wellbeing', 'Weekly reflection opened');
        await _chat.newConversation();
        _chat.generateSystem(await _weeklyWellbeingPrompt());
      } else if (r.payload == ReminderService.briefingPayload) {
        // A briefing in the middle of an unrelated chat inherits that
        // chat's topics through the context — start a clean one instead.
        NotificationLog.add('briefing', 'Morning briefing opened');
        await _chat.newConversation();
        _chat.generateSystem(await buildPrompt());
      } else if ((r.payload ?? '').startsWith(RoutineService.payloadPrefix)) {
        final prompt = r.payload!.substring(
          RoutineService.payloadPrefix.length,
        );
        NotificationLog.add('routine', prompt);
        await _chat.newConversation();
        _chat.send(prompt);
      } else if ((r.payload ?? '').startsWith(RoutineService.schedPrefix)) {
        final prompt = r.payload!.substring(RoutineService.schedPrefix.length);
        NotificationLog.add('routine', 'Scheduled: $prompt');
        await _chat.newConversation();
        _chat.send(prompt);
      }
    });
    // Re-arm the daily notification on every startup: force-stops and
    // crashes cancel the app's alarms, and the boot receiver alone
    // doesn't cover those. zonedSchedule with the same id is a replace,
    // so this is cheap and idempotent.
    SharedPreferences.getInstance().then((prefs) {
      if (prefs.getBool('nova_briefing_enabled') ?? false) {
        ReminderService.instance.scheduleBriefing(
          prefs.getInt('nova_briefing_hour') ?? 8,
          prefs.getInt('nova_briefing_minute') ?? 0,
        );
      }
      if (prefs.getBool('nova_event_alerts') ?? true) {
        ReminderService.instance.scheduleEventAlerts();
      }
      if (prefs.getBool('nova_weekly_wellbeing') ?? false) {
        ReminderService.instance.scheduleWeeklyWellbeing();
      }
      RoutineService.instance.scheduleAll();
    });
    ContactCareService.dailyCheck();
    BackgroundWakeListener.instance.init();
    // Multi-device sync: merge the cloud copy into local history when
    // the user enabled it — union semantics, never destructive.
    SharedPreferences.getInstance().then((prefs) {
      if (prefs.getBool(DriveBackupService.syncEnabledKey) ?? false) {
        DriveBackupService.instance.syncNow().then((result) {
          if (result != null) _chat.loadHistory();
        });
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final payload = await ReminderService.instance.launchPayload();
      if (await _handleCarePayload(payload ?? '')) {
        // handled
      } else if (payload == ReminderService.weeklyWellbeingPayload) {
        NotificationLog.add('wellbeing', 'Weekly reflection opened');
        await _chat.newConversation();
        _chat.generateSystem(await _weeklyWellbeingPrompt());
      } else if (payload == ReminderService.briefingPayload) {
        NotificationLog.add('briefing', 'Morning briefing opened');
        await _chat.newConversation();
        _chat.generateSystem(await buildPrompt());
      } else if ((payload ?? '').startsWith(RoutineService.payloadPrefix)) {
        final prompt = payload!.substring(RoutineService.payloadPrefix.length);
        NotificationLog.add('routine', prompt);
        await _chat.newConversation();
        _chat.send(prompt);
      } else if ((payload ?? '').startsWith(RoutineService.schedPrefix)) {
        final prompt = payload!.substring(RoutineService.schedPrefix.length);
        NotificationLog.add('routine', 'Scheduled: $prompt');
        await _chat.newConversation();
        _chat.send(prompt);
      }
    });
  }

  /// Voice-first entry from the home widget: cold starts are consumed once
  /// the engine is up; warm taps arrive as channel calls while running.
  static const _widgetChannel = MethodChannel('nova/widget');

  void _wireVoiceAutostart() {
    Future<void> runBriefing() async {
      NotificationLog.add('briefing', 'Briefing from widget');
      await _chat.newConversation();
      _chat.generateSystem(await _briefingPrompt());
    }

    _widgetChannel.setMethodCallHandler((call) async {
      if (call.method == 'voiceStart') _chat.triggerVoiceAutostart();
      if (call.method == 'voiceNoteStart') _chat.triggerVoiceNote();
      if (call.method == 'newChatStart') _chat.newConversation();
      if (call.method == 'askStart') {
        final prompt = (call.arguments ?? '').toString();
        if (prompt.isNotEmpty) {
          await _chat.newConversation();
          _chat.send(prompt);
        }
      }
      if (call.method == 'briefingStart') runBriefing();
      if (call.method == 'sharedContent' && call.arguments is Map) {
        _handleShare(call.arguments as Map<dynamic, dynamic>);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final voice = await _widgetChannel.invokeMethod<bool>(
          'consumeVoiceAutostart',
        );
        if (voice ?? false) _chat.triggerVoiceAutostart();
        final briefing = await _widgetChannel.invokeMethod<bool>(
          'consumeBriefing',
        );
        if (briefing ?? false) runBriefing();
        final note = await _widgetChannel.invokeMethod<bool>(
          'consumeVoiceNote',
        );
        if (note ?? false) _chat.triggerVoiceNote();
        final nc = await _widgetChannel.invokeMethod<bool>('consumeNewChat');
        if (nc ?? false) _chat.newConversation();
        final share = await _widgetChannel
            .invokeMethod<Map<dynamic, dynamic>>('consumeShare');
        if (share != null) _handleShare(share);
      } catch (_) {} // no channel off-Android
    });
  }

  void _handleShare(Map<dynamic, dynamic> share) {
    final text = share['text'] as String?;
    final files = ((share['files'] as List?) ?? const [])
        .map((e) => e.toString())
        .toList();
    _chat.sendShared(text, files);
  }

  ChatController _buildChat() {
    final c = ChatController(widget.settings.buildService());
    c.onReplyComplete = (text) {
      if (widget.settings.speakReplies) TtsService.instance.speak(text);
      // External API: every completed reply also broadcasts back so
      // apps that fired an ASK intent can listen for the answer.
      const MethodChannel('nova/broadcast')
          .invokeMethod<void>('reply', {'text': text})
          .catchError((_) {});
    };
    return c;
  }

  void _onSettingsChanged() {
    _chat.disposeService();
    if (!widget.settings.speakReplies) TtsService.instance.stop();
    setState(() {
      _chat = _buildChat()..loadHistory();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      AutoBackupService.backupNow();
      // App-lock re-engages whenever Nova leaves the foreground.
      SecurityService.isEnabled().then((enabled) {
        if (enabled && mounted && !_locked) {
          setState(() => _locked = true);
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.settings.removeListener(_onSettingsChanged);
    _chat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nova',
      theme: widget.settings.highContrast
          ? ThemeData(
              colorScheme: const ColorScheme.highContrastLight(),
            )
          : ThemeData(
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
            ),
      darkTheme: widget.settings.highContrast
          ? ThemeData(
              colorScheme: const ColorScheme.highContrastDark(),
            )
          : ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: Colors.teal,
                brightness: Brightness.dark,
              ),
            ),
      // Accessibility text scaling: multiplies the system scale — the
      // user controls it in Settings without touching the OS setting.
      builder: (context, child) {
        final scale = widget.settings.textScale;
        if (scale == 1.0) return child ?? const SizedBox.shrink();
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(
              MediaQuery.of(context).textScaler.scale(1.0) * scale,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      localizationsDelegates: const [
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      home: _locked
          ? LockScreen(onUnlocked: () => setState(() => _locked = false))
          : _showOnboarding
          ? OnboardingScreen(
              settings: widget.settings,
              onDone: () {
                setState(() => _showOnboarding = false);
                // Onboarding offered a head start: begin the model
                // download now so first-use wait is short or zero.
                _chat.warmUp();
              },
            )
          : ChatScreen(
              controller: _chat,
              speakReplies: widget.settings.speakReplies,
              onToggleSpeak: (v) => widget.settings.update(speakReplies: v),
              onOpenSettings: (context) {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsScreen(settings: widget.settings),
                  ),
                );
              },
            ),
    );
  }
}
