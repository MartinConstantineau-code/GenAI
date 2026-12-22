import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/voice/wake_word_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/security/security_service.dart';
import '../../core/models/model_upgrade_service.dart';
import '../../core/focus/focus_mode.dart';
import '../../core/notifications/quiet_hours.dart';

import '../../core/backup/auto_backup_service.dart';
import '../../core/backup/drive_backup_service.dart';

import 'package:geolocator/geolocator.dart';

import '../../core/briefing/briefing_data.dart';
import '../../core/contacts/contact_care_service.dart';
import '../../core/tts/tts_service.dart';
import '../../core/inference/nova_tools.dart';
import '../../core/quickreplies/quick_replies.dart';
import '../../core/routines/routine_service.dart';
import '../usage/usage_screen.dart';
import '../../core/notifications/reminder_service.dart';
import '../../core/imagegen/image_gen_service.dart';
import '../../core/memory/memory_service.dart';
import '../chat/history_store.dart';
import '../memory/memories_screen.dart';

import '../models/model_manager_screen.dart';

import 'settings_controller.dart';

const _modelPresets = <(String, String)>[
  (
    'Qwen2-VL 2B — vision (default)',
    'https://huggingface.co/litert-community/Qwen2-VL-2B/resolve/main/Qwen2-VL-2B.litertlm',
  ),
  (
    'Qwen2.5 3B — smarter',
    'https://huggingface.co/bartowski/Qwen2.5-3B-Instruct-GGUF/resolve/main/Qwen2.5-3B-Instruct-Q4_K_M.gguf',
  ),
  (
    'Qwen2.5 1.5B — faster',
    'https://huggingface.co/bartowski/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/Qwen2.5-1.5B-Instruct-Q4_K_M.gguf',
  ),
  (
    'SmolLM2 135M — tiny (test)',
    'https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF/resolve/main/SmolLM2-135M-Instruct-Q8_0.gguf',
  ),
];

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.settings});

  final SettingsController settings;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _geminiKey;
  late final TextEditingController _hfToken;
  late final TextEditingController _modelUrl;
  bool _customModel = false;

  static String _presetFor(String url) {
    for (final p in _modelPresets) {
      if (p.$2 == url) return url;
    }
    return 'custom';
  }

  @override
  void initState() {
    super.initState();
    _geminiKey = TextEditingController(text: widget.settings.geminiApiKey);
    _hfToken = TextEditingController(text: widget.settings.huggingFaceToken);
    _modelUrl = TextEditingController(text: widget.settings.modelUrl);
  }

  @override
  void dispose() {
    _geminiKey.dispose();
    _hfToken.dispose();
    _modelUrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await widget.settings.update(
      geminiApiKey: _geminiKey.text.trim(),
      huggingFaceToken: _hfToken.text.trim(),
      modelUrl: _modelUrl.text.trim(),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Inference backend',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          RadioGroup<BackendKind>(
            groupValue: settings.backend,
            onChanged: (v) => setState(() => settings.backend = v!),
            child: const Column(
              children: [
                RadioListTile<BackendKind>(
                  title: Text('On-device'),
                  subtitle: Text(
                    'Free, private, offline. Downloads a model once.',
                  ),
                  value: BackendKind.onDevice,
                ),
                RadioListTile<BackendKind>(
                  title: Text('Cloud (Gemini API)'),
                  subtitle: Text(
                    'Uses your own API key. Data leaves the device.',
                  ),
                  value: BackendKind.cloud,
                ),
              ],
            ),
          ),
          const Divider(),
          TextField(
            controller: _hfToken,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'HuggingFace token',
              helperText: 'Only needed for license-gated models (e.g. Gemma); the defaults download anonymously',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _presetFor(_modelUrl.text),
            decoration: const InputDecoration(
              labelText: 'On-device model',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final (label, url) in _modelPresets)
                DropdownMenuItem(
                  value: url,
                  child: Text(label, overflow: TextOverflow.ellipsis),
                ),
              const DropdownMenuItem(
                value: 'custom',
                child: Text('Custom URL…'),
              ),
            ],
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                _customModel = v == 'custom';
                if (!_customModel) _modelUrl.text = v;
              });
            },
          ),
          if (_customModel ||
              !_modelPresets.any((p) => p.$2 == _modelUrl.text)) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _modelUrl,
              decoration: const InputDecoration(
                labelText: 'Custom model URL (.litertlm / .gguf / .task)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _geminiKey,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Gemini API key (cloud fallback)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: const Text('Save')),
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 16),
          Text(
            'Nova personality',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const _PersonalityEditor(),
          const SizedBox(height: 8),
          const _FocusModePicker(),
          const SizedBox(height: 8),
          Text('Voice', style: Theme.of(context).textTheme.titleSmall),
          _WakeWordSwitch(),
          const _AlwaysOnWakeWordTile(),
          const _VoicePicker(),
          const SizedBox(height: 8),
          Text(
            'Accessibility',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          _AccessibilitySection(settings: widget.settings),
          const SizedBox(height: 8),
          Text('Quick replies', style: Theme.of(context).textTheme.titleSmall),
          const _QuickRepliesEditor(),
          const SizedBox(height: 8),
          Text('Routines', style: Theme.of(context).textTheme.titleSmall),
          const _RoutinesEditor(),
          const SizedBox(height: 8),
          const _HomeAddressTile(),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.psychology_outlined),
            title: const Text('Nova\'s memory'),
            subtitle: const Text('Facts Nova remembers across chats'),
            trailing: const Icon(Icons.chevron_right),
            contentPadding: EdgeInsets.zero,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const MemoriesScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.insights_outlined),
            title: const Text('Usage insights'),
            subtitle: const Text('Messages, tokens, tools — all on-device'),
            trailing: const Icon(Icons.chevron_right),
            contentPadding: EdgeInsets.zero,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const UsageScreen()),
              );
            },
          ),
          const SizedBox(height: 16),
          Text(
            'Image generation',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          _ImageGenSettings(),
          const SizedBox(height: 16),
          ListTile(
            leading: const Icon(Icons.storage),
            title: const Text('Manage downloaded models'),
            subtitle: const Text('See sizes, free up storage'),
            trailing: const Icon(Icons.chevron_right),
            contentPadding: EdgeInsets.zero,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ModelManagerScreen(),
                ),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.system_update_alt),
            title: const Text('Check for model upgrades'),
            subtitle: const Text('New on-device models as they release'),
            trailing: const Icon(Icons.chevron_right),
            contentPadding: EdgeInsets.zero,
            onTap: () => _checkModelUpgrades(context),
          ),
          const SizedBox(height: 16),
          Text(
            'Morning briefing',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const _BriefingSettings(),
          const _QuietHoursTile(),
          const _KeepInTouchTile(),
          ListTile(
            leading: const Icon(Icons.notifications_none),
            title: const Text('Notification digest access'),
            subtitle: const Text(
              'Let Nova read other apps\' notifications for the digest',
            ),
            contentPadding: EdgeInsets.zero,
            onTap: () {
              const channel = MethodChannel('nova/settings');
              channel.invokeMethod<void>('openNotificationAccess');
            },
          ),
          const SizedBox(height: 16),
          Text('Data', style: Theme.of(context).textTheme.titleSmall),
          ListTile(
            leading: const Icon(Icons.file_upload_outlined),
            title: const Text('Export all data'),
            subtitle: const Text(
              'Every conversation + Nova\'s memories as JSON',
            ),
            contentPadding: EdgeInsets.zero,
            onTap: () => _exportAll(context),
          ),
          ListTile(
            leading: const Icon(Icons.file_download_outlined),
            title: const Text('Import backup'),
            subtitle: const Text(
              'Restore conversations + memories from a Nova export',
            ),
            contentPadding: EdgeInsets.zero,
            onTap: () => _importAll(context),
          ),
          const _AutoBackupTile(),
          const _DriveBackupTile(),
          const SizedBox(height: 16),
          Text('Security', style: Theme.of(context).textTheme.titleSmall),
          const _AppLockTile(),
          const _PanicWipeTile(),
        ],
      ),
    );
  }

  /// Small passphrase prompt shared by export encryption and import
  /// decryption. Returns null when cancelled, possibly-empty string otherwise.
  static Future<String?> _askPassphrase(
    BuildContext context, {
    required String title,
    required String hint,
  }) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    // Deliberately not disposed: the dialog route is still animating out
    // when this returns, and disposing early crashes the framework
    // (_dependents.isEmpty assertion). The controller is short-lived.
    return ok == true ? ctrl.text : null;
  }

  /// Shared restore logic for both file import and Drive restore.
  static Future<String> importPayload(Map payload) async {
    final convos = await HistoryStore.instance.importAll(
      payload['conversations'] as List,
    );
    final memories = payload['memories'] is List
        ? await MemoryService.mergeAll(payload['memories'] as List)
        : 0;
    return 'Imported $convos conversation${convos == 1 ? '' : 's'}'
        '${memories > 0 ? ' and $memories memor${memories == 1 ? 'y' : 'ies'}' : ''}';
  }

  /// Full-fidelity JSON export: every conversation with all messages
  /// plus Nova's remembered facts. Shared through the system sheet so
  /// the user picks where it goes (Drive, email, files…).
  Future<void> _exportAll(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final conversations = await HistoryStore.instance.exportAll();
      final memories = await MemoryService.all();
      final payload = {
        'app': 'Nova',
        'exported_at': DateTime.now().toIso8601String(),
        'memories': memories,
        'conversations': conversations,
      };
      var json = const JsonEncoder.withIndent('  ').convert(payload);
      var filename = 'nova_export.json';
      // Optional encryption: a passphrase turns the export into an
      // AES-encrypted envelope that import can detect and unwrap.
      if (context.mounted) {
        final passphrase = await _askPassphrase(
          context,
          title: 'Encrypt export?',
          hint: 'Passphrase (empty = no encryption)',
        );
        if (passphrase != null && passphrase.isNotEmpty) {
          json = SecurityService.encryptExport(json, passphrase);
          filename = 'nova_export_encrypted.json';
        }
      }
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$filename');
      await file.writeAsString(json);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], subject: 'Nova data export'),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  /// Online check against the model catalog manifest — new models
  /// appear here without an app update. Adopting one just switches
  /// the URL; the download happens on next use with progress shown.
  Future<void> _checkModelUpgrades(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Checking for model upgrades…')),
    );
    final upgrades = await ModelUpgradeService.upgradesFor(
      widget.settings.modelUrl,
    );
    messenger.hideCurrentSnackBar();
    if (!context.mounted) return;
    if (upgrades == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not check — you are offline')),
      );
      return;
    }
    if (upgrades.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('You already have the newest model')),
      );
      return;
    }
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                'Available models — tap to switch',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            for (final m in upgrades)
              ListTile(
                leading: Icon(
                  m['vision'] == true ? Icons.visibility : Icons.text_fields,
                ),
                title: Text((m['label'] ?? 'Model').toString()),
                subtitle: Text((m['detail'] ?? '').toString()),
                trailing: m['recommended'] == true
                    ? const Chip(label: Text('new'))
                    : null,
                onTap: () => Navigator.pop(ctx, m),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    final url = (picked['url'] ?? '').toString();
    if (url.isEmpty) return;
    await widget.settings.update(modelUrl: url);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Switched to ${picked['label']} — downloads on next use',
        ),
      ),
    );
  }

  /// Restore a Nova export picked as a JSON file. Idempotent — already
  /// known conversation ids and duplicate memories are skipped, so the
  /// same file can be imported twice safely.
  Future<void> _importAll(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      final path = picked?.files.single.path;
      if (path == null) return; // cancelled
      var content = await File(path).readAsString();
      if (SecurityService.isEncryptedExport(content)) {
        // Auto-backups are encrypted with the internal device key — try
        // it transparently before bothering the user for a passphrase.
        try {
          content = SecurityService.decryptExport(
            content,
            await SecurityService.backupKey(),
          );
        } catch (_) {
          content = await File(path).readAsString();
        }
      }
      if (SecurityService.isEncryptedExport(content)) {
        if (!context.mounted) return;
        final passphrase = await _askPassphrase(
          context,
          title: 'Encrypted backup',
          hint: 'Passphrase',
        );
        if (passphrase == null || passphrase.isEmpty) return;
        try {
          content = SecurityService.decryptExport(content, passphrase);
        } catch (_) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Wrong passphrase or corrupt file')),
          );
          return;
        }
      }
      final payload = jsonDecode(content);
      if (payload is! Map || payload['conversations'] is! List) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Not a Nova export file')),
        );
        return;
      }
      final convos = await HistoryStore.instance.importAll(
        payload['conversations'] as List,
      );
      final memories = payload['memories'] is List
          ? await MemoryService.mergeAll(payload['memories'] as List)
          : 0;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Imported $convos conversation${convos == 1 ? '' : 's'}'
            '${memories > 0 ? ' and $memories memor${memories == 1 ? 'y' : 'ies'}' : ''}',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Import failed: $e')));
    }
  }
}

