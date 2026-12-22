import 'dart:async';
import 'dart:typed_data';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/templates/conversation_templates.dart';
import '../../core/imagegen/image_gen_service.dart';
import '../../core/quickreplies/quick_replies.dart';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/transcription/transcription_service.dart';

import '../../core/tts/tts_service.dart';

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/vision/vision_service.dart';
import 'package:share_plus/share_plus.dart';
import 'package:pdf/widgets.dart' as pw;

import '../media/media_screen.dart';
import '../notifications/notification_inbox_screen.dart';
import '../starred/starred_screen.dart';
import '../wellbeing/wellbeing_screen.dart';
import '../achievements/achievements_screen.dart';
import 'history_store.dart';
import '../search/search_screen.dart';

import 'package:speech_to_text/speech_to_text.dart';
import '../../core/voice/wake_word_service.dart';
import '../../core/voice/background_wake.dart';

import '../models/message.dart';
import '../documents/documents_screen.dart';
import 'chat_controller.dart';
import 'share_image.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.controller,
    this.onOpenSettings,
    this.speakReplies = true,
    this.onToggleSpeak,
  });

  final ChatController controller;
  final void Function(BuildContext context)? onOpenSettings;
  final bool speakReplies;
  final ValueChanged<bool>? onToggleSpeak;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _picker = ImagePicker();
  XFile? _pendingImage;
  // Additional images for multi-pick: sent as their own messages before
  // the main one so vision context accumulates the whole set — that is
  // what makes "compare these" work.
  List<XFile> _pendingExtraImages = [];

  /// Non-image attachment waiting to be sent: voice note or text file.
  String? _pendingAttachmentPath;
  String? _pendingAttachmentName;
  String? _pendingAttachmentType;

  @override
  void initState() {
    super.initState();
    // Widget mic-note tap: straight into recording, transcript autosends.
    widget.controller.voiceNoteHandler = () {
      if (mounted) _recordVoiceNote(autoSend: true);
    };
  }

  Future<void> _pickImage(ImageSource source) async {
    final picked = await _picker.pickImage(
      source: source,
      maxWidth: 1024,
      maxHeight: 1024,
    );
    if (picked != null) setState(() => _pendingImage = picked);
  }

  Future<void> _pickMultipleImages() async {
    final picked = await _picker.pickMultiImage(maxWidth: 1024, maxHeight: 1024);
    if (picked.isEmpty) return;
    setState(() {
      _pendingImage = picked.first;
      _pendingExtraImages = picked.skip(1).toList();
    });
  }

  /// Document scan: on-device OCR (ML Kit) extracts the text before the
  /// photo even sends — the extracted text rides along as context so the
  /// vision model doesn't have to squint at pixels. Falls back to plain
  /// vision when OCR finds nothing.
  Future<void> _scanDocument() async {
    final picked = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
    );
    if (picked == null) return;
    final text = await VisionService.extractText(picked.path);
    setState(() {
      _pendingImage = picked;
      if (text != null) {
        _input.text = 'Here is the text extracted from this document photo:\n'
            '\"\"\"' +
            text +
            '\"\"\"\nSummarize what this document is in one sentence, then '
                'list the key facts (dates, amounts, names).';
      } else {
        _input.text = 'Extract all text from this document photo. Then '
            'summarize what the document is in one sentence.';
      }
    });
  }

  /// Barcode/QR scan: capture a photo, decode on-device, drop the result
  /// in the composer with a prompt asking Nova what to do with it.
  Future<void> _scanBarcode() async {
    final picked = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
    );
    if (picked == null) return;
    final codes = await VisionService.scanBarcodes(picked.path);
    if (!mounted) return;
    setState(() {
      if (codes.isEmpty) {
        _input.text = 'I tried to scan a barcode but nothing decoded — '
            'what should I check?';
      } else {
        _input.text = 'I scanned this barcode/QR code: ' +
            codes.join(', ') +
            '. Look up or explain what this is.';
      }
    });
  }

  /// Real-world lens: capture and ask open-ended questions about what
  /// the camera sees — the prefill nudges descriptive Q&A.
  Future<void> _lensCapture() async {
    final picked = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
    );
    if (picked == null) return;
    setState(() {
      _pendingImage = picked;
      if (_input.text.trim().isEmpty) {
        _input.text = 'What am I looking at? Describe it and anything '
            'useful to know about it.';
      }
    });
  }

  Future<void> _pickTextFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['txt', 'md', 'csv', 'json', 'log'],
    );
    final path = result?.files.single.path;
    if (path == null) return;
    // Copy into app storage — the original may disappear.
    final dir = await getApplicationDocumentsDirectory();
    final files = Directory('${dir.path}/attachments')..createSync();
    final name = result!.files.single.name;
    final dest =
        '${files.path}/file_${DateTime.now().millisecondsSinceEpoch}_$name';
    await File(path).copy(dest);
    setState(() {
      _pendingAttachmentPath = dest;
      _pendingAttachmentName = name;
      _pendingAttachmentType = 'file';
    });
  }

  Future<void> _recordVoiceNote({bool autoSend = false}) async {
    final recorder = AudioRecorder();
    if (!await recorder.hasPermission()) {
      await recorder.dispose();
      return;
    }
    final dir = await getApplicationDocumentsDirectory();
    final notes = Directory('${dir.path}/voicenotes')..createSync();
    final path =
        '${notes.path}/note_${DateTime.now().millisecondsSinceEpoch}.wav';
    // WAV (pcm16): sherpa-onnx reads wave files directly, so the voice
    // note can be transcribed on-device without an audio decode step.
    await recorder.start(
      const RecordConfig(encoder: AudioEncoder.wav),
      path: path,
    );
    if (!mounted) {
      await recorder.dispose();
      return;
    }
    final stop = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Recording voice note'),
        content: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.mic, color: Colors.red),
            SizedBox(width: 8),
            Text('Recording…'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Done'),
          ),
        ],
      ),
    );
    await recorder.stop();
    await recorder.dispose();
    if (stop == true) {
      setState(() {
        _pendingAttachmentPath = path;
        _pendingAttachmentName = 'Voice note';
        _pendingAttachmentType = 'voice';
      });
      // Transcribe on-device in the background; the transcript lands in
      // the composer as editable text so nothing is sent unreviewed.
      // First use downloads the whisper model (~75MB) with progress.
      final transcription = TranscriptionService.instance.transcribe(path);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Transcribing voice note…'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      transcription.then((text) {
        if (!mounted || text.isEmpty) return;
        if (autoSend) {
          // Widget flow: one tap, no review step — the transcript is
          // the message. The voice note itself rides as an attachment.
          _input.text = text;
          _send();
          return;
        }
        if (_input.text.trim().isEmpty) {
          setState(() {
            _input.text = text;
            _input.selection = TextSelection.collapsed(
              offset: text.length,
            );
          });
        }
      });
    } else {
      try {
        File(path).deleteSync();
      } catch (_) {}
    }
  }

  /// New conversation: offers templates alongside a blank start.
  /// Long-press isn't needed for discovery — the picker is lightweight.
  Future<void> _newConversationWithTemplates(BuildContext context) async {
    final templates = await ConversationTemplates.all();
    if (!context.mounted) return;
    final picked = await showModalBottomSheet<ConversationTemplate>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Blank conversation'),
              onTap: () => Navigator.pop(ctx),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                'Templates',
                style: Theme.of(ctx).textTheme.labelLarge,
              ),
            ),
            for (final t in templates)
              ListTile(
                leading: Text(t.emoji, style: const TextStyle(fontSize: 22)),
                title: Text(t.name),
                subtitle: Text(
                  t.instructions,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(ctx, t),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (picked == null) {
      await widget.controller.newConversation();
    } else {
      await ConversationTemplates.startTemplated(widget.controller, picked);
    }
  }

  /// Rendered PDF export: title header + one block per message with
  /// role labels — a document you can archive or print, not a data dump.
  /// Generates a spoken summary of this chat with on-device TTS and
  /// shares the audio file — podcast-style recap.
  Future<void> _shareAudioSummary() async {
    final controller = widget.controller;
    if (controller.messages.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Generating audio summary…')),
    );
    // Reuse the summarizer — capture the generated reply as it completes.
    final before = controller.messages.length;
    await controller.summarize();
    // Wait for generation to finish (bounded).
    var waited = 0;
    while (controller.generating && waited < 60) {
      await Future<void>.delayed(const Duration(seconds: 1));
      waited++;
    }
    if (!mounted) return;
    final replies = controller.messages
        .skip(before)
        .where((m) => m.role != MessageRole.user && !m.isStreaming && m.text.trim().isNotEmpty)
        .map((m) => m.text)
        .toList();
    if (replies.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No summary generated yet — try again')),
      );
      return;
    }
    final fileName = 'nova_summary_${DateTime.now().millisecondsSinceEpoch}';
    final ok = await TtsService.instance.synthesizeToFile(
      replies.last,
      fileName,
    );
    if (!mounted) return;
    if (ok == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Audio synthesis failed on this device')),
      );
      return;
    }
    await SharePlus.instance.share(
      ShareParams(files: [XFile(ok)], text: 'Nova audio summary'),
    );
  }

  Future<void> _exportPdf(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final doc = pw.Document();
      final c = widget.controller;
      doc.addPage(
        pw.MultiPage(
          build: (ctx) => [
            pw.Header(level: 0, text: c.conversationTitle),
            pw.Text(
              'Exported from Nova on '
              '${DateTime.now().toString().substring(0, 16)}',
              style: const pw.TextStyle(fontSize: 9),
            ),
            pw.SizedBox(height: 12),
            for (final m in c.messages)
              if (!m.isStreaming && m.text.trim().isNotEmpty)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 10),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        m.role == MessageRole.user ? 'You' : 'Nova',
                        style: pw.TextStyle(
                          fontWeight: pw.FontWeight.bold,
                          fontSize: 10,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(m.text, style: const pw.TextStyle(fontSize: 11)),
                    ],
                  ),
                ),
          ],
        ),
      );
      final dir = await getApplicationDocumentsDirectory();
      final safe = c.conversationTitle.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
      final file = File('${dir.path}/nova_export_$safe.pdf');
      await file.writeAsBytes(await doc.save());
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], subject: c.conversationTitle),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('PDF export failed: $e')));
    }
  }

  void _showAttachSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photo from gallery'),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Multiple photos'),
              subtitle: const Text('Compare or combine several images'),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickMultipleImages();
              },
            ),
            ListTile(
              leading: const Icon(Icons.document_scanner_outlined),
              title: const Text('Scan a document'),
              subtitle: const Text('Camera + automatic text extraction'),
              onTap: () {
                Navigator.pop(sheetContext);
                _scanDocument();
              },
            ),
            ListTile(
              leading: const Icon(Icons.center_focus_strong),
              title: const Text('Lens — ask about what you see'),
              subtitle: const Text('Camera + real-world Q&A'),
              onTap: () {
                Navigator.pop(sheetContext);
                _lensCapture();
              },
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_scanner),
              title: const Text('Scan barcode / QR'),
              subtitle: const Text('Decoded on-device'),
              onTap: () {
                Navigator.pop(sheetContext);
                _scanBarcode();
              },
            ),
            ListTile(
              leading: const Icon(Icons.mic_outlined),
              title: const Text('Voice note'),
              onTap: () {
                Navigator.pop(sheetContext);
                _recordVoiceNote();
              },
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Text file'),
              subtitle: const Text('txt, md, csv, json — Nova reads it'),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickTextFile();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showPromptHistory() async {
    final prompts = await ChatController.promptHistory();
    if (!mounted || prompts.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Recent prompts',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            for (final p in prompts)
              ListTile(
                dense: true,
                leading: const Icon(Icons.history, size: 18),
                title: Text(p, maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _input.text = p;
                  _input.selection = TextSelection.collapsed(
                    offset: p.length,
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _editInstructions() async {
    final c = widget.controller;
    final current = c.conversations
        .where((x) => x.id == c.conversationId)
        .map((x) => x.instructions ?? '')
        .firstOrNull ??
        '';
    final ctrl = TextEditingController(text: current);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Instructions for this chat'),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'e.g. Always answer in French, keep it short',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await c.setInstructions(ctrl.text);
    }
    // Not disposed — see settings: disposing during route-out crashes.
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() async {
    HapticFeedback.lightImpact();
    final text = _input.text;
    final image = _pendingImage;
    if (widget.controller.generating) return; // keep input for later
    _input.clear();
    setState(() => _pendingImage = null);
    String? imagePath;
    if (image != null) {
      // Copy out of the picker cache (OS may clean it) so history keeps it.
      final dir = await getApplicationDocumentsDirectory();
      final images = Directory('${dir.path}/images')..createSync();
      imagePath =
          '${images.path}/img_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await File(image.path).copy(imagePath);
    }
    final attachmentPath = _pendingAttachmentPath;
    final attachmentName = _pendingAttachmentName;
    final attachmentType = _pendingAttachmentType;
    setState(() {
      _pendingAttachmentPath = null;
      _pendingAttachmentName = null;
      _pendingAttachmentType = null;
    });
    // Multi-pick: each extra image becomes its own message first (the
    // vision context accumulates them), the typed text rides the last.
    final extras = List<XFile>.of(_pendingExtraImages);
    setState(() => _pendingExtraImages = []);
    for (final extra in extras) {
      final dir = await getApplicationDocumentsDirectory();
      final images = Directory('${dir.path}/images')..createSync();
      final p =
          '${images.path}/img_${DateTime.now().millisecondsSinceEpoch}_x.jpg';
      await File(extra.path).copy(p);
      await widget.controller.send('', imagePath: p);
      while (widget.controller.generating) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    widget.controller.send(
      text,
      imagePath: imagePath,
      attachmentPath: attachmentPath,
      attachmentName: attachmentName,
      attachmentType: attachmentType,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  List<Widget> _groupedConversationTiles(
    List<ConversationMeta> convs,
    bool inDrawer,
  ) {
    Widget tile(ConversationMeta c) => ListTile(
      dense: true,
      leading: c.pinned ? const Icon(Icons.push_pin, size: 16) : null,
      title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      selected: c.id == widget.controller.conversationId,
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline, size: 20),
        onPressed: () => widget.controller.deleteConversation(c.id),
      ),
      onTap: () {
        widget.controller.switchTo(c.id);
        if (inDrawer) Navigator.of(context).pop();
      },
      onLongPress: () => _conversationActions(context, c),
    );

    final tiles = <Widget>[];
    final pinned = convs.where((c) => c.pinned).toList();
    final unpinned = convs.where((c) => !c.pinned).toList();
    final folders = <String>{};
    for (final c in unpinned) {
      if ((c.folder ?? '').isNotEmpty) folders.add(c.folder!);
    }
    final sortedFolders = folders.toList()..sort();
    for (final c in pinned) {
      tiles.add(tile(c));
    }
    for (final f in sortedFolders) {
      tiles.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
          child: Text(
            f,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      );
      for (final c in unpinned.where((c) => c.folder == f)) {
        tiles.add(tile(c));
      }
    }
    for (final c in unpinned.where((c) => (c.folder ?? '').isEmpty)) {
      tiles.add(tile(c));
    }
    return tiles;
  }

  void _conversationActions(BuildContext context, ConversationMeta c) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                c.pinned ? Icons.push_pin_outlined : Icons.push_pin,
              ),
              title: Text(c.pinned ? 'Unpin' : 'Pin to top'),
              onTap: () {
                Navigator.pop(sheetContext);
                widget.controller.setPinned(c.id, !c.pinned);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () async {
                Navigator.pop(sheetContext);
                final controller = TextEditingController(text: c.title);
                final name = await showDialog<String>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Rename conversation'),
                    content: TextField(
                      controller: controller,
                      autofocus: true,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (v) => Navigator.pop(dialogContext, v),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () =>
                            Navigator.pop(dialogContext, controller.text),
                        child: const Text('Rename'),
                      ),
                    ],
                  ),
                );
                if (name != null) {
                  await widget.controller.renameConversation(c.id, name);
                }
                controller.dispose();
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(
                (c.folder ?? '').isEmpty ? 'Move to folder' : 'Change folder',
              ),
              subtitle: (c.folder ?? '').isEmpty ? null : Text(c.folder!),
              onTap: () async {
                Navigator.pop(sheetContext);
                await _pickFolder(c);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickFolder(ConversationMeta c) async {
    final existing = <String>{};
    for (final other in widget.controller.conversations) {
      if ((other.folder ?? '').isNotEmpty) existing.add(other.folder!);
    }
    final names = existing.toList()..sort();
    final customController = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Move to folder'),
        children: [
          for (final f in names)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, f),
              child: Text(f),
            ),
          if ((c.folder ?? '').isNotEmpty)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, ''),
              child: const Text('Remove from folder'),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
            child: TextField(
              controller: customController,
              decoration: const InputDecoration(
                labelText: 'New folder',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (v) => Navigator.pop(dialogContext, v.trim()),
            ),
          ),
        ],
      ),
    );
    if (result != null) {
      await widget.controller.setFolder(c.id, result.isEmpty ? null : result);
    }
    customController.dispose();
  }

  /// Conversation list shared by the narrow-screen drawer and the
  /// wide-screen permanent side panel.
  Widget _conversationPanel({required bool inDrawer}) {
    return SafeArea(
      child: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final convs = widget.controller.conversations;
          return ListView(
            children: [
              const ListTile(
                title: Text(
                  'Conversations',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              const Divider(),
              // Ordering: pinned first, then folder groups (alphabetical),
              // then unfiled — each sorted by recency from the store.
              ..._groupedConversationTiles(convs, inDrawer),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Notifications'),
                onTap: () {
                  if (inDrawer) Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const NotificationInboxScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.star_outline),
                title: const Text('Starred'),
                onTap: () {
                  if (inDrawer) Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          StarredScreen(controller: widget.controller),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.emoji_events_outlined),
                title: const Text('Achievements'),
                onTap: () {
                  if (inDrawer) Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AchievementsScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.favorite_outline),
                title: const Text('Wellbeing'),
                onTap: () {
                  if (inDrawer) Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const WellbeingScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Media'),
                onTap: () {
                  if (inDrawer) Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const MediaScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('Documents'),
                onTap: () {
                  if (inDrawer) Navigator.of(context).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const DocumentsScreen(),
                    ),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Tablets/foldables: permanent two-pane layout — conversation
        // list always visible, chat content width-capped for readable
        // line lengths. Phones keep the classic drawer.
        final wide = constraints.maxWidth >= 700;
        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !wide,
            title: AnimatedBuilder(
              animation: widget.controller,
              builder: (context, _) =>
                  Text(widget.controller.conversationTitle),
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.search),
                tooltip: 'Search conversations',
                onPressed: () async {
                  final id = await Navigator.of(context).push<String>(
                    MaterialPageRoute<String>(
                      builder: (_) => const SearchScreen(),
                    ),
                  );
                  if (id != null && id.isNotEmpty) {
                    await widget.controller.switchTo(id);
                  }
                },
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert),
                onSelected: (v) {
                  if (v == 'export_pdf') {
                    _exportPdf(context);
                  } else if (v == 'export') {
                    SharePlus.instance.share(
                      ShareParams(
                        text: widget.controller.transcript(),
                        subject: widget.controller.conversationTitle,
                      ),
                    );
                  } else if (v == 'copy') {
                    Clipboard.setData(
                      ClipboardData(text: widget.controller.transcript()),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Conversation copied')),
                    );
                  } else if (v == 'photos') {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MediaScreen(
                          conversationId: widget.controller.conversationId,
                        ),
                      ),
                    );
                  } else if (v == 'instructions') {
                    _editInstructions();
                  } else if (v == 'summarize') {
                    widget.controller.summarize();
                  } else if (v == 'learn') {
                    widget.controller.learnPreferences();
                  } else if (v == 'share_image') {
                    shareConversationAsImage(context, widget.controller);
                  } else if (v == 'audio_summary') {
                    _shareAudioSummary();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: 'export',
                    child: Text('Share as markdown'),
                  ),
                  PopupMenuItem(
                    value: 'export_pdf',
                    child: Text('Share as PDF'),
                  ),
                  PopupMenuItem(
                    value: 'share_image',
                    child: Text('Share as image'),
                  ),
                  PopupMenuItem(
                    value: 'audio_summary',
                    child: Text('Audio summary'),
                  ),
                  PopupMenuItem(value: 'copy', child: Text('Copy transcript')),
                  PopupMenuItem(
                    value: 'photos',
                    child: Text('Photos in this chat'),
                  ),
                  PopupMenuItem(
                    value: 'instructions',
                    child: Text('Chat instructions'),
                  ),
                  PopupMenuItem(
                    value: 'summarize',
                    child: Text('Summarize this chat'),
                  ),
                  PopupMenuItem(
                    value: 'learn',
                    child: Text('Learn preferences from this chat'),
                  ),
                ],
              ),
              IconButton(
                icon: Icon(
                  widget.speakReplies ? Icons.volume_up : Icons.volume_off,
                ),
                tooltip: widget.speakReplies ? 'Mute replies' : 'Speak replies',
                onPressed: () =>
                    widget.onToggleSpeak?.call(!widget.speakReplies),
              ),
              if (widget.onOpenSettings != null)
                IconButton(
                  icon: const Icon(Icons.settings_outlined),
                  tooltip: 'Settings',
                  onPressed: () => widget.onOpenSettings?.call(context),
                ),
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'New conversation',
                onPressed: () => _newConversationWithTemplates(context),
              ),
            ],
          ),
          drawer: wide
              ? null
              : Drawer(child: _conversationPanel(inDrawer: true)),
          body: Row(
            children: [
              if (wide) ...[
                SizedBox(
                  width: 300,
                  child: _conversationPanel(inDrawer: false),
                ),
                const VerticalDivider(width: 1),
              ],
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 840),
                    child: SafeArea(
                      child: AnimatedBuilder(
                        animation: widget.controller,
                        builder: (context, _) {
                          return Column(
                            children: [
                              if (widget.controller.downloadProgress != null)
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Downloading on-device model — ${widget.controller.downloadProgress}% (first use only)',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                      const SizedBox(height: 6),
                                      LinearProgressIndicator(
                                        value:
                                            widget
                                                .controller
                                                .downloadProgress! /
                                            100,
                                      ),
                                    ],
                                  ),
                                ),
                              ValueListenableBuilder<int?>(
                                valueListenable:
                                    ImageGenService.installProgress,
                                builder: (context, progress, _) =>
                                    progress == null
                                    ? const SizedBox.shrink()
                                    : Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    'Downloading image model — $progress% (first use only)',
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall,
                                                  ),
                                                ),
                                                TextButton(
                                                  onPressed:
                                                      ImageGenService.cancel,
                                                  child: const Text('Cancel'),
                                                ),
                                              ],
                                            ),
                                            LinearProgressIndicator(
                                              value: progress / 100,
                                            ),
                                          ],
                                        ),
                                      ),
                              ),
                              ValueListenableBuilder<bool>(
                                valueListenable: ImageGenService.busy,
                                builder: (context, busy, _) => !busy
                                    ? const SizedBox.shrink()
                                    : Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Row(
                                          children: [
                                            const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            const Expanded(
                                              child: Text('Generating image…'),
                                            ),
                                            TextButton(
                                              onPressed: ImageGenService.cancel,
                                              child: const Text('Cancel'),
                                            ),
                                          ],
                                        ),
                                      ),
                              ),
                              if (widget.controller.error != null)
                                MaterialBanner(
                                  content: Text(
                                    widget.controller.error!,
                                    maxLines: 6,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: widget.controller.dismissError,
                                      child: const Text('Dismiss'),
                                    ),
                                  ],
                                ),
                              Expanded(
                                child: widget.controller.messages.isEmpty
                                    ? Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.auto_awesome,
                                              size: 56,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary
                                                  .withValues(alpha: 0.6),
                                            ),
                                            const SizedBox(height: 12),
                                            const Text(
                                              'Ask anything — runs on-device.\n'
                                              'Private, offline, free.',
                                              textAlign: TextAlign.center,
                                            ),
                                          ],
                                        ),
                                      )
                                    : ListView.builder(
                                        controller: _scroll,
                                        padding: const EdgeInsets.all(12),
                                        itemCount:
                                            widget.controller.messages.length,
                                        itemBuilder: (context, i) =>
                                            _MessageBubble(
                                              widget.controller.messages[i],
                                              controller: widget.controller,
                                              isLastAssistant:
                                                  i ==
                                                      widget
                                                              .controller
                                                              .messages
                                                              .length -
                                                          1 &&
                                                  widget
                                                          .controller
                                                          .messages[i]
                                                          .role ==
                                                      MessageRole.assistant,
                                              onEdit: (text) {
                                                _input.text = text;
                                                _input.selection =
                                                    TextSelection.collapsed(
                                                      offset: text.length,
                                                    );
                                              },
                                            ),
                                      ),
                              ),
                              const _DiscoveryTip(),
                              _Composer(
                                controller: _input,
                                chatController: widget.controller,
                                enabled: !widget.controller.generating,
                                speakReplies: widget.speakReplies,
                                onSend: _send,
                                pendingImage: _pendingImage,
                                onPickImage: _showAttachSheet,
                                onClearImage: () =>
                                    setState(() => _pendingImage = null),
                                pendingAttachmentName: _pendingAttachmentName,
                                pendingAttachmentType: _pendingAttachmentType,
                                onClearAttachment: () => setState(() {
                                  _pendingAttachmentPath = null;
                                  _pendingAttachmentName = null;
                                  _pendingAttachmentType = null;
                                }),
                                onShowHistory: _showPromptHistory,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble(
    this.message, {
    this.controller,
    this.isLastAssistant = false,
    this.onEdit,
  });

  final ChatMessage message;
  final ChatController? controller;
  final bool isLastAssistant;

  /// Receives the text when the user picks "edit and resend".
  final ValueChanged<String>? onEdit;

  void _showActions(BuildContext context) {
    final c = controller;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('Copy'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: message.text));
                Navigator.pop(sheetContext);
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Share'),
              onTap: () {
                SharePlus.instance.share(ShareParams(text: message.text));
                Navigator.pop(sheetContext);
              },
            ),
            if (c != null)
              ListTile(
                leading: Icon(
                  message.starred ? Icons.star : Icons.star_outline,
                ),
                title: Text(message.starred ? 'Unstar' : 'Star'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  c.toggleStar(message.id);
                },
              ),
            if (c != null && message.text.trim().isNotEmpty)
              ListTile(
                leading: const Icon(Icons.translate),
                title: const Text('Translate'),
                subtitle: const Text('On-device — foreign text to English'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  c.translateMessage(message.text);
                },
              ),
            if (message.role == MessageRole.user && c != null)
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit and resend'),
                subtitle: const Text('Replies after this point are removed'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  final text = await c.editFrom(message.id);
                  if (text != null) onEdit?.call(text);
                },
              ),
            if (message.role == MessageRole.user && c != null)
              ListTile(
                leading: const Icon(Icons.fork_right),
                title: const Text('Fork from here'),
                subtitle: const Text(
                  'Branch into a new conversation — the original is kept',
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  c.forkFrom(message.id);
                },
              ),
            if (message.role == MessageRole.assistant &&
                isLastAssistant &&
                c != null)
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('Regenerate'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  c.regenerate();
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == MessageRole.user;
    final colors = Theme.of(context).colorScheme;
    // Entrance animation: fade + slight rise. The tween is constant, so
    // streaming rebuilds never restart it — only the first build animates.
    final bubble = TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: child,
        ),
      ),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.8,
        ),
        decoration: BoxDecoration(
          color: isUser
              ? colors.primaryContainer
              : colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message.imagePath != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    File(message.imagePath!),
                    height: 160,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            if (message.attachmentType == 'voice' &&
                message.attachmentPath != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _VoiceNotePlayer(path: message.attachmentPath!),
              ),
            if (message.attachmentType == 'file')
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.description_outlined, size: 18),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        message.attachmentName ?? 'file',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            if (!isUser && !message.isStreaming && message.text.isNotEmpty)
              MarkdownBody(
                data: message.text,
                styleSheet: MarkdownStyleSheet(
                  code: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    backgroundColor: colors.surface,
                  ),
                  codeblockDecoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              )
            else
              Text(
                message.isStreaming && message.text.isEmpty
                    ? '…'
                    : message.text,
              ),
            if (!isUser && message.sources.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Sources: ${message.sources.join(', ')}',
                  style: TextStyle(
                    fontSize: 11,
                    fontStyle: FontStyle.italic,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (isUser || message.isStreaming || message.text.isEmpty) {
      return Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onLongPress: () => _showActions(context),
          child: bubble,
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onTap: () => TtsService.instance.speak(message.text),
        onLongPress: () => _showActions(context),
        child: bubble,
      ),
    );
  }
}

