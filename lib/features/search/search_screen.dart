import 'package:material_ui/material_ui.dart';

import '../chat/history_store.dart';

/// Full-text search across every conversation, newest hits first.
/// Tapping a hit pops back with the conversation id so the chat screen
/// can open it.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  List<SearchHit> _hits = [];
  bool _searched = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run(String query) async {
    final hits = await HistoryStore.instance.search(query);
    if (mounted) {
      setState(() {
        _hits = hits;
        _searched = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Search all conversations',
            border: InputBorder.none,
          ),
          textInputAction: TextInputAction.search,
          onChanged: _run,
          onSubmitted: _run,
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (!_searched) {
      return const Center(child: Text('Type to search every message'));
    }
    if (_hits.isEmpty) {
      return const Center(child: Text('No matches'));
    }
    return ListView.separated(
      itemCount: _hits.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final hit = _hits[i];
        final snippet = hit.snippet.length > 140
            ? '${hit.snippet.substring(0, 140)}…'
            : hit.snippet;
        return ListTile(
          title: Text(
            hit.conversationTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(snippet, maxLines: 2, overflow: TextOverflow.ellipsis),
          onTap: () => Navigator.of(context).pop(hit.conversationId),
        );
      },
    );
  }
}