/// Size/quality pickers for on-device image generation. SD-Turbo is
/// distilled for 1-step generation; more steps cost linear time for
/// marginal refinement, and larger sizes cost quadratic memory/time.
class _ImageGenSettings extends StatefulWidget {
  @override
  State<_ImageGenSettings> createState() => _ImageGenSettingsState();
}

class _ImageGenSettingsState extends State<_ImageGenSettings> {
  int _size = 512;
  int _steps = 1;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    ImageGenService.settings().then((v) {
      if (!mounted) return;
      setState(() {
        _size = v.$1;
        _steps = v.$2;
        _loaded = true;
      });
    });
  }

  void _save() => ImageGenService.saveSettings(_size, _steps);

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    return Column(
      children: [
        DropdownButtonFormField<int>(
          initialValue: _size,
          decoration: const InputDecoration(
            labelText: 'Image size',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 256, child: Text('256 px — fastest')),
            DropdownMenuItem(value: 512, child: Text('512 px — balanced')),
            DropdownMenuItem(
              value: 768,
              child: Text('768 px — slow, detailed'),
            ),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() => _size = v);
            _save();
          },
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          initialValue: _steps,
          decoration: const InputDecoration(
            labelText: 'Sampling steps',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 1, child: Text('1 — turbo (recommended)')),
            DropdownMenuItem(value: 2, child: Text('2 — slightly refined')),
            DropdownMenuItem(value: 4, child: Text('4 — slow, marginal gain')),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() => _steps = v);
            _save();
          },
        ),
      ],
    );
  }
}

