import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:material_ui/material_ui.dart';

/// Lists every installed on-device model with its size, role and state,
/// and lets the user free storage by uninstalling the ones they no longer
/// use. Deleting the ACTIVE model only removes the files — the next message
/// re-triggers the download flow, same as a fresh install.
class ModelManagerScreen extends StatefulWidget {
  const ModelManagerScreen({super.key});

  @override
  State<ModelManagerScreen> createState() => _ModelManagerScreenState();
}

class _ModelManagerScreenState extends State<ModelManagerScreen> {
  List<InstallationInfo>? _installations;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await FlutterEdgeAi.listInstallations();
      if (mounted) {
        setState(() {
          _installations = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _uninstall(InstallationInfo info) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${info.displayName}?'),
        content: const Text(
          'The model files are removed from this device. You can download '
          'the model again at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await FlutterEdgeAi.uninstallModel(info.installationId);
    } catch (_) {
      // A legacy or foreign installation may refuse; the reload below shows
      // the truth either way.
    }
    await _load();
  }

  static String _formatSize(int? bytes) {
    if (bytes == null) return '—';
    if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    final list = _installations;
    final totalBytes = (list ?? []).fold<int>(
      0,
      (sum, i) => sum + (i.sizeBytes ?? 0),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('On-device models')),
      body: _error != null
          ? Center(child: Text('Could not list models: $_error'))
          : list == null
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? const Center(
                      child: Text('No models downloaded yet.'),
                    )
                  : ListView(
                      children: [
                        for (final info in list)
                          ListTile(
                            leading: Icon(
                              info.isActive
                                  ? Icons.check_circle
                                  : Icons.circle_outlined,
                              color: info.isActive ? Colors.teal : null,
                            ),
                            title: Text(
                              info.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${info.role.name} · ${_formatSize(info.sizeBytes)}'
                              '${info.isActive ? ' · active' : ''}'
                              '${info.state != InstallationState.installed ? ' · ${info.state.name}' : ''}',
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Delete model',
                              onPressed: () => _uninstall(info),
                            ),
                          ),
                        const Divider(),
                        ListTile(
                          title: const Text('Total storage used'),
                          trailing: Text(
                            _formatSize(totalBytes),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
    );
  }
}
