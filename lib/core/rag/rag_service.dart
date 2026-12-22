import 'dart:convert';
import 'dart:io';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_rag/flutter_edge_ai_rag.dart';
import 'package:flutter_edge_ai_sqlite/flutter_edge_ai_sqlite.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sqflite/sqflite.dart';
import 'package:archive/archive.dart';

/// On-device retrieval-augmented generation: imported documents are chunked,
/// embedded with a local GGUF embedding model (llama.cpp — free, token-free,
/// offline) and stored in a sqlite vector index. At chat time the relevant
/// chunks are retrieved and injected into the prompt as context.
class RagService {
  RagService._();

  static final instance = RagService._();

  /// Token-free embedding model — same file llama.cpp runs everywhere.
  static const embedderUrl =
      'https://huggingface.co/ggml-org/embeddinggemma-2-GGUF/resolve/main/embeddinggemma-2-Q8_0.gguf';

  static const _chunkSize = 1200; // characters, ~300 tokens
  static const _chunkOverlap = 200;

  RagIndex? _index;
  bool _embedderReady = false;

  bool get isReady => _embedderReady && _index != null;

  /// Download/load the embedding model and open the vector store.
  /// No-op in tests where sqlite isn't available.
  Future<void> initialize({void Function(int progress)? onProgress}) async {
    if (isReady) return;
    try {
      await getDatabasesPath();
    } catch (_) {
      return; // test environment — degrade to no-RAG rather than crash chat
    }

    if (!_embedderReady) {
      var builder =
          FlutterEdgeAi.installEmbedder().modelFromNetwork(embedderUrl);
      if (onProgress != null) {
        builder = builder.withProgress(onProgress);
      }
      await builder.install();
      // Resolving the embedder once here loads the model, so the first
      // document import doesn't stall unpredictably.
      await FlutterEdgeAi.getActiveEmbedder();
      _embedderReady = true;
    }

    if (_index == null) {
      final rag = FlutterEdgeAiRag(
        providers: [const SqliteVectorStoreProvider()],
      );
      final location = p.join(
        (await getApplicationDocumentsDirectory()).path,
        'nova_rag.db',
      );
      _index = await rag.open(
        spec: VectorStoreSpec(
          providerId: 'sqlite',
          location: location,
          filterSchema: FilterSchema(
            fields: [FilterField(name: 'doc', type: FilterFieldType.string)],
          ),
        ),
        embedder:
            FlutterEdgeAiActiveEmbedder.forActiveModel(namespace: 'nova'),
      );
    }
  }