/// Whether continuous voice mode only reacts to utterances starting with
/// "Nova". Off = every utterance is sent as a message.
class _WakeWordSwitch extends StatefulWidget {
  @override
  State<_WakeWordSwitch> createState() => _WakeWordSwitchState();
}

class _WakeWordSwitchState extends State<_WakeWordSwitch> {
  bool _enabled = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _enabled = prefs.getBool('voice_wake_word') ?? false;
        _loaded = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Require "Nova" wake word'),
      subtitle: const Text(
        'In voice mode, only speak after saying Nova — anything else is ignored',
      ),
      value: _enabled,
      onChanged: (v) async {
        setState(() => _enabled = v);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('voice_wake_word', v);
      },
    );
  }
}

/// Always-on wake word: the on-device sherpa keyword spotter listens
/// for "hey nova" while the chat screen is open and starts voice mode
/// when it hears it. Downloads a ~17MB archive once (extracts ~5MB of
/// int8 models). Experimental — foreground only; a true background
/// listener would need a persistent foreground service.
class _AlwaysOnWakeWordTile extends StatefulWidget {
  const _AlwaysOnWakeWordTile();

  @override
  State<_AlwaysOnWakeWordTile> createState() => _AlwaysOnWakeWordTileState();
}

class _AlwaysOnWakeWordTileState extends State<_AlwaysOnWakeWordTile> {
  bool _enabled = false;
  bool _loaded = false;
  bool _downloading = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) async {
      if (!mounted) return;
      final ready = await WakeWordService.instance.modelReady();
      setState(() {
        _enabled = prefs.getBool(WakeWordService.enabledKey) ?? false;
        _status = ready ? '' : 'one-time model download required (~17MB)';
        _loaded = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Always-on wake word (experimental)'),
      subtitle: Text(
        _downloading
            ? 'Downloading wake-word model…'
            : _status.isNotEmpty
                ? _status
                : 'Say "hey Nova" any time the chat screen is open — voice mode starts hands-free',
      ),
      value: _enabled,
      onChanged: (v) async {
        if (v && !await WakeWordService.instance.modelReady()) {
          setState(() => _downloading = true);
          final err = await WakeWordService.instance.ensureModel();
          if (!mounted) return;
          setState(() => _downloading = false);
          if (err != null) {
            setState(() => _status = err);
            return;
          }
          setState(() => _status = '');
        }
        setState(() => _enabled = v);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(WakeWordService.enabledKey, v);
      },
    );
  }
}

