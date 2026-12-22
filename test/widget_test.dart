import 'package:flutter_test/flutter_test.dart';
import 'package:genai_assistant/core/inference/mock_inference_service.dart';
import 'package:genai_assistant/features/chat/chat_controller.dart';
import 'package:genai_assistant/features/chat/chat_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('sending a message streams a mock reply', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ChatScreen(controller: ChatController(MockInferenceService())),
    ));

    expect(find.textContaining('Ask anything'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'hello');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();

    expect(find.text('hello'), findsAtLeastNWidgets(1));

    await tester.pumpAndSettle();
    expect(find.textContaining('local mock response'), findsOneWidget);
  });
}
