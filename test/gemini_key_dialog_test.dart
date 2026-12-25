// The "Gemini API key" dialog of the main Settings page disposed its text
// controller as soon as it answered, while its closing animation was still
// drawing the field: every save threw in debug builds, and no test had ever
// saved a key through the dialog.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/ai_translation_credentials_service.dart';

import 'support/real_wiring.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    LocalOrvixCloud(await LocalInternet.start());
    await TestDevice.phone().start();
  });

  testWidgets('saving a key closes the dialog without an error',
      (tester) async {
    await addGeminiKeyInSettings(tester, 'made-up-key');

    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
    expect(await AiTranslationCredentialsService.geminiApiKey(), 'made-up-key');
    expect(find.text('Configured on this device'), findsOneWidget);
  });
}