/// Automatic-backup switch with live status: when the last backup ran
/// and where the file lives (Android/data/…/files/backups, visible in
/// the Files app). Backups fire on every trip to background.
class _AutoBackupTile extends StatefulWidget {
  const _AutoBackupTile();

  @override
  State<_AutoBackupTile> createState() => _AutoBackupTileState();
}

class _AutoBackupTileState extends State<_AutoBackupTile> {
  bool _enabled = true;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(AutoBackupService.enabledKey) ?? true;
    final last = prefs.getInt(AutoBackupService.lastRunKey) ?? 0;
    final dir = await AutoBackupService.backupDir();
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      final when = last == 0
          ? 'not run yet'
          : 'last backup ${DateTime.fromMillisecondsSinceEpoch(last)}'
                .replaceAll(RegExp(r'\.\d{6}.*\$'), '');
      _status = '$when — ${dir?.path ?? 'unavailable'}';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.backup_outlined),
          title: const Text('Automatic backup'),
          subtitle: const Text('Refreshes every time Nova goes to background'),
          contentPadding: EdgeInsets.zero,
          value: _enabled,
          onChanged: (v) async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setBool(AutoBackupService.enabledKey, v);
            if (v) await AutoBackupService.backupNow();
            await _load();
          },
        ),
        if (_enabled && _status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 16, bottom: 8),
            child: Text(_status, style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }
}

/// Google Drive cloud backup: sign in, back up now, restore. Hidden
/// appDataFolder storage — doesn't clutter the user's Drive.
class _DriveBackupTile extends StatefulWidget {
  const _DriveBackupTile();

  @override
  State<_DriveBackupTile> createState() => _DriveBackupTileState();
}

class _DriveBackupTileState extends State<_DriveBackupTile> {
  bool _signedIn = false;
  bool _busy = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    DriveBackupService.instance.isSignedIn.then((v) {
      if (mounted) setState(() => _signedIn = v);
    });
    SharedPreferences.getInstance().then((prefs) {
      final last = prefs.getInt(DriveBackupService.lastSyncKey) ?? 0;
      if (mounted && last > 0) {
        setState(
          () =>
              _status = 'last sync ${DateTime.fromMillisecondsSinceEpoch(last)}'
                  .replaceAll(RegExp(r'\.\d{6}.*$'), ''),
        );
      }
    });
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  bool _syncOn = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(
          () => _syncOn =
              prefs.getBool(DriveBackupService.syncEnabledKey) ?? false,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.cloud_outlined),
          title: const Text('Google Drive backup'),
          subtitle: Text(
            _signedIn
                ? 'Signed in — backup to your Drive'
                : 'Sign in to sync backups to your Drive',
          ),
          contentPadding: EdgeInsets.zero,
          trailing: _busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          onTap: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  if (_signedIn) {
                    await DriveBackupService.instance.signOut();
                    if (mounted) setState(() => _signedIn = false);
                    _snack('Signed out of Google Drive');
                  } else {
                    final err = await DriveBackupService.instance.signIn();
                    if (err == null) {
                      if (mounted) setState(() => _signedIn = true);
                      _snack('Signed in — backing up now');
                      final backupErr = await DriveBackupService.instance
                          .backupNow();
                      _snack(backupErr ?? 'Backup uploaded to Drive');
                    } else {
                      _snack(err);
                    }
                  }
                  if (mounted) setState(() => _busy = false);
                },
        ),
        if (_signedIn)
          Row(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: const Text('Back up now'),
                onPressed: () async {
                  setState(() => _busy = true);
                  final err = await DriveBackupService.instance.backupNow();
                  _snack(err ?? 'Backup uploaded to Drive');
                  if (mounted) setState(() => _busy = false);
                },
              ),
              TextButton.icon(
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: const Text('Restore'),
                onPressed: () async {
                  setState(() => _busy = true);
                  final payload = await DriveBackupService.instance.download();
                  if (payload == null) {
                    _snack('No backup found in Drive');
                  } else {
                    _snack(await _SettingsScreenState.importPayload(payload));
                  }
                  if (mounted) setState(() => _busy = false);
                },
              ),
            ],
          ),
        if (_status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 16, bottom: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _status,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        if (_signedIn)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Multi-device sync'),
            subtitle: const Text(
              'Merge conversations across your devices at startup',
              style: TextStyle(fontSize: 12),
            ),
            value: _syncOn,
            onChanged: (v) async {
              setState(() => _syncOn = v);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool(DriveBackupService.syncEnabledKey, v);
              if (v) {
                _snack('Syncing…');
                final result = await DriveBackupService.instance.syncNow();
                _snack(result != null ? 'Sync: ' + result : 'Sync failed');
              }
            },
          ),
      ],
    );
  }
}

/// Daily briefing controls: enable/disable plus the wake-up time. The
/// repeating notification is rescheduled on every change.
class _BriefingSettings extends StatefulWidget {
  const _BriefingSettings();

  @override
  State<_BriefingSettings> createState() => _BriefingSettingsState();
}

class _BriefingSettingsState extends State<_BriefingSettings> {
  static const _enabledKey = 'nova_briefing_enabled';
  static const _hourKey = 'nova_briefing_hour';
  static const _minuteKey = 'nova_briefing_minute';

