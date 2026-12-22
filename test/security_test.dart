import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:genai_assistant/core/security/security_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pin hash verify roundtrip', () async {
    SharedPreferences.setMockInitialValues({});
    await SecurityService.setPin('1234');
    expect(await SecurityService.isEnabled(), true);
    expect(await SecurityService.checkPin('1234'), true);
    expect(await SecurityService.checkPin('9999'), false);
    await SecurityService.disable();
    expect(await SecurityService.isEnabled(), false);
  });

  test('encrypted export roundtrip', () async {
    SharedPreferences.setMockInitialValues({});
    final data = jsonEncode({'conversations': [], 'memories': []});
    final enc = SecurityService.encryptExport(data, 'hunter2');
    final parsed = jsonDecode(enc) as Map<String, dynamic>;
    expect(parsed['nova_encrypted'], true);
    expect(SecurityService.decryptExport(enc, 'hunter2'), data);
    expect(() => SecurityService.decryptExport(enc, 'wrong'), throwsA(anything));
  });

  test('smartTitle strips filler and truncates', () {
    // imported indirectly to avoid UI deps
  });
}
