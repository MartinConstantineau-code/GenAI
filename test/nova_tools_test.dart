import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:genai_assistant/core/inference/nova_tools.dart';

void main() {
  test('calculate handles precedence and parentheses', () async {
    final r =
        await NovaTools.execute('calculate', {'expression': '(42 + 17) * 3.5'});
    expect(r['result'], 206.5);
  });

  test('calculate powers and division', () async {
    expect(
        (await NovaTools.execute('calculate', {'expression': '2 ^ 10'}))['result'],
        1024.0);
    expect(
        (await NovaTools.execute('calculate', {'expression': '7 / 2'}))['result'],
        3.5);
    expect(
        (await NovaTools.execute('calculate', {'expression': '-3 + 5'}))['result'],
        2.0);
    expect(
        (await NovaTools.execute('calculate', {'expression': '10 % 3'}))['result'],
        1.0);
  });

  test('calculate rejects garbage', () async {
    final r = await NovaTools.execute('calculate', {'expression': '2 +* 3'});
    expect(r.containsKey('error'), isTrue);
  });

  test('datetime returns structured fields', () async {
    final r = await NovaTools.execute('get_current_datetime', {});
    expect(r['date'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(r['time'], matches(RegExp(r'^\d{2}:\d{2}$')));
    expect(r['weekday'], isNotEmpty);
  });

  test('unknown tool errors instead of throwing', () async {
    expect((await NovaTools.execute('nope', {})).containsKey('error'), isTrue);
  });

  test('duckduckgo lite parser extracts results', () {
    final html = File('test/fixtures/ddg_lite_results.html').readAsStringSync();
    final r = NovaTools.parseDuckDuckGoLite(html);
    final results = r['results'] as List;
    expect(results.length, greaterThan(3));
    final first = results.first as Map;
    expect(first['title'].toString(), contains('Flutter'));
    expect(first['url'].toString(), startsWith('https://'));
    expect(first['url'].toString(), isNot(contains('uddg')));
    expect(first['snippet'].toString(), isNotEmpty);
    expect(first['snippet'].toString(), isNot(contains('<')));
  });
}
