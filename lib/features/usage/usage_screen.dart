import 'package:material_ui/material_ui.dart';

import '../../core/usage/usage_stats.dart';

/// Local usage insights — everything counted on-device, nothing leaves
/// the phone.
class UsageScreen extends StatefulWidget {
  const UsageScreen({super.key});

  @override
  State<UsageScreen> createState() => _UsageScreenState();
}

class _UsageScreenState extends State<UsageScreen> {
  Map<String, dynamic> _data = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    UsageStats.snapshot().then((d) {
      if (mounted) {
        setState(() {
          _data = d;
          _loading = false;
        });
      }
    });
  }

  String _fmtDuration(int ms) {
    if (ms < 1000) return '${ms}ms';
    final s = ms / 1000;
    if (s < 60) return '${s.toStringAsFixed(1)}s';
    return '${(s / 60).toStringAsFixed(1)}min';
  }

  @override
  Widget build(BuildContext context) {
    final sent = _data['sent'] as int? ?? 0;
    final replies = _data['replies'] as int? ?? 0;
    final tokens = _data['est_tokens'] as int? ?? 0;
    final genMs = _data['gen_ms'] as int? ?? 0;
    final days = (_data['days'] as List? ?? []).length;
    final tools = (_data['tools'] as Map? ?? {}).cast<String, dynamic>();
    final sortedTools = tools.entries.toList()
      ..sort((a, b) => (b.value as int).compareTo(a.value as int));
    final firstUse = _data['first_use'] as int?;

    return Scaffold(
      appBar: AppBar(title: const Text('Usage insights')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : sent == 0 && replies == 0
          ? const Center(
              child: Text('Nothing yet — stats build up as you chat.'),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    _StatCard(label: 'Messages sent', value: '$sent'),
                    _StatCard(label: 'Replies', value: '$replies'),
                  ],
                ),
                Row(
                  children: [
                    _StatCard(
                      label: 'Est. tokens generated',
                      value: tokens > 1000
                          ? '${(tokens / 1000).toStringAsFixed(1)}k'
                          : '$tokens',
                    ),
                    _StatCard(label: 'Active days', value: '$days'),
                  ],
                ),
                if (replies > 0)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.speed),
                      title: const Text('Average reply time'),
                      trailing: Text(
                        _fmtDuration(genMs ~/ replies),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                if ((_data['cost_samples'] as int? ?? 0) > 0) ...[
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.bolt),
                      title: const Text('Generation speed'),
                      trailing: Text(
                        () {
                          final ms = _data['cost_ms'] as int? ?? 1;
                          final t = _data['cost_tokens'] as int? ?? 0;
                          final perSec = ms > 0 ? t / (ms / 1000) : 0;
                          return '${perSec.toStringAsFixed(1)} tok/s';
                        }(),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  if ((_data['cost_drain_samples'] as int? ?? 0) > 0)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.battery_saver_outlined),
                        title: const Text('Battery per reply'),
                        subtitle: const Text(
                          'Measured on replies where the level moved',
                        ),
                        trailing: Text(
                          () {
                            final drain = _data['cost_drain'] as int? ?? 0;
                            final n = _data['cost_drain_samples'] as int? ?? 1;
                            return '${(drain / n).toStringAsFixed(1)}%';
                          }(),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
                if (firstUse != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.calendar_today_outlined),
                      title: const Text('Using Nova since'),
                      trailing: Text(
                        DateTime.fromMillisecondsSinceEpoch(firstUse)
                            .toString()
                            .split(' ')
                            .first,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                if (sortedTools.isNotEmpty) ...[
                  Text(
                    'Most-used tools',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  for (final t in sortedTools.take(8))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.build_outlined, size: 18),
                      title: Text(t.key.replaceAll('_', ' ')),
                      trailing: Text('${t.value}×'),
                    ),
                ] else
                  const Text(
                    'No tool calls yet — ask Nova for the time, weather, '
                    'or a reminder and they will show up here.',
                  ),
                const SizedBox(height: 24),
                Center(
                  child: TextButton.icon(
                    onPressed: () async {
                      await UsageStats.reset();
                      setState(() => _data = {});
                    },
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Reset stats'),
                  ),
                ),
              ],
            ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Text(
                value,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
