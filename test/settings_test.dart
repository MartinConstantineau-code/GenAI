import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genai_assistant/features/settings/settings_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:genai_assistant/features/settings/settings_screen.dart';

void main() {
  testWidgets('settings screen renders', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsController.load();
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(settings: settings)));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
  });
}
