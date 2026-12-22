import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:genai_assistant/core/memory/memory_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MemoryService.resetCacheForTest();
  });

  test('remember stores and promptBlock formats', () async {
    expect(await MemoryService.remember('The user likes tea'), 'remembered');
    expect(await MemoryService.remember('The user likes tea'),
        'already remembered');
    final block = await MemoryService.promptBlock();
    expect(block, contains('- The user likes tea'));
  });

  test('forget removes matching memories', () async {
    await MemoryService.remember('The user likes tea');
    await MemoryService.remember('The user prefers metric');
    expect(await MemoryService.forget('tea'), 'forgot 1 memory');
    final all = await MemoryService.all();
    expect(all.length, 1);
    expect(all.first, contains('metric'));
  });

  test('forget with no match reports it', () async {
    expect(await MemoryService.forget('nothing'), 'no memory matches "nothing"');
  });
}