  bool _enabled = false;
  int _hour = 8;
  int _minute = 0;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _enabled = prefs.getBool(_enabledKey) ?? false;
        _hour = prefs.getInt(_hourKey) ?? 8;
        _minute = prefs.getInt(_minuteKey) ?? 0;
      });
    });
  }

  Future<void> _apply() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, _enabled);
    await prefs.setInt(_hourKey, _hour);
    await prefs.setInt(_minuteKey, _minute);
    if (_enabled) {
      await ReminderService.instance.scheduleBriefing(_hour, _minute);
    } else {
      await ReminderService.instance.cancelBriefing();
    }
  }

  @override
  Widget build(BuildContext context) {
    final timeLabel =
        '${_hour.toString().padLeft(2, '0')}:${_minute.toString().padLeft(2, '0')}';
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.wb_sunny_outlined),
          title: const Text('Morning briefing'),
          subtitle: Text(
            _enabled
                ? 'Daily at $timeLabel — tap the notification, Nova speaks'
                : 'Off',
          ),
          contentPadding: EdgeInsets.zero,
          value: _enabled,
          onChanged: (v) {
            setState(() => _enabled = v);
            _apply();
          },
        ),
        if (_enabled) const _BriefingCityField(),
        if (_enabled)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.my_location),
              label: const Text('Use GPS for weather'),
              onPressed: () async {
                try {
                  var perm = await Geolocator.checkPermission();
                  if (perm == LocationPermission.denied) {
                    perm = await Geolocator.requestPermission();
                  }
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        perm == LocationPermission.whileInUse ||
                                perm == LocationPermission.always
                            ? 'GPS enabled — weather follows your location'
                            : 'Location permission not granted — using typed city',
                      ),
                    ),
                  );
                } catch (_) {}
              },
            ),
          ),
        if (_enabled) const _BriefingSections(),
        if (_enabled) const _EventAlertsTile(),
        if (_enabled)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.schedule),
              label: Text('Change time ($timeLabel)'),
              onPressed: () async {
                final picked = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay(hour: _hour, minute: _minute),
                );
                if (picked != null) {
                  setState(() {
                    _hour = picked.hour;
                    _minute = picked.minute;
                  });
                  await _apply();
                }
              },
            ),
          ),
      ],
    );
  }
}

/// Editor for the one-tap quick-reply templates above the composer.
class _QuickRepliesEditor extends StatefulWidget {
  const _QuickRepliesEditor();

  @override
  State<_QuickRepliesEditor> createState() => _QuickRepliesEditorState();
}

class _QuickRepliesEditorState extends State<_QuickRepliesEditor> {
  List<String> _items = [];
  final _addController = TextEditingController();

  @override
  void initState() {
    super.initState();
    QuickReplies.all().then((items) {
      if (mounted) setState(() => _items = items);
    });
  }

  @override
  void dispose() {
    _addController.dispose();
    super.dispose();
  }

  Future<void> _persist() => QuickReplies.save(_items);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < _items.length; i++)
          Row(
            children: [
              Expanded(
                child: Text(
                  _items[i],
                  style: const TextStyle(fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () {
                  setState(() => _items.removeAt(i));
                  _persist();
                },
              ),
            ],
          ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _addController,
                decoration: const InputDecoration(
                  hintText: 'Add a one-tap prompt…',
                  isDense: true,
                ),
                onSubmitted: (_) => _add(),
              ),
            ),
            IconButton(icon: const Icon(Icons.add), onPressed: _add),
          ],
        ),
      ],
    );
  }

  void _add() {
    final text = _addController.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _items.add(text);
      _addController.clear();
    });
    _persist();
  }
}

/// Compose-your-briefing checkboxes — which fact sections get gathered.
class _BriefingSections extends StatefulWidget {
  const _BriefingSections();

  @override
  State<_BriefingSections> createState() => _BriefingSectionsState();
}

class _BriefingSectionsState extends State<_BriefingSections> {
  static const _labels = {
    'weather': 'Weather',
    'calendar': 'Calendar events',
    'reminders': 'Pending reminders',
    'news': 'News headlines',
    'markets': 'Markets (crypto + S&P)',
    'notifications': 'Notification digest',
  };

  final _values = <String, bool>{};

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        for (final e in BriefingData.sectionKeys.entries) {
          _values[e.key] = prefs.getBool(e.value) ?? true;
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_values.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Wrap(
        spacing: 4,
        children: [
          for (final e in _labels.entries)
            SizedBox(
              width: 170,
              child: CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(e.value, style: const TextStyle(fontSize: 13)),
                value: _values[e.key] ?? true,
                onChanged: (v) async {
                  setState(() => _values[e.key] = v ?? true);
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool(
                    BriefingData.sectionKeys[e.key]!,
                    v ?? true,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Proactive "leaving soon?" heads-up before calendar events.
class _EventAlertsTile extends StatefulWidget {
  const _EventAlertsTile();

  @override
  State<_EventAlertsTile> createState() => _EventAlertsTileState();
}

class _EventAlertsTileState extends State<_EventAlertsTile> {
  bool _on = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() => _on = prefs.getBool('nova_event_alerts') ?? true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: const Icon(Icons.directions_walk_outlined),
      title: const Text('Event heads-up'),
      subtitle: const Text('"Leaving soon?" 30 min before calendar events'),
      contentPadding: EdgeInsets.zero,
      value: _on,
      onChanged: (v) async {
        setState(() => _on = v);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('nova_event_alerts', v);
        if (v) await ReminderService.instance.scheduleEventAlerts();
      },
    );
  }
}

/// City input for the weather part of the briefing. Typing a city is
/// deliberately permission-free: no GPS prompt, works with Open-Meteo's
/// keyless geocoder. Changing the city drops the cached coordinates.
class _BriefingCityField extends StatefulWidget {
  const _BriefingCityField();

  @override
  State<_BriefingCityField> createState() => _BriefingCityFieldState();
}

class _BriefingCityFieldState extends State<_BriefingCityField> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      _controller.text = prefs.getString(BriefingData.cityKey) ?? '';
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: _controller,
        decoration: const InputDecoration(
          labelText: 'Weather city (optional)',
          hintText: 'e.g. Montreal',
          prefixIcon: Icon(Icons.location_city),
        ),
        textInputAction: TextInputAction.done,
        onSubmitted: (v) async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(BriefingData.cityKey, v.trim());
          // Force re-geocoding next time.
          await prefs.remove('${BriefingData.cityKey}_lat');
          await prefs.remove('${BriefingData.cityKey}_lon');
        },
      ),
    );
  }
}

