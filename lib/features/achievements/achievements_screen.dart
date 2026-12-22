import 'package:material_ui/material_ui.dart';

import '../../core/achievements/achievements_service.dart';

/// Trophy case: every achievement, unlocked or still locked. Private by
/// design — no sharing, no leaderboards.
class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({super.key});

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
  Set<String> _unlocked = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    AchievementsService.unlocked().then((u) {
      if (mounted) {
        setState(() {
          _unlocked = u;
          _loading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final entries = AchievementsService.catalog.entries.toList();
    final count = _unlocked.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Achievements')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  count == 0
                      ? 'No achievements yet — they unlock as you use Nova.'
                      : '$count of ${entries.length} unlocked',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                for (final e in entries)
                  Card(
                    child: ListTile(
                      leading: Text(
                        _unlocked.contains(e.key) ? '🏆' : '🔒',
                        style: const TextStyle(fontSize: 22),
                      ),
                      title: Text(e.value[0]),
                      subtitle: Text(e.value[1]),
                      trailing: _unlocked.contains(e.key)
                          ? const Icon(Icons.check_circle_outline,
                              color: Color(0xFF00695C))
                          : null,
                    ),
                  ),
              ],
            ),
    );
  }
}
