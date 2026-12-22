enum MessageRole { user, assistant, system }

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
    this.isStreaming = false,
    this.imagePath,
    this.sources = const [],
    this.starred = false,
    this.attachmentPath,
    this.attachmentName,
    this.attachmentType,
  });

  final String id;
  final MessageRole role;
  final String text;
  final DateTime createdAt;
  final bool isStreaming;
  final String? imagePath;

  /// Document names whose excerpts informed this answer (RAG citations).
  final List<String> sources;

  final bool starred;

  /// Non-image attachments: voice notes (attachmentType 'voice') and
  /// text files ('file'). Path is on-device; name is the display label.
  final String? attachmentPath;
  final String? attachmentName;
  final String? attachmentType;

  static const _unset = Object();

  ChatMessage copyWith({
    String? text,
    bool? isStreaming,
    List<String>? sources,
    Object? imagePath = _unset,
    bool? starred,
  }) =>
      ChatMessage(
        id: id,
        role: role,
        text: text ?? this.text,
        createdAt: createdAt,
        isStreaming: isStreaming ?? this.isStreaming,
        imagePath:
            imagePath == _unset ? this.imagePath : imagePath as String?,
        sources: sources ?? this.sources,
        starred: starred ?? this.starred,
        attachmentPath: attachmentPath,
        attachmentName: attachmentName,
        attachmentType: attachmentType,
      );
}
