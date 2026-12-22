import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../chat/history_store.dart';
import '../models/message.dart';

/// Every image across every conversation — attached photos and generated
/// art — newest first. Optional [conversationId] scopes to one chat
/// ("Photos in this chat" from the chat overflow menu).
class MediaScreen extends StatefulWidget {
  const MediaScreen({super.key, this.conversationId});

  final String? conversationId;

  @override
  State<MediaScreen> createState() => _MediaScreenState();
}

class _MediaScreenState extends State<MediaScreen> {
  List<({ChatMessage message, String conversationTitle})> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final store = HistoryStore.instance;
    final conversations = await store.loadConversations();
    final items = <({ChatMessage message, String conversationTitle})>[];
    for (final c in conversations) {
      if (widget.conversationId != null && c.id != widget.conversationId) {
        continue;
      }
      final messages = await store.load(c.id);
      for (final m in messages) {
        if (m.imagePath != null && File(m.imagePath!).existsSync()) {
          items.add((message: m, conversationTitle: c.title));
        }
      }
    }
    items.sort((a, b) => b.message.createdAt.compareTo(a.message.createdAt));
    if (mounted) {
      setState(() {
        _items = items;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.conversationId == null ? 'Media' : 'Photos'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.photo_library_outlined,
                    size: 64,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'No images yet — attach a photo or ask\n'
                    'Nova to draw something.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(4),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
              ),
              itemCount: _items.length,
              itemBuilder: (context, i) {
                final item = _items[i];
                return GestureDetector(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _FullImageScreen(item: item),
                    ),
                  ),
                  child: Image.file(
                    File(item.message.imagePath!),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _FullImageScreen extends StatelessWidget {
  const _FullImageScreen({required this.item});

  final ({ChatMessage message, String conversationTitle}) item;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(item.conversationTitle)),
      body: Center(
        child: InteractiveViewer(
          child: Image.file(File(item.message.imagePath!)),
        ),
      ),
    );
  }
}
