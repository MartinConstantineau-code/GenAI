import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/settings_controller.dart';

/// Shown once on first launch: what Nova is, and which on-device model to
/// start with. The choice only writes the same model_url preference the
/// settings screen edits — no separate state to drift out of sync.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.settings,
    required this.onDone,
  });

  final SettingsController settings;
  final VoidCallback onDone;

  static const prefKey = 'onboarding_done';

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const _choices = [
    (
      label: 'Vision — text + photos',
      detail: 'Qwen2-VL 2B · ~1.6 GB download · understands images you share',
      url: 'https://huggingface.co/litert-community/Qwen2-VL-2B/resolve/main/Qwen2-VL-2B.litertlm',
    ),
    (
      label: 'Fast — text only',
      detail:
          'Qwen2.5 1.5B · ~940 MB · quicker replies, no photo understanding',
      url: 'https://huggingface.co/bartowski/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/Qwen2.5-1.5B-Instruct-Q4_K_M.gguf',
    ),
    (
      label: 'Tiny — lowest storage',
      detail: 'SmolLM2 135M · ~138 MB · noticeably less capable, very fast',
      url: 'https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF/resolve/main/SmolLM2-135M-Instruct-Q8_0.gguf',
    ),
  ];

  int _selected = 0;

  /// LiteRT-LM (.litertlm) bundles only run on Android/iOS — everywhere
  /// else llama.cpp runs GGUF files. On web/desktop the vision choice is
  /// hidden rather than failing at first use.
  List<int> get _allowed {
    if (kIsWeb) {
      return [
        for (var i = 0; i < _choices.length; i++)
          if (_choices[i].url.endsWith('.gguf')) i,
      ];
    }
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return [
        for (var i = 0; i < _choices.length; i++)
          if (_choices[i].url.endsWith('.gguf')) i,
      ];
    }
    return List.generate(_choices.length, (i) => i);
  }

  Future<void> _finish() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(OnboardingScreen.prefKey, true);
    final allowed = _allowed;
    final pick = allowed.contains(_selected) ? _selected : allowed.last;
    await widget.settings.update(modelUrl: _choices[pick].url);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 32),
            Icon(Icons.auto_awesome, size: 64, color: colors.primary),
            const SizedBox(height: 16),
            Text(
              'Welcome to Nova',
              style: Theme.of(context).textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            _FeatureRow(
              icon: Icons.lock_outline,
              title: 'Private and on-device',
              detail:
                  'Replies are generated on your phone — nothing leaves it.',
            ),
            _FeatureRow(
              icon: Icons.mic_none,
              title: 'Voice conversations',
              detail: 'Talk to Nova, hear the answers spoken back.',
            ),
            _FeatureRow(
              icon: Icons.description_outlined,
              title: 'Your documents',
              detail: 'Import PDFs and ebooks, then ask questions about them.',
            ),
            _FeatureRow(
              icon: Icons.wb_sunny_outlined,
              title: 'Proactive briefings',
              detail:
                  'Weather, calendar, news and markets every morning — '
                  'if you want them.',
            ),
            const SizedBox(height: 24),
            Text(
              'Choose your starting model',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            RadioGroup<int>(
              groupValue: _selected,
              onChanged: (v) => setState(() => _selected = v ?? 0),
              child: Column(
                children: [
                  for (final i in _allowed)
                    RadioListTile<int>(
                      value: i,
                      title: Text(_choices[i].label),
                      subtitle: Text(_choices[i].detail),
                      contentPadding: EdgeInsets.zero,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Downloads once over Wi-Fi or data. You can switch models '
              'later in Settings.',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _finish,
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Get started', style: TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(height: 4),
            Center(
              child: TextButton(
                onPressed: _finish,
                child: const Text('Skip — use the recommended model'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 20, color: colors.onPrimaryContainer),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  detail,
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
