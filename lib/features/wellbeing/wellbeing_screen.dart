import 'package:material_ui/material_ui.dart';

import '../../core/wellbeing/wellbeing_service.dart';
import '../../core/notifications/reminder_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Journal streaks + mood history — everything computed on-device from
/// local logs. Empty states point at the journal template, which is how
/// entries start counting.
class WellbeingScreen extends StatefulWidget {
  const WellbeingScreen({super.key});

  @override
  State<WellbeingScreen> createState() => _WellbeingScreenState();
}

class _WellbeingScreenState extends State<WellbeingScreen> {
  int _streak = 0;
  int _totalDays = 0;
  double? _average;
  List<Map<String, dynamic>> _moods = [];
  bool _loading = true;

  static const _moodFaces = {1: '😞', 2: '😕', 3: '😐', 4: '🙂', 5: '😄'};

  @override
  void initState() {
    super.initState();
    Future.wait([
      WellbeingService.streak(),
      WellbeingService.totalJournalDays(),
      WellbeingService.averageMood(),
      WellbeingService.moods(),
    ]).then((r) {
      if (mounted) {
        setState(() {
          _streak = r[0] as int;
          _totalDays = r[1] as int;
          _average = r[2] as double?;
          _moods = (r[3] as List).cast<Map<String, dynamic>>();
          _loading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Wellbeing')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              Text(
                                '$_streak',
                                style: const TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                _streak == 1
                                    ? 'day journal streak'
                                    : 'day journal streak',
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              Text(
                                '$_totalDays',
                                style: const TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const Text('total journal days'),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_totalDays == 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Start a Daily journal from the new-conversation '
                      'templates — each day you write counts toward the streak.',
                    ),
                  ),
                const SizedBox(height: 16),
                _WeeklyReflectionTile(),
                const _InsightsCard(),
                Row(
                  children: [
                    Text(
                      'Mood',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const Spacer(),
                    if (_average != null)
                      Text(
                        '7-day average: ${_moodFaces[_average!.round()] ?? '😐'} '
                        '${_average!.toStringAsFixed(1)}',
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_moods.isEmpty)
                  const Text(
                    'No moods logged yet — tell Nova how you feel in a '
                    'journal conversation and it records them here.',
                  )
                else
                  for (final m in _moods)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Text(
                        _moodFaces[m['mood']] ?? '😐',
                        style: const TextStyle(fontSize: 22),
                      ),
                      title: Text(
                        (m['note'] as String? ?? '').isEmpty
                            ? 'Mood check-in'
                            : m['note'] as String,
                      ),
                      trailing: Text(
                        DateTime.fromMillisecondsSinceEpoch(
                          m['at'] as int? ?? 0,
                        ).toString().substring(0, 10),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
              ],
            ),
    );
  }
}

/// Locally-computed mood correlations: best/worst weekdays,
/// week-over-week trend, journaling effect.
class _InsightsCard extends StatelessWidget {
  const _InsightsCard();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: WellbeingService.insights(),
      builder: (_, snap) {
        final ins = snap.data ?? {};
        if (ins.isEmpty) return const SizedBox.shrink();
        final lines = <String>[];
        final weekdays = ins['weekdays'] as Map<String, double>?;
        if (weekdays != null && weekdays.length >= 2) {
          final sorted = weekdays.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
          lines.add(
            'Best day: ' +
                sorted.first.key +
                ' (' +
                sorted.first.value.toStringAsFixed(1) +
                ') — toughest: ' +
                sorted.last.key +
                ' (' +
                sorted.last.value.toStringAsFixed(1) +
                ')',
          );
        }
        final trend = ins['trend'] as double?;
        if (trend != null) {
          lines.add(
            trend > 0.2
                ? '📈 Trending up versus last week'
                : trend < -0.2
                    ? '📉 Trending down versus last week'
                    : '➡ Steady versus last week',
          );
        }
        final effect = ins['journalEffect'] as double?;
        if (effect != null) {
          lines.add(
            effect > 0.15
                ? 'Your mood runs higher on days you journal'
                : effect < -0.15
                    ? 'Mood dips on journaling days — writing may be how you process hard days'
                    : 'Journaling days and other days look similar so far',
          );
        }
        if (lines.isEmpty) return const SizedBox.shrink();
        return Card(
          margin: const EdgeInsets.only(bottom: 16),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Insights',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(line, style: const TextStyle(fontSize: 13)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Toggle for the Sunday-evening weekly reflection notification.
class _WeeklyReflectionTile extends StatefulWidget {
  @override
  State<_WeeklyReflectionTile> createState() =>
      _WeeklyReflectionTileState();
}

class _WeeklyReflectionTileState extends State<_WeeklyReflectionTile> {
  bool _on = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(() => _on = prefs.getBool('nova_weekly_wellbeing') ?? false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Weekly reflection'),
      subtitle: const Text(
        'Sunday evening — Nova looks back at your week',
        style: TextStyle(fontSize: 12),
      ),
      value: _on,
      onChanged: (v) async {
        setState(() => _on = v);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('nova_weekly_wellbeing', v);
        if (v) {
          await ReminderService.instance.scheduleWeeklyWellbeing();
        } else {
          await ReminderService.instance.cancelWeeklyWellbeing();
        }
      },
    );
  }
}