/// Routines — recurring automations Nova runs on a weekly schedule
/// ("every weekday morning, summarize my calendar"). Taps land as user
/// messages so the full agent tool loop chains through them.
class _RoutinesEditor extends StatefulWidget {
  const _RoutinesEditor();

  @override
  State<_RoutinesEditor> createState() => _RoutinesEditorState();
}

class _RoutinesEditorState extends State<_RoutinesEditor> {
  List<Routine> _routines = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final routines = await RoutineService.all();
    if (mounted) setState(() => _routines = routines);
  }

  Future<void> _save() async {
    await RoutineService.saveAll(_routines);
    await RoutineService.instance.scheduleAll(askPermission: true);
  }

  static const _dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  String _describe(Routine r) {
    final hh = r.hour.toString().padLeft(2, '0');
    final mm = r.minute.toString().padLeft(2, '0');
    final days = r.weekdays.length == 7
        ? 'every day'
        : r.weekdays.map((d) => _dayLabels[d - 1]).join(' ');
    return '$hh:$mm — $days';
  }

  Future<void> _add() async {
    final result = await showDialog<Routine>(
      context: context,
      builder: (_) => const _RoutineDialog(),
    );
    if (result == null) return;
    setState(() => _routines = [..._routines, result]);
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final r in _routines)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(r.prompt, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(_describe(r)),
            trailing: IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: () async {
                setState(() => _routines.removeWhere((e) => e.id == r.id));
                await _save();
              },
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _routines.length >= 10 ? null : _add,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add routine'),
          ),
        ),
      ],
    );
  }
}

class _RoutineDialog extends StatefulWidget {
  const _RoutineDialog();

  @override
  State<_RoutineDialog> createState() => _RoutineDialogState();
}

class _RoutineDialogState extends State<_RoutineDialog> {
  final _prompt = TextEditingController();
  TimeOfDay _time = const TimeOfDay(hour: 8, minute: 0);
  final Set<int> _weekdays = {1, 2, 3, 4, 5};

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  static const _dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New routine'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _prompt,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'What should Nova do?',
              hintText: 'e.g. Summarize my calendar for today',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 4,
            children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  label: Text(_dayLabels[d - 1]),
                  selected: _weekdays.contains(d),
                  onSelected: (v) => setState(
                    () => v ? _weekdays.add(d) : _weekdays.remove(d),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () async {
              final t = await showTimePicker(
                context: context,
                initialTime: _time,
              );
              if (t != null) setState(() => _time = t);
            },
            icon: const Icon(Icons.schedule, size: 18),
            label: Text('At ${_time.format(context)}'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (_prompt.text.trim().isEmpty || _weekdays.isEmpty) return;
            Navigator.pop(
              context,
              Routine(
                id: DateTime.now().millisecondsSinceEpoch.toString(),
                prompt: _prompt.text.trim(),
                hour: _time.hour,
                minute: _time.minute,
                weekdays: _weekdays.toList()..sort(),
              ),
            );
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}

/// Home address used by the navigate_to tool ("directions home").
class _HomeAddressTile extends StatefulWidget {
  const _HomeAddressTile();

  @override
  State<_HomeAddressTile> createState() => _HomeAddressTileState();
}

class _HomeAddressTileState extends State<_HomeAddressTile> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      _controller.text = prefs.getString(NovaTools.homeAddressKey) ?? '';
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      decoration: const InputDecoration(
        labelText: 'Home address (for "directions home")',
        border: OutlineInputBorder(),
        prefixIcon: Icon(Icons.home_outlined),
      ),
      onChanged: (v) async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(NovaTools.homeAddressKey, v.trim());
      },
    );
  }
}

/// Name + tone for the assistant. Both feed the system instruction,
/// which the engine pins when a chat opens — so changes apply to the
/// next conversation, not retroactively.
class _PersonalityEditor extends StatefulWidget {
  const _PersonalityEditor();

  @override
  State<_PersonalityEditor> createState() => _PersonalityEditorState();
}

class _PersonalityEditorState extends State<_PersonalityEditor> {
  final _name = TextEditingController();
  String _tone = 'friendly';

