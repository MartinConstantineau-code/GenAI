import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/message.dart';

/// SQLite-backed conversation history. Everything stays on-device;
/// deleting a conversation removes its rows.
class HistoryStore {
  HistoryStore._();

  static const _messages = 'messages';
  static const _conversations = 'conversations';
  Database? _db;
  bool _unavailable = false;

  static final instance = HistoryStore._();

  /// Null when SQLite isn't available (tests, unsupported platforms) —
  /// history becomes a no-op rather than crashing the chat.
  Future<Database?> _open() async {
    if (_unavailable) return null;
    if (_db != null) return _db;
    try {
      return _db = await openDatabase(
        p.join(await getDatabasesPath(), 'chat_history.db'),
        version: 7,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE $_conversations('
            'id TEXT PRIMARY KEY, title TEXT, '
            'created_at INTEGER, updated_at INTEGER, '
            'pinned INTEGER DEFAULT 0, folder TEXT, instructions TEXT)',
          );
          await db.execute(
            'CREATE TABLE $_messages('
            'id TEXT PRIMARY KEY, conversation_id TEXT, role TEXT, text TEXT, '
            'created_at INTEGER, seq INTEGER, image_path TEXT, sources TEXT, '
            'starred INTEGER DEFAULT 0, attachment_path TEXT, '
            'attachment_name TEXT, attachment_type TEXT)',
          );
        },
        onUpgrade: (db, oldV, newV) async {
          if (oldV < 2) {
            await db.execute(
              'ALTER TABLE $_messages ADD COLUMN image_path TEXT',
            );
          }
          if (oldV < 3) {
            await db.execute(
              'CREATE TABLE $_conversations('
              'id TEXT PRIMARY KEY, title TEXT, '
              'created_at INTEGER, updated_at INTEGER)',
            );
            await db.execute(
              'ALTER TABLE $_messages ADD COLUMN conversation_id TEXT',
            );
            // Legacy rows all belong to one migrated conversation —
            // but only create it when there actually are any.
            final count =
                Sqflite.firstIntValue(
                  await db.rawQuery('SELECT COUNT(*) FROM $_messages'),
                ) ??
                0;
            if (count == 0) return;
            const legacyId = 'conv_legacy';
            final now = DateTime.now().millisecondsSinceEpoch;
            await db.insert(_conversations, {
              'id': legacyId,
              'title': 'Conversation',
              'created_at': now,
              'updated_at': now,
            });
            await db.update(_messages, {'conversation_id': legacyId});
          }
          if (oldV < 4) {
            await db.execute('ALTER TABLE $_messages ADD COLUMN sources TEXT');
          }
          if (oldV < 5) {
            await db.execute(
              'ALTER TABLE $_conversations ADD COLUMN pinned INTEGER DEFAULT 0',
            );
            await db.execute(
              'ALTER TABLE $_conversations ADD COLUMN folder TEXT',
            );
          }
          if (oldV < 6) {
            // Fresh installs of the v5 build created the conversations
            // table WITHOUT pinned/folder (onCreate lacked them), so the
            // columns can be missing at any version — add defensively.
            for (final col in [
              'ALTER TABLE $_conversations ADD COLUMN pinned INTEGER DEFAULT 0',
              'ALTER TABLE $_conversations ADD COLUMN folder TEXT',
            ]) {
              try {
                await db.execute(col);
              } catch (_) {} // column already present
            }
          }
          if (oldV < 7) {
            for (final col in [
              'ALTER TABLE $_messages ADD COLUMN starred INTEGER DEFAULT 0',
              'ALTER TABLE $_messages ADD COLUMN attachment_path TEXT',
              'ALTER TABLE $_messages ADD COLUMN attachment_name TEXT',
              'ALTER TABLE $_messages ADD COLUMN attachment_type TEXT',
              'ALTER TABLE $_conversations ADD COLUMN instructions TEXT',
            ]) {
              try {
                await db.execute(col);
              } catch (_) {} // column already present
            }
          }
        },
      );
    } catch (_) {
      _unavailable = true;
      return null;
    }
  }

  Future<List<ConversationMeta>> loadConversations() async {
    final db = await _open();
    if (db == null) return [];
    final rows = await db.query(
      _conversations,
      orderBy: 'pinned DESC, updated_at DESC',
    );
    return [
      for (final r in rows)
        ConversationMeta(
          id: r['id'] as String,
          title: r['title'] as String,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            r['updated_at'] as int,
          ),
          pinned: (r['pinned'] as int? ?? 0) == 1,
          folder: r['folder'] as String?,
          instructions: r['instructions'] as String?,
        ),
    ];
  }

  Future<void> upsertConversation(String id, String title) async {
    final db = await _open();
    if (db == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert(_conversations, {
      'id': id,
      'title': title,
      'created_at': now,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> touchConversation(String id) async {
    final db = await _open();
    if (db == null) return;
    await db.update(
      _conversations,
      {'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> renameConversation(String id, String title) async {
    final db = await _open();
    if (db == null) return;
    await db.update(
      _conversations,
      {'title': title},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setPinned(String id, bool pinned) async {
    final db = await _open();
    if (db == null) return;
    await db.update(
      _conversations,
      {'pinned': pinned ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> setFolder(String id, String? folder) async {
    final db = await _open();
    if (db == null) return;
    await db.update(
      _conversations,
      {'folder': folder},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteConversation(String id) async {
    final db = await _open();
    if (db == null) return;
    await db.delete(_messages, where: 'conversation_id = ?', whereArgs: [id]);
    await db.delete(_conversations, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<ChatMessage>> load(String conversationId) async {
    final db = await _open();
    if (db == null) return [];
    final rows = await db.query(
      _messages,
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'seq',
    );
    return [
      for (final r in rows)
        ChatMessage(
          id: r['id'] as String,
          role: MessageRole.values.byName(r['role'] as String),
          text: r['text'] as String,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            r['created_at'] as int,
          ),
          imagePath: r['image_path'] as String?,
          sources: (r['sources'] as String? ?? '')
              .split('\n')
              .where((s) => s.isNotEmpty)
              .toList(),
          starred: (r['starred'] as int? ?? 0) == 1,
          attachmentPath: r['attachment_path'] as String?,
          attachmentName: r['attachment_name'] as String?,
          attachmentType: r['attachment_type'] as String?,
        ),
    ];
  }

  Future<void> upsert(ChatMessage m, String conversationId, int seq) async {
    final db = await _open();
    if (db == null) return;
    await db.insert(_messages, {
      'id': m.id,
      'conversation_id': conversationId,
      'role': m.role.name,
      'text': m.text,
      'created_at': m.createdAt.millisecondsSinceEpoch,
      'seq': seq,
      'image_path': m.imagePath,
      'sources': m.sources.join('\n'),
      'starred': m.starred ? 1 : 0,
      'attachment_path': m.attachmentPath,
      'attachment_name': m.attachmentName,
      'attachment_type': m.attachmentType,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Case-insensitive substring search across every conversation's
  /// messages, newest first. LIKE escaping: the query is user input, so
  /// % and _ are neutralised.
  Future<List<SearchHit>> search(String query) async {
    final db = await _open();
    final q = query.trim();
    if (db == null || q.isEmpty) return [];
    final escaped = q
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    final rows = await db.rawQuery(
      'SELECT m.conversation_id, c.title, m.text, m.created_at '
      'FROM $_messages m LEFT JOIN $_conversations c '
      'ON c.id = m.conversation_id '
      "WHERE m.text LIKE ? ESCAPE '\\' "
      'ORDER BY m.created_at DESC LIMIT 50',
      ['%$escaped%'],
    );
    return [
      for (final r in rows)
        SearchHit(
          conversationId: (r['conversation_id'] ?? '').toString(),
          conversationTitle: (r['title'] ?? 'Conversation').toString().isEmpty
              ? 'Conversation'
              : (r['title'] ?? 'Conversation').toString(),
          snippet: (r['text'] ?? '').toString(),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            (r['created_at'] as num?)?.toInt() ?? 0,
          ),
        ),
    ];
  }

  /// Restore conversations from a Nova export file. Existing ids are
  /// kept (ignore conflict) so importing the same file twice is a no-op;
  /// image paths are dropped — the files don't travel with the JSON.
  /// Returns the number of newly imported conversations.
  Future<int> importAll(List<dynamic> conversations) async {
    final db = await _open();
    if (db == null) return 0;
    var imported = 0;
    final batch = db.batch();
    for (final c in conversations) {
      if (c is! Map) continue;
      final id = c['id']?.toString();
      if (id == null || id.isEmpty) continue;
      final existing = Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM $_conversations WHERE id = ?', [
          id,
        ]),
      );
      if ((existing ?? 0) > 0) continue;
      imported++;
      final now = DateTime.now().millisecondsSinceEpoch;
      batch.insert(_conversations, {
        'id': id,
        'title': c['title']?.toString() ?? 'Imported conversation',
        'created_at': (c['created_at'] as num?)?.toInt() ?? now,
        'updated_at': (c['updated_at'] as num?)?.toInt() ?? now,
      });
      final msgs = c['messages'];
      if (msgs is List) {
        var seq = 0;
        for (final m in msgs) {
          if (m is! Map) continue;
          batch.insert(_messages, {
            'id': '${id}_imp${seq}_$now',
            'conversation_id': id,
            'role': m['role']?.toString() == 'assistant' ? 'assistant' : 'user',
            'text': m['text']?.toString() ?? '',
            'created_at':
                (m['created_at'] as num?)?.toInt() ??
                now + seq, // keep order stable
            'seq': seq,
            'image_path': null,
            'sources': m['sources']?.toString() ?? '',
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          seq++;
        }
      }
    }
    await batch.commit(noResult: true);
    return imported;
  }

  /// Every conversation with all of its messages, as plain JSON-able
  /// maps — the full-history export.
  Future<List<Map<String, dynamic>>> exportAll() async {
    final db = await _open();
    if (db == null) return [];
    final convos = await db.query(_conversations, orderBy: 'updated_at DESC');
    return [
      for (final c in convos)
        {
          'id': c['id'],
          'title': c['title'],
          'created_at': c['created_at'],
          'updated_at': c['updated_at'],
          'messages': [
            for (final m in await db.query(
              _messages,
              where: 'conversation_id = ?',
              whereArgs: [c['id']],
              orderBy: 'seq',
            ))
              {
                'role': m['role'],
                'text': m['text'],
                'created_at': m['created_at'],
                'image_path': m['image_path'],
                'sources': m['sources'],
              },
          ],
        },
    ];
  }

  Future<void> delete(String id) async {
    final db = await _open();
    if (db == null) return;
    await db.delete(_messages, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setStarred(String messageId, bool starred) async {
    final db = await _open();
    if (db == null) return;
    await db.update(
      _messages,
      {'starred': starred ? 1 : 0},
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  /// All starred messages across conversations, newest first.
  Future<List<StarredHit>> loadStarred() async {
    final db = await _open();
    if (db == null) return [];
    final rows = await db.rawQuery(
      'SELECT m.id, m.conversation_id, c.title, m.role, m.text, m.created_at '
      'FROM $_messages m LEFT JOIN $_conversations c '
      'ON c.id = m.conversation_id '
      'WHERE m.starred = 1 ORDER BY m.created_at DESC LIMIT 200',
    );
    return [
      for (final r in rows)
        StarredHit(
          messageId: (r['id'] ?? '').toString(),
          conversationId: (r['conversation_id'] ?? '').toString(),
          conversationTitle: (r['title'] ?? 'Conversation').toString(),
          role: (r['role'] ?? '').toString(),
          text: (r['text'] ?? '').toString(),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            (r['created_at'] as num?)?.toInt() ?? 0,
          ),
        ),
    ];
  }

  Future<void> setInstructions(String conversationId, String? text) async {
    final db = await _open();
    if (db == null) return;
    await db.update(
      _conversations,
      {'instructions': text},
      where: 'id = ?',
      whereArgs: [conversationId],
    );
  }

  Future<String?> instructionsFor(String conversationId) async {
    final db = await _open();
    if (db == null) return null;
    final rows = await db.query(
      _conversations,
      columns: ['instructions'],
      where: 'id = ?',
      whereArgs: [conversationId],
    );
    if (rows.isEmpty) return null;
    return rows.first['instructions'] as String?;
  }
}

/// One starred message with its conversation context.
class StarredHit {
  StarredHit({
    required this.messageId,
    required this.conversationId,
    required this.conversationTitle,
    required this.role,
    required this.text,
    required this.createdAt,
  });

  final String messageId;
  final String conversationId;
  final String conversationTitle;
  final String role;
  final String text;
  final DateTime createdAt;
}

/// One search hit: which conversation, and the matching message snippet.
class SearchHit {
  SearchHit({
    required this.conversationId,
    required this.conversationTitle,
    required this.snippet,
    required this.createdAt,
  });

  final String conversationId;
  final String conversationTitle;
  final String snippet;
  final DateTime createdAt;
}

class ConversationMeta {
  ConversationMeta({
    required this.id,
    required this.title,
    required this.updatedAt,
    this.pinned = false,
    this.folder,
    this.instructions,
  });

  final String id;
  final String title;
  final DateTime updatedAt;
  final bool pinned;
  final String? folder;

  /// Per-conversation custom instructions injected into every prompt.
  final String? instructions;
}
