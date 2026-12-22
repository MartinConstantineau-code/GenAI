import 'package:material_ui/material_ui.dart';

import '../../core/notifications/notification_log.dart';

/// History of Nova's notification activity — scheduled reminders, fires,
/// snoozes, completions, briefings, event heads-ups, routine runs.
class NotificationInboxScreen extends StatefulWidget {
  const NotificationInboxScreen({super.key});

  @override
  State<NotificationInboxScreen> createState() =>
      _NotificationInboxScreenState();
}

class _NotificationInboxScreenState extends State<NotificationInboxScreen> {
  List<Map<String, dynamic>> _entries = [];
  bool _loading = true;

  static const _icons = {
    'scheduled': Icons.schedule,
    'fired': Icons.notifications_active_outlined,
    'snoozed': Icons.snooze,
    'completed': Icons.check_circle_outline,
    'briefing': Icons.wb_sunny_outlined,
    'event': Icons.event_outlined,
    'routine': Icons.repeat,
  };

  @override
  void initState() {
    super.initState();
    NotificationLog.entries().then((entries) {
      if (mounted) {
        setState(() {
          _entries = entries;
          _loading = false;
        });
      }
    });
  }

  String _when(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return 'today $hh:$mm';
    }
    return '${t.month}/${t.day} $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (_entries.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Clear history',
              onPressed: () async {
                await NotificationLog.clear();
                setState(() => _entries = []);
              },
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.notifications_none,
                    size: 64,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Nothing yet — reminders, briefings and\n'
                    'routine runs will appear here.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          : ListView.separated(
              itemCount: _entries.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final e = _entries[i];
                final kind = e['kind'] as String? ?? '';
                return ListTile(
                  dense: true,
                  leading: Icon(_icons[kind] ?? Icons.notifications_outlined),
                  title: Text(
                    e['text'] as String? ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(kind),
                  trailing: Text(
                    _when(e['at'] as int? ?? 0),
                    style: const TextStyle(fontSize: 12),
                  ),
                );
              },
            ),
    );
  }
}