  /// Startup path: only initialize when a vector index already exists,
  /// i.e. the embedding model was downloaded before. Never triggers the
  /// one-time download silently — errors are swallowed since retrieval
  /// must never block chat.
  Future<void> initializeIfIndexed() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      if (!File(p.join(dir.path, 'nova_rag.db')).existsSync()) return;
      await initialize();
    } catch (_) {}
  }

  /// Extract text from PDF, docx, epub, markdown or plain-text files.
  Future<String> extractText(String path) async {
    final lower = path.toLowerCase();
    if (lower.endsWith('.docx')) return _extractDocx(path);
    if (lower.endsWith('.epub')) return _extractEpub(path);
    if (lower.endsWith('.pdf')) {
      final doc = await PdfDocument.openFile(path);
      try {
        final buf = StringBuffer();
        for (final page in doc.pages) {
          final text = await page.loadText();
          buf.writeln(text?.fullText ?? '');
        }
        return buf.toString();
      } finally {
        await doc.dispose();
      }
    }
    return File(path).readAsString();
  }

  /// docx is a zip of XML; the body text lives in word/document.xml runs.
  static String _extractDocx(String path) {
    final zip = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
    final entry = zip.files.firstWhere(
      (f) => f.name == 'word/document.xml',
      orElse: () => throw const FormatException('not a docx'),
    );
    final xml = utf8.decode(entry.content as List<int>, allowMalformed: true);
    return _xmlText(xml);
  }

  /// epub is a zip of XHTML chapters; concatenate their text in order.
  static String _extractEpub(String path) {
    final zip = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
    final buf = StringBuffer();
    final chapters = zip.files
        .where((f) =>
            f.isFile &&
            (f.name.endsWith('.xhtml') ||
                f.name.endsWith('.html') ||
                f.name.endsWith('.htm')))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    for (final chapter in chapters) {
      buf.writeln(
        _xmlText(utf8.decode(chapter.content as List<int>, allowMalformed: true)),
      );
    }
    return buf.toString();
  }

  static String _xmlText(String xml) => xml
      .replaceAll(RegExp(r'<w:p[ >]'), '\n<w:p ') // docx paragraph breaks
      .replaceAll(RegExp(r'<br[^>]*>'), '\n')
      .replaceAll(RegExp(r'</p>'), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'\n\s*\n+'), '\n\n');

  static List<String> chunk(String text) {
    final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return [];
    final chunks = <String>[];
    var start = 0;
    while (start < normalized.length) {
      final end = (start + _chunkSize).clamp(0, normalized.length);
      chunks.add(normalized.substring(start, end));
      if (end == normalized.length) break;
      start = end - _chunkOverlap;
    }
    return chunks;
  }

  /// Index a document file. Returns the number of chunks stored.
  /// PDFs chunk per page so citations can name the exact page; other
  /// formats chunk linearly through the text.
  Future<int> importDocument(String path) async {
    final index = _index;
    if (index == null) throw StateError('RAG not initialized');
    final name = p.basename(path);
    var count = 0;
    if (path.toLowerCase().endsWith('.pdf')) {
      count = await _importPdfPages(index, path, name);
    } else {
      final chunks = chunk(await extractText(path));
      for (var i = 0; i < chunks.length; i++) {
        await index.add(
          id: '$name#$i',
          document: EmbeddingInput.text(chunks[i]),
          metadata: jsonEncode({'doc': name, 'chunk': i}),
        );
      }
      count = chunks.length;
    }
    await index.flush();
    return count;
  }

  Future<int> _importPdfPages(dynamic index, String path, String name) async {
    final doc = await PdfDocument.openFile(path);
    var count = 0;
    try {
      var pageNo = 0;
      for (final page in doc.pages) {
        pageNo++;
        final text = await page.loadText();
        final chunks = chunk(text?.fullText ?? '');
        for (var i = 0; i < chunks.length; i++) {
          await index.add(
            id: '$name#p$pageNo.$i',
            document: EmbeddingInput.text(chunks[i]),
            metadata: jsonEncode({'doc': name, 'chunk': i, 'page': pageNo}),
          );
          count++;
        }
      }
    } finally {
      await doc.dispose();
    }
    return count;
  }

  /// Index one chat exchange as a pseudo-document chunk so retrieval
  /// covers everything you ever discussed — not just imported files.
  /// Ids are deterministic per message, so re-indexing an exchange
  /// replaces rather than duplicates.
  static const chatDocName = 'past conversations';

  Future<void> indexChatExchange(
    String messageId,
    String userText,
    String assistantText,
  ) async {
    final index = _index;
    if (index == null) return;
    final content = 'User: $userText\nAssistant: $assistantText';
    if (content.length < 40) return; // nothing worth retrieving
    final trimmed = content.length > _chunkSize
        ? content.substring(0, _chunkSize)
        : content;
    try {
      await index.add(
        id: 'chatlog#$messageId',
        document: EmbeddingInput.text(trimmed),
        metadata: jsonEncode({'doc': chatDocName, 'chunk': 0}),
      );
      await index.flush();
    } catch (_) {}
  }

  /// The distinct document names currently indexed.
  Future<List<String>> listDocuments() async {
    final index = _index;
    if (index == null) return [];
    final hits = await index.search(
      query: EmbeddingInput.text('document'),
      topK: 200,
    );
    final docs = <String>{};
    for (final h in hits) {
      try {
        final meta = jsonDecode(h.metadata ?? '{}') as Map<String, dynamic>;
        final doc = meta['doc'];
        if (doc is String) docs.add(doc);
      } catch (_) {}
    }
    return docs.toList()..sort();
  }

  Future<void> deleteDocument(String name) async {
    final index = _index;
    if (index == null) return;
    await index.removeWhere(
      Filter(must: [FieldEquals(key: 'doc', value: name)]),
    );
    await index.flush();
  }

  /// Retrieve the most relevant chunks for a user query, with source
  /// document names for citation.
  Future<List<RagHit>> retrieve(String query, {int topK = 3}) async {
    final index = _index;
    if (index == null) return [];
    try {
      final hits = await index.search(
        query: EmbeddingInput.text(query),
        topK: topK,
        threshold: 0.6,
      );
      final queryWords = _contentWords(query);
      return [
        for (final h in hits)
          if (h.similarity >= 0.75 ||
              (h.similarity >= 0.6 &&
                  queryWords.any((w) => _contentWords(h.content).contains(w))))
            RagHit(
              content: h.content,
              document: _docOf(h.metadata),
              similarity: h.similarity,
            ),
      ];
    } catch (_) {
      return []; // retrieval failure must never break chat
    }
  }

  /// Words of 4+ letters, lowercased — the cheap topical-overlap signal
  /// that stops generic queries ("what do I like") from matching every
  /// document in a small corpus.
  static Set<String> _contentWords(String text) => {
        for (final w in text.toLowerCase().split(RegExp('[^a-z]+')))
          if (w.length >= 4) w,
      };

  static String _docOf(String? metadata) {
    try {
      final meta = jsonDecode(metadata ?? '{}') as Map<String, dynamic>;
      final doc = (meta['doc'] as String?) ?? '';
      final page = meta['page'];
      if (doc.isNotEmpty && page is int) {
        return doc + ' p.' + page.toString();
      }
      return doc;
    } catch (_) {
      return '';
    }
  }

  Future<void> dispose() async {
    await _index?.dispose();
    _index = null;
  }
}

/// One retrieved chunk with its source document.
class RagHit {
  const RagHit({
    required this.content,
    required this.document,
    this.similarity = 0,
  });

  final String content;
  final String document;
  final double similarity;
}
