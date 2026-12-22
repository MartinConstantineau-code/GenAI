import 'package:material_ui/material_ui.dart';

import '../../core/security/security_service.dart';

/// PIN-pad lock gate shown at startup (and on resume) when the user
/// enabled the app lock. Biometric is attempted once automatically when
/// enabled; the PIN always works as fallback.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.onUnlocked});

  final VoidCallback onUnlocked;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _entered = '';
  bool _wrong = false;

  @override
  void initState() {
    super.initState();
    SecurityService.biometricEnabled().then((enabled) async {
      if (!enabled) return;
      final ok = await SecurityService.tryBiometric();
      if (ok && mounted) widget.onUnlocked();
    });
  }

  Future<void> _submit() async {
    if (await SecurityService.checkPin(_entered)) {
      widget.onUnlocked();
    } else {
      setState(() {
        _wrong = true;
        _entered = '';
      });
    }
  }

  void _key(String digit) {
    if (_entered.length >= 8) return;
    setState(() {
      _entered += digit;
      _wrong = false;
    });
    if (_entered.length >= 4) _submit();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline, size: 56, color: colors.primary),
              const SizedBox(height: 16),
              Text(
                _wrong ? 'Wrong PIN — try again' : 'Nova is locked',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 8; i++)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: CircleAvatar(
                        radius: 5,
                        backgroundColor: i < _entered.length
                            ? colors.primary
                            : colors.outlineVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              for (final row in const [
                ['1', '2', '3'],
                ['4', '5', '6'],
                ['7', '8', '9'],
                ['', '0', '⌫'],
              ])
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final key in row)
                      Padding(
                        padding: const EdgeInsets.all(6),
                        child: key.isEmpty
                            ? const SizedBox(width: 64, height: 64)
                            : SizedBox(
                                width: 64,
                                height: 64,
                                child: key == '⌫'
                                    ? IconButton(
                                        icon: const Icon(
                                          Icons.backspace_outlined,
                                        ),
                                        onPressed: () {
                                          if (_entered.isNotEmpty) {
                                            setState(
                                              () => _entered = _entered
                                                  .substring(
                                                    0,
                                                    _entered.length - 1,
                                                  ),
                                            );
                                          }
                                        },
                                      )
                                    : FilledButton.tonal(
                                        onPressed: () => _key(key),
                                        child: Text(
                                          key,
                                          style: const TextStyle(fontSize: 20),
                                        ),
                                      ),
                              ),
                      ),
                  ],
                ),
              TextButton.icon(
                icon: const Icon(Icons.fingerprint),
                label: const Text('Use biometric'),
                onPressed: () async {
                  final ok = await SecurityService.tryBiometric();
                  if (ok && mounted) widget.onUnlocked();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