class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    this.chatController,
    required this.enabled,
    required this.onSend,
    this.speakReplies = true,
    this.pendingImage,
    this.onPickImage,
    this.onClearImage,
    this.pendingAttachmentName,
    this.pendingAttachmentType,
    this.onClearAttachment,
    this.onShowHistory,
  });

  final TextEditingController controller;
  final ChatController? chatController;
  final bool enabled;
  final VoidCallback onSend;
  final bool speakReplies;
  final XFile? pendingImage;
  final VoidCallback? onPickImage;
  final VoidCallback? onClearImage;
  final String? pendingAttachmentName;
  final String? pendingAttachmentType;
  final VoidCallback? onClearAttachment;
  final VoidCallback? onShowHistory;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final _speech = SpeechToText();
  bool _listening = false;
  bool _speechAvailable = false;
  bool _wakeWordRequired = false;
  String _assistantName = 'Nova';
  List<String> _quickReplies = [];

  // Always-on wake word: while voice mode is off and the chat screen is
  // visible, the sherpa keyword spotter owns the mic listening for
  // "hey nova". On detection it hands the mic to voice mode.
  final _kwsRecorder = AudioRecorder();
  StreamSubscription<Uint8List>? _kwsStream;
  bool _kwsActive = false;
  bool _kwsEnabled = false;

  static const wakeWordPrefKey = 'voice_wake_word';

  @override
  void initState() {
    super.initState();
    widget.chatController?.voiceAutostartHandler = _toggleListening;
    if (widget.chatController?.voiceAutostartPending ?? false) {
      widget.chatController?.voiceAutostartPending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _toggleListening());
    }
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(
        () => _wakeWordRequired = prefs.getBool(wakeWordPrefKey) ?? false,
      );
      final rawName = (prefs.getString('nova_assistant_name') ?? '').trim();
      if (rawName.isNotEmpty) {
        setState(() => _assistantName = rawName);
      }
    });
    QuickReplies.all().then((items) {
      if (!mounted) return;
      setState(() => _quickReplies = items);
    });
    _initWakeWord();
  }

  Future<void> _initWakeWord() async {
    _kwsEnabled = await WakeWordService.enabled();
    if (!_kwsEnabled) return;
    if (!await WakeWordService.instance.modelReady()) return;
    _startWakeWordListener();
  }

  Future<void> _startWakeWordListener() async {
    if (_kwsActive || _voiceMode || !mounted) return;
    if (!await WakeWordService.instance.init()) return;
    BackgroundWakeListener.instance.foregroundListenerActive = true;
    try {
      if (!await _kwsRecorder.hasPermission()) return;
      final stream = await _kwsRecorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );
      _kwsActive = true;
      WakeWordService.instance.reset();
      _kwsStream = stream.listen((bytes) {
        // PCM16 little-endian → float samples
        final n = bytes.length ~/ 2;
        final samples = List<double>.filled(n, 0);
        for (var i = 0; i < n; i++) {
          final v = bytes[i * 2] | (bytes[i * 2 + 1] << 8);
          final signed = v >= 32768 ? v - 65536 : v;
          samples[i] = signed / 32768.0;
        }
        final hit = WakeWordService.instance.acceptSamples(samples);
        if (hit != null) _onWakeWordDetected();
      });
    } catch (_) {
      _kwsActive = false;
    }
  }

  Future<void> _stopWakeWordListener() async {
    BackgroundWakeListener.instance.foregroundListenerActive = false;
    _kwsActive = false;
    try {
      await _kwsStream?.cancel();
      await _kwsRecorder.stop();
    } catch (_) {}
    _kwsStream = null;
  }

  Future<void> _onWakeWordDetected() async {
    // Hand the mic from the spotter to the speech recognizer.
    await _stopWakeWordListener();
    if (!mounted || _voiceMode) return;
    // Detection with the screen off / app backgrounded: relaunch the UI
    // with the voice autostart flag instead of starting voice mode
    // invisibly — the autostart pipeline fires when the activity resumes.
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != AppLifecycleState.resumed) {
      const MethodChannel('nova/wakeservice')
          .invokeMethod<void>('bringToFrontVoice')
          .catchError((_) {});
      return;
    }
    setState(() {}); // show the voice chip waking
    await _toggleListening();
  }

  /// Continuous voice mode: once started, each finished utterance sends
  /// itself, the reply is spoken, and the microphone re-opens when the
  /// reply finishes — hands-free back-and-forth until the mic is tapped
  /// again. When replies are muted, the mic re-opens as soon as the reply
  /// finishes generating instead.
  bool _voiceMode = false;
  bool _awaitingReply = false;

  void _onReplySpoken() {
    _awaitingReply = false;
    if (_voiceMode && mounted && !_listening) _startListening();
  }

  /// Offline voice control: exact-phrase commands are executed locally
  /// instead of being sent to the model. Matched phrases never reach
  /// the conversation — Nova confirms with a short spoken line.
  bool _handleVoiceCommand(String words) {
    final lower = words.toLowerCase().replaceAll(RegExp(r'[.!?,]+$'), '');
    String? confirm;
    if (lower == 'new conversation' || lower == 'new chat' || lower == 'start a new chat') {
      widget.chatController?.newConversation();
      confirm = 'New conversation.';
    } else if (lower == 'stop listening' || lower == 'stop voice mode' || lower == 'go to sleep') {
      confirm = 'Stopping voice mode.';
      TtsService.instance.speak(confirm);
      _toggleListening();
      return true;
    } else if (lower == 'open notifications' || lower == 'show notifications' || lower == 'notification inbox') {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const NotificationInboxScreen()),
      );
      confirm = 'Here are your notifications.';
    } else if (lower == 'open starred' || lower == 'show starred' || lower == 'starred messages') {
      final c = widget.chatController;
      if (c != null) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => StarredScreen(controller: c)),
        );
        confirm = 'Your starred messages.';
      }
    } else if (lower == 'open media' || lower == 'show media' || lower == 'photo gallery') {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const MediaScreen()),
      );
      confirm = 'Your media gallery.';
    }
    if (confirm == null) return false;
    TtsService.instance.speak(confirm);
    // Commands end the listen cycle — reopen once the confirmation
    // is spoken, same as after a reply.
    _awaitingReply = true;
    return true;
  }

  Future<void> _toggleListening() async {
    if (_voiceMode) {
      _voiceMode = false;
      _awaitingReply = false;
      TtsService.instance.removeCompletionListener(_onReplySpoken);
      await _speech.stop();
      setState(() => _listening = false);
      if (_kwsEnabled) _startWakeWordListener();
      return;
    }
    await _stopWakeWordListener();
    _speechAvailable = await _speech.initialize();
    if (!_speechAvailable) return;
    _voiceMode = true;
    TtsService.instance.addCompletionListener(_onReplySpoken);
    _startListening();
  }

  Future<void> _startListening() async {
    if (!_voiceMode || !mounted) return;
    setState(() => _listening = true);
    _speech.statusListener = (status) {
      // Silence without speech ends the session's recognizer; reopen it
      // unless we are waiting for Nova's reply.
      if (status == 'notListening' && _voiceMode && !_awaitingReply) {
        _listening = false;
        _startListening();
      }
    };
    await _speech.listen(
      onResult: (result) {
        if (result.recognizedWords.isNotEmpty) {
          widget.controller.text = result.recognizedWords;
          widget.controller.selection = TextSelection.collapsed(
            offset: widget.controller.text.length,
          );
        }
        if (result.finalResult) {
          _listening = false;
          var words = result.recognizedWords.trim();
          if (_wakeWordRequired && words.isNotEmpty) {
            // Poor-man's wake word through the same recognizer: only
            // utterances addressed to the assistant become messages;
            // everything else is ignored and the mic stays open.
            final lower = words.toLowerCase();
            final name = _assistantName.toLowerCase();
            final addressed =
                RegExp('^(hey|ok|okay)?\\s*$name\\b')
                    .firstMatch(lower);
            if (addressed == null) words = '';
            if (addressed != null) {
              words = words.substring(addressed.end).trim();
              if (words.startsWith(',')) words = words.substring(1).trim();
              widget.controller.text = words;
              widget.controller.selection = TextSelection.collapsed(
                offset: words.length,
              );
            }
          }
          if (words.isNotEmpty && _handleVoiceCommand(words)) {
            words = '';
            widget.controller.text = '';
          }
          if (words.isNotEmpty) {
            _awaitingReply = true;
            widget.onSend();
            // Muted replies never fire the TTS completion handler — reopen
            // the mic when generation ends instead (enabled flips true).
            if (!widget.speakReplies) {
              _awaitingReply = false;
              Future.delayed(const Duration(seconds: 1), () {
                if (_voiceMode && mounted && !_listening) _startListening();
              });
            }
          }
        }
      },
    );
  }

  @override
  void dispose() {
    if (widget.chatController?.voiceAutostartHandler == _toggleListening) {
      widget.chatController?.voiceAutostartHandler = null;
    }
    _voiceMode = false;
    TtsService.instance.removeCompletionListener(_onReplySpoken);
    _speech.stop();
    _stopWakeWordListener();
    _kwsRecorder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.pendingImage;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        children: [
          if (!_voiceMode && _kwsActive)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Icon(Icons.hearing, size: 14, color: Colors.teal.shade700),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Say "hey $_assistantName" to start talking',
                      style: TextStyle(fontSize: 12, color: Colors.teal.shade700),
                    ),
                  ),
                ],
              ),
            ),
          if (_voiceMode)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () async {
                        // Barge-in: interrupt the spoken reply and reopen
                        // the mic immediately.
                        if (_awaitingReply) {
                          await TtsService.instance.stop();
                          _awaitingReply = false;
                          if (!_listening) _startListening();
                        }
                      },
                      child: Chip(
                        avatar: Icon(
                          _listening
                              ? Icons.mic
                              : _awaitingReply
                              ? Icons.volume_up
                              : Icons.more_horiz,
                          size: 18,
                        ),
                        label: Text(
                          _listening
                              ? 'Listening…'
                              : _awaitingReply
                              ? 'Nova is speaking — tap to interrupt'
                              : 'Voice mode on',
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Stop voice mode',
                    onPressed: _toggleListening,
                  ),
                ],
              ),
            ),
          if (image != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(
                        File(image.path),
                        height: 72,
                        width: 72,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: GestureDetector(
                        onTap: widget.onClearImage,
                        child: const Icon(Icons.cancel, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (widget.pendingAttachmentName != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Chip(
                  avatar: Icon(
                    widget.pendingAttachmentType == 'voice'
                        ? Icons.mic
                        : Icons.description_outlined,
                    size: 18,
                  ),
                  label: Text(
                    widget.pendingAttachmentName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onDeleted: widget.onClearAttachment,
                ),
              ),
            ),
          if (_quickReplies.isNotEmpty && widget.enabled)
            Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    for (final q in _quickReplies)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          label: Text(
                            q.length > 28 ? '${q.substring(0, 28)}…' : q,
                          ),
                          onPressed: () {
                            widget.controller.text = q;
                            widget.onSend();
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Row(
            children: [
              IconButton(
                onPressed: widget.enabled ? widget.onShowHistory : null,
                icon: const Icon(Icons.history),
                tooltip: 'Recent prompts',
              ),
              IconButton(
                onPressed: widget.enabled ? widget.onPickImage : null,
                icon: const Icon(Icons.add_circle_outline),
                tooltip: 'Attach',
              ),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  enabled: widget.enabled,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => widget.onSend(),
                  decoration: InputDecoration(
                    hintText: _listening ? 'Listening…' : 'Message',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: widget.enabled ? _toggleListening : null,
                icon: Icon(
                  _voiceMode
                      ? (_listening ? Icons.mic : Icons.more_horiz)
                      : Icons.mic_none,
                ),
                color: _voiceMode
                    ? (_listening
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.primary)
                    : null,
                tooltip: _voiceMode
                    ? 'Stop voice conversation'
                    : 'Start voice conversation',
              ),
              IconButton.filled(
                onPressed: widget.enabled ? widget.onSend : null,
                icon: const Icon(Icons.send),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Inline voice-note playback: play/pause with a progress-free simple
/// control. audioplayers handles the platform player; the file is local.
class _VoiceNotePlayer extends StatefulWidget {
  const _VoiceNotePlayer({required this.path});

  final String path;

  @override
  State<_VoiceNotePlayer> createState() => _VoiceNotePlayerState();
}

class _VoiceNotePlayerState extends State<_VoiceNotePlayer> {
  final _player = AudioPlayer();
  bool _playing = false;

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_playing) {
      await _player.pause();
      setState(() => _playing = false);
    } else {
      await _player.play(DeviceFileSource(widget.path));
      setState(() => _playing = true);
      _player.onPlayerComplete.first.then((_) {
        if (mounted) setState(() => _playing = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(_playing ? Icons.pause_circle : Icons.play_circle),
          iconSize: 32,
          onPressed: _toggle,
        ),
        const Text('Voice note', style: TextStyle(fontSize: 13)),
      ],
    );
  }
}


/// Feature discovery coach marks: one dismissible tip per app run for the
/// first several runs, rotating through the features users usually miss.
/// Stored as a counter — no per-tip bookkeeping needed since they rotate.
class _DiscoveryTip extends StatefulWidget {
  const _DiscoveryTip();

  @override
  State<_DiscoveryTip> createState() => _DiscoveryTipState();
}

class _DiscoveryTipState extends State<_DiscoveryTip> {
  static const _tips = [
    'Tip: long-press any message to star, translate, fork or copy it.',
    'Tip: tap + to attach photos, documents, voice notes or scan a barcode.',
    'Tip: the drawer holds your chat history, memory, wellbeing and media.',
    'Tip: long-press Nova\'s home-screen icon for voice shortcuts.',
    'Tip: say "hey Nova" — turn on the wake word in Settings → Voice.',
    'Tip: ask Nova to create routines — "every morning at 8, tell me the weather".',
  ];
  static const _countKey = 'nova_discovery_tip_count';

  String? _tip;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      final count = prefs.getInt(_countKey) ?? 0;
      if (count >= _tips.length || !mounted) return;
      setState(() {
        _index = count;
        _tip = _tips[count];
      });
    });
  }

  Future<void> _dismiss() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_countKey, _index + 1);
    if (mounted) setState(() => _tip = null);
  }

  @override
  Widget build(BuildContext context) {
    final tip = _tip;
    if (tip == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              const Icon(Icons.lightbulb_outline, size: 16),
              const SizedBox(width: 8),
              Expanded(child: Text(tip, style: const TextStyle(fontSize: 12))),
              IconButton(
                icon: const Icon(Icons.close, size: 16),
                visualDensity: VisualDensity.compact,
                onPressed: _dismiss,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
