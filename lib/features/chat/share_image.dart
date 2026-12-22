import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'chat_controller.dart';
import '../models/message.dart';

/// Renders the last messages of a conversation into a shareable image
/// card (offscreen overlay → RepaintBoundary capture → PNG).
Future<void> shareConversationAsImage(
  BuildContext context,
  ChatController controller,
) async {
  final title = controller.conversationTitle;
  final messages = controller.messages
      .where((m) => m.text.trim().isNotEmpty && !m.isStreaming)
      .toList()
      .reversed
      .take(12)
      .toList()
      .reversed
      .toList();
  if (messages.isEmpty) return;

  final key = GlobalKey();
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -2000,
      top: 0,
      child: RepaintBoundary(
        key: key,
        child: Material(
          color: const Color(0xFF0F1B19),
          child: Container(
            width: 480,
            padding: const EdgeInsets.all(24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF0F1B19), Color(0xFF14332E)],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.auto_awesome,
                        color: Color(0xFF80CBC4), size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                for (final m in messages)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 4,
                          height: 18,
                          margin: const EdgeInsets.only(top: 2, right: 8),
                          decoration: BoxDecoration(
                            color: m.role == MessageRole.user
                                ? const Color(0xFF80CBC4)
                                : const Color(0xFF546E7A),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            m.text.length > 280
                                ? '${m.text.substring(0, 280)}…'
                                : m.text,
                            style: TextStyle(
                              color: m.role == MessageRole.user
                                  ? Colors.white
                                  : const Color(0xFFCFD8DC),
                              fontSize: 14,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                const Text(
                  'Shared from Nova — private on-device AI',
                  style: TextStyle(color: Color(0xFF78909C), fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  try {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final boundary =
        key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/nova_share.png');
    await file.writeAsBytes(bytes.buffer.asUint8List());
    await Share.shareXFiles([XFile(file.path)], text: title);
  } finally {
    entry.remove();
  }
}