  static const _toneLabels = {
    'concise': 'Concise',
    'friendly': 'Friendly',
    'formal': 'Formal',
  };

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _name.text = prefs.getString('nova_assistant_name') ?? '';
        _tone = prefs.getString('nova_tone') ?? 'friendly';
      });
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('nova_assistant_name', _name.text.trim());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Applies to new conversations')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _name,
          decoration: const InputDecoration(
            labelText: 'Assistant name (default: Nova)',
            hintText: 'Nova',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onSubmitted: (_) => _saveName(),
          onEditingComplete: _saveName,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final e in _toneLabels.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: _tone == e.key,
                onSelected: (_) async {
                  setState(() => _tone = e.key);
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setString('nova_tone', e.key);
                },
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'The name also becomes the wake word. '
          'Personality applies to new conversations.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// App-lock setup: choose a PIN (biometric can be layered on top in
/// system settings presence). Toggling off requires the current PIN.
class _AppLockTile extends StatefulWidget {
  const _AppLockTile();

  @override
  State<_AppLockTile> createState() => _AppLockTileState();
}

class _AppLockTileState extends State<_AppLockTile> {
  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    SecurityService.isEnabled().then((v) {
      if (mounted) setState(() => _enabled = v);
    });
  }

  Future<String?> _pinDialog({
    required String title,
    String confirm = '',
  }) async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 8,
          decoration: InputDecoration(
            hintText: confirm.isEmpty ? 'PIN (4–8 digits)' : confirm,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    // Deliberately not disposed: the dialog route is still animating out
    // when this returns, and disposing early crashes the framework
    // (_dependents.isEmpty assertion). The controller is short-lived.
    return ok == true ? ctrl.text : null;
  }

  Future<void> _toggle(bool want) async {
    final messenger = ScaffoldMessenger.of(context);
    if (want) {
      final pin = await _pinDialog(title: 'Choose a PIN');
      if (pin == null || pin.length < 4) {
        if (pin != null) {
          messenger.showSnackBar(
            const SnackBar(content: Text('PIN must be at least 4 digits')),
          );
        }
        return;
      }
      final again = await _pinDialog(
        title: 'Confirm PIN',
        confirm: 'Re-enter the same PIN',
      );
      if (again != pin) {
        messenger.showSnackBar(
          const SnackBar(content: Text('PINs did not match')),
        );
        return;
      }
      await SecurityService.setPin(pin);
      setState(() => _enabled = true);
    } else {
      final pin = await _pinDialog(title: 'Enter PIN to disable');
      if (pin == null) return;
      if (!await SecurityService.checkPin(pin)) {
        messenger.showSnackBar(const SnackBar(content: Text('Wrong PIN')));
        return;
      }
      await SecurityService.disable();
      setState(() => _enabled = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: const Icon(Icons.lock_outline),
      title: const Text('App lock'),
      subtitle: const Text(
        'PIN + biometric unlock when Nova opens or returns',
      ),
      contentPadding: EdgeInsets.zero,
      value: _enabled,
      onChanged: _toggle,
    );
  }
}

/// Panic-clear: wipe every trace of user data after a double confirm.
class _PanicWipeTile extends StatelessWidget {
  const _PanicWipeTile();

  Future<void> _confirm(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final first = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Erase all data?'),
        content: const Text(
          'Every conversation, memory, reminder, document and setting '
          'will be permanently deleted. Downloaded models are kept '
          '(they contain no personal data).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Erase everything'),
          ),
        ],
      ),
    );
    if (first != true || !context.mounted) return;
    final second = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Are you absolutely sure?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Yes, erase'),
          ),
        ],
      ),
    );
    if (second != true) return;
    await SecurityService.wipeAll();
    messenger.showSnackBar(
      const SnackBar(content: Text('All data erased — restart Nova')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.delete_forever_outlined, color: Colors.red),
      title: const Text('Erase all data', style: TextStyle(color: Colors.red)),
      subtitle: const Text('Panic-clear every trace, double-confirmed'),
      contentPadding: EdgeInsets.zero,
      onTap: () => _confirm(context),
    );
  }
}

/// Focus-mode picker: Personal/Work/Study/Driving profiles reshape the
/// system instruction and filter the tool list. Applies to new chats,
/// same contract as personality.
class _FocusModePicker extends StatefulWidget {
  const _FocusModePicker();

  @override
  State<_FocusModePicker> createState() => _FocusModePickerState();
}

class _FocusModePickerState extends State<_FocusModePicker> {
  String _active = 'none';
  List<FocusMode> _modes = const [];

