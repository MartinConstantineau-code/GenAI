import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/rag/rag_service.dart';
import '../../core/achievements/achievements_service.dart';

/// Manage the documents Nova can answer questions about. Everything is
/// indexed on-device: the files never leave the phone, and neither do
/// their embeddings.
class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key});

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends State<DocumentsScreen> {
  List<String> _docs = [];
  bool _busy = false;
  int? _progress;
  String? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (RagService.instance.isReady) {
      final docs = await RagService.instance.listDocuments();
      if (mounted) setState(() => _docs = docs);
    }
  }

  Future<void> _import() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'txt', 'md', 'docx', 'epub'],
    );
    final path = picked?.files.single.path;
    if (path == null) return;

    setState(() {
      _busy = true;
      _status = RagService.instance.isReady
          ? 'Indexing…'
          : 'Downloading the embedding model (one time)…';
    });
    try {
      if (!RagService.instance.isReady) {
        await RagService.instance.initialize(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
      }
      if (mounted) {
        setState(() {
          _progress = null;
          _status = 'Indexing…';
        });
      }
      final chunks = await RagService.instance.importDocument(path);
      if (chunks > 0) AchievementsService.unlock('doc_first');
      if (mounted) {
        setState(() => _status = 'Indexed $chunks chunks');
      }
      await _load();
    } catch (e) {
      if (mounted) setState(() => _status = 'Import failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _delete(String name) async {
    await RagService.instance.deleteDocument(name);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Documents')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Nova answers questions about these documents. '
            'Indexing and retrieval run entirely on-device.',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _import,
            icon: const Icon(Icons.upload_file_outlined),
            label: const Text('Import PDF or text file'),
          ),
          if (_busy || _status != null) ...[
            const SizedBox(height: 12),
            if (_progress != null)
              LinearProgressIndicator(value: _progress! / 100),
            const SizedBox(height: 4),
            Text(_status ?? '', style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 16),
          const Divider(),
          if (_docs.isEmpty && !_busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('No documents yet')),
            ),
          for (final doc in _docs)
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(doc, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(doc),
              ),
            ),
        ],
      ),
    );
  }
}
