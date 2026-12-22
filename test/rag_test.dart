import 'package:flutter_test/flutter_test.dart';
import 'package:genai_assistant/core/rag/rag_service.dart';

void main() {
  test('chunk splits long text with overlap', () {
    final text = List.generate(3000, (i) => 'a').join();
    final chunks = RagService.chunk(text);
    expect(chunks.length, greaterThan(2));
    expect(chunks.first.length, 1200);
    // overlap: consecutive chunks share 200 chars
    expect(chunks[0].substring(1000), chunks[1].substring(0, 200));
  });

  test('chunk handles short and empty input', () {
    expect(RagService.chunk(''), isEmpty);
    expect(RagService.chunk('   '), isEmpty);
    expect(RagService.chunk('hello').length, 1);
  });
}