  @override
  void initState() {
    super.initState();
    FocusMode.all().then((modes) async {
      final active = await FocusMode.active();
      if (mounted) {
        setState(() {
          _modes = [FocusMode.none, ...modes];
          _active = active.id;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_modes.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Focus mode',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final m in _modes)
              ChoiceChip(
                label: Text('${m.emoji} ${m.name}'),
                selected: _active == m.id,
                onSelected: (_) async {
                  await FocusMode.setActive(m.id);
                  setState(() => _active = m.id);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          m.id == 'none'
                              ? 'Focus mode off'
                              : '${m.name} mode — applies to new chats',
                        ),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  }
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// Quiet hours: inside the window, Nova-initiated notifications defer
/// to morning (scheduled messages) or drop (event heads-ups that would
/// arrive after their event). User reminders always fire — they are
/// explicit requests, the top urgency tier.
class _QuietHoursTile extends StatefulWidget {
  const _QuietHoursTile();

  @override
  State<_QuietHoursTile> createState() => _QuietHoursTileState();
}

class _QuietHoursTileState extends State<_QuietHoursTile> {
  bool _enabled = false;
  int _start = 22 * 60;
  int _end = 7 * 60;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      setState(() {
        _enabled = prefs.getBool(QuietHours.enabledKey) ?? false;
        _start = prefs.getInt(QuietHours.startKey) ?? 22 * 60;
        _end = prefs.getInt(QuietHours.endKey) ?? 7 * 60;
      });
    });
  }

  String _fmt(int minutes) {
    final h = (minutes ~/ 60).toString().padLeft(2, '0');
    final m = (minutes % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _pick(bool isStart) async {
    final current = isStart ? _start : _end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (picked == null) return;
    final minutes = picked.hour * 60 + picked.minute;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(isStart ? QuietHours.startKey : QuietHours.endKey, minutes);
    setState(() => isStart ? _start = minutes : _end = minutes);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.bedtime_outlined),
          title: const Text('Quiet hours'),
          subtitle: Text(
            _enabled
                ? '${_fmt(_start)} – ${_fmt(_end)}: non-urgent notifications hold or drop'
                : 'Nova-initiated notifications hold until morning',
          ),
          value: _enabled,
          onChanged: (v) async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setBool(QuietHours.enabledKey, v);
            setState(() => _enabled = v);
          },
        ),
        if (_enabled)
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _pick(true),
                  child: Text('Starts ${_fmt(_start)}'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _pick(false),
                  child: Text('Ends ${_fmt(_end)}'),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// Keep-in-touch list: people Nova nudges you to reach out to every
/// N days (checked once daily at startup).
class _KeepInTouchTile extends StatefulWidget {
  const _KeepInTouchTile();

  @override
  State<_KeepInTouchTile> createState() => _KeepInTouchTileState();
}

class _KeepInTouchTileState extends State<_KeepInTouchTile> {
  List<Map<String, dynamic>> _entries = [];

  @override
  void initState() {
    super.initState();
    ContactCareService.entries().then((e) {
      if (mounted) setState(() => _entries = e);
    });
  }

  Future<void> _add() async {
    final nameCtrl = TextEditingController();
    final daysCtrl = TextEditingController(text: '14');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keep in touch'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextField(
              controller: daysCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Nudge every N days',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameCtrl.text.trim();
    final days = int.tryParse(daysCtrl.text.trim()) ?? 14;
    if (name.isEmpty) return;
    await ContactCareService.addEntry(name, days);
    final e = await ContactCareService.entries();
    if (mounted) setState(() => _entries = e);
  }

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      leading: const Icon(Icons.people_outline),
      title: const Text('Keep in touch'),
      subtitle: Text(
        _entries.isEmpty
            ? 'Nudges to reach out to people'
            : _entries.map((e) => e['name'] as String).join(', '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      children: [
        for (final e in _entries)
          ListTile(
            dense: true,
            title: Text(e['name'] as String),
            subtitle: Text('every ' + e['days'].toString() + ' days'),
            trailing: IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: () async {
                await ContactCareService.removeEntry(e['name'] as String);
                final list = await ContactCareService.entries();
                if (mounted) setState(() => _entries = list);
              },
            ),
          ),
        TextButton.icon(
          onPressed: _add,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add person'),
        ),
      ],
    );
  }
}

/// TTS voice picker — lists the voices of the platform speech engine.
class _VoicePicker extends StatefulWidget {
  const _VoicePicker();

  @override
  State<_VoicePicker> createState() => _VoicePickerState();
}

class _VoicePickerState extends State<_VoicePicker> {
  List<Map<String, String>> _voices = [];
  String? _selected;

  @override
  void initState() {
    super.initState();
    Future.wait([
      TtsService.instance.voices(),
      SharedPreferences.getInstance(),
    ]).then((r) {
      if (!mounted) return;
      setState(() {
        _voices = r[0] as List<Map<String, String>>;
        _selected =
            (r[1] as SharedPreferences).getString('nova_tts_voice');
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_voices.isEmpty) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.record_voice_over_outlined),
      title: const Text('Speaking voice'),
      subtitle: DropdownButton<String>(
        isExpanded: true,
        value: _voices.any(
          (v) => v['name']! + '|' + v['locale']! == _selected,
        )
            ? _selected
            : null,
        hint: const Text('System default'),
        items: [
          for (final v in _voices)
            DropdownMenuItem(
              value: v['name']! + '|' + v['locale']!,
              child: Text(
                v['name']! + ' (' + v['locale']! + ')',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ),
        ],
        onChanged: (value) async {
          setState(() => _selected = value);
          final prefs = await SharedPreferences.getInstance();
          if (value == null) {
            await prefs.remove('nova_tts_voice');
          } else {
            await prefs.setString('nova_tts_voice', value);
            await TtsService.instance.applySavedVoice();
            // Audible confirmation in the new voice.
            TtsService.instance.speak('This is my new voice');
          }
        },
      ),
    );
  }
}

/// High-contrast theme + text size — applied app-wide through the
/// settings controller the whole app rebuilds on.
class _AccessibilitySection extends StatefulWidget {
  const _AccessibilitySection({required this.settings});

  final SettingsController settings;

  @override
  State<_AccessibilitySection> createState() => _AccessibilitySectionState();
}

class _AccessibilitySectionState extends State<_AccessibilitySection> {
  late double _scale = widget.settings.textScale;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('High contrast'),
          subtitle: const Text(
            'Stronger colors and outlines for readability',
            style: TextStyle(fontSize: 12),
          ),
          value: widget.settings.highContrast,
          onChanged: (v) {
            widget.settings.update(highContrast: v);
            setState(() {});
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Text size'),
          subtitle: Slider(
            value: _scale,
            min: 0.85,
            max: 1.6,
            divisions: 5,
            label: (_scale * 100).round().toString() + '%',
            onChanged: (v) => setState(() => _scale = v),
            onChangeEnd: (v) => widget.settings.update(textScale: v),
          ),
          trailing: Text((_scale * 100).round().toString() + '%'),
        ),
      ],
    );
  }
}
