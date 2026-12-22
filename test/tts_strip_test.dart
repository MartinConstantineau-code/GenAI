import 'package:flutter_test/flutter_test.dart';
import 'package:genai_assistant/core/tts/tts_service.dart';

void main() {
  test('markdown is stripped before speaking', () {
    expect(
      TtsService.stripMarkdown(
        '**Bold** and *italic* with `code` and a [link](http://x)',
      ),
      'Bold and italic with code and a link',
    );
    expect(TtsService.stripMarkdown('# Title\n- item'), 'Title\nitem');
  });
}
