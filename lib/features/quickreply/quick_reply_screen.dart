import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../chat/chat_controller.dart';
import '../models/message.dart';
import '../settings/settings_controller.dart';

/// Compact floating chat surface for the home-screen widget's reply bar:
/// the last few messages of the active conversation plus a composer.
/// Runs in the translucent QuickReplyActivity, so it floats over the
/// launcher instead of opening the full app. The host activity finishes
/// when the user taps outside or presses the close button.
class QuickReplyScreen extends StatefulWidget {
  const QuickReplyScreen({super.key, required this.settings});

  final SettingsController settings;

  @override
  State<QuickReplyScreen> createState() => _QuickReplyScreenState();
}

class _QuickReplyScreenState extends State<QuickReplyScreen> {
  late final ChatController _chat;
  final _input = TextEditingController();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _chat = ChatController(widget.settings.buildService());
    _chat.loadHistory().then((_) {
      if (mounted) setState(() => _ready = true);
    });
    _chat.addListener(() {
      if (mounted) setState(() {});
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _chat.generating) return;
    _input.clear();
    await _chat.send(text);
  }

  @override
  Widget build(BuildContext context) {
    final messages = _chat.messages.where((m) => m.text.isNotEmpty).toList();
    final visible = messages.length > 6
        ? messages.sublist(messages.length - 6)
        : messages;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 60),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(blurRadius: 24, color: Colors.black26),
            ],
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 4, 0),
                child: Row(
                  children: [
                    const Icon(Icons.auto_awesome, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _chat.conversationTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => SystemNavigator.pop(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: !_ready
                    ? const Center(child: CircularProgressIndicator())
                    : visible.isEmpty
                        ? const Center(child: Text('Say something to Nova'))
                        : ListView.builder(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            itemCount: visible.length,
                            itemBuilder: (_, i) {
                              final m = visible[i];
                              final mine =
                                  m.role == MessageRole.user;
                              return Align(
                                alignment: mine
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 3,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  constraints: const BoxConstraints(
                                    maxWidth: 280,
                                  ),
                                  decoration: BoxDecoration(
                                    color: mine
                                        ? const Color(0xFF00695C)
                                        : const Color(0xFFE0F2F1),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    m.text,
                                    maxLines: 8,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: mine
                                          ? Colors.white
                                          : Colors.black87,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        autofocus: true,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: 'Reply to Nova…',
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: _chat.generating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send, color: Color(0xFF00695C)),
                      onPressed: _send,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
