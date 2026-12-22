import 'package:material_ui/material_ui.dart';

import '../chat/chat_controller.dart';
import '../chat/history_store.dart';

/// Every starred message across all conversations, newest first.
/// Tapping a row opens the conversation it belongs to.
class StarredScreen extends StatefulWidget {
  const StarredScreen({super.key, required this.controller});

  final ChatController controller;

  @override
  State<StarredScreen> createState() => _StarredScreenState();
}

class _StarredScreenState extends State<StarredScreen> {
  List<StarredHit> _hits = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final hits = await HistoryStore.instance.loadStarred();
    if (mounted) setState(() => _hits = hits);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Starred messages')),
      body: _hits.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Nothing starred yet — long-press any message '
                  'in a chat and tap Star.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              itemCount: _hits.length,
              itemBuilder: (context, i) {
                final h = _hits[i];
                return ListTile(
                  leading: Icon(
                    h.role == 'user'
                        ? Icons.person_outline
                        : Icons.auto_awesome,
                    size: 20,
                  ),
                  title: Text(
                    h.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(h.conversationTitle),
                  trailing: IconButton(
                    icon: const Icon(Icons.star, size: 20),
                    tooltip: 'Unstar',
                    onPressed: () async {
                      await HistoryStore.instance.setStarred(
                        h.messageId,
                        false,
                      );
                      // Keep the in-memory copy in sync if the message
                      // belongs to the open conversation.
                      final idx = widget.controller.messages.indexWhere(
                        (m) => m.id == h.messageId,
                      );
                      if (idx >= 0) {
                        widget.controller.messages[idx] = widget
                            .controller
                            .messages[idx]
                            .copyWith(starred: false);
                      }
                      _load();
                    },
                  ),
                  onTap: () {
                    widget.controller.switchTo(h.conversationId);
                    Navigator.of(context).pop();
                  },
                );
              },
            ),
    );
  }
}
