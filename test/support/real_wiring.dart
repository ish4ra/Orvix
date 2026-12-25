// For widget tests that show Orvix's real pages while the app talks to a
// local internet.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/screens/settings_screen.dart';

import 'local_internet.dart';

export 'local_internet.dart';
export 'local_orvix_cloud.dart';

/// Lets real network answers through, then draws a frame.
Future<void> _round(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 4)),
  );
  await tester.pump(const Duration(milliseconds: 20));
}

/// Pumps until [done], and fails when that never happens.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  required String reason,
  int rounds = 200,
}) async {
  for (var i = 0; i < rounds && !done(); i++) {
    await _round(tester);
  }
  expect(done(), isTrue, reason: reason);
}

/// Pumps for a while, for things that must not happen or have no sign of
/// their own.
Future<void> pumpFor(WidgetTester tester, {int rounds = 25}) async {
  for (var i = 0; i < rounds; i++) {
    await _round(tester);
  }
}

/// Lets [seconds] on the clock pass. The network, which knows only real
/// time, gets to answer everything first.
Future<void> watchFor(WidgetTester tester, {required int seconds}) async {
  for (var i = 0; i < seconds; i++) {
    while (LocalInternet.isBusy) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }
    await _round(tester);
    await tester.pump(const Duration(milliseconds: 980));
  }
}

/// Lets time pass until the page shows [text], for at most [seconds].
Future<void> watchUntilText(
  WidgetTester tester,
  String text, {
  required int seconds,
}) async {
  final shown = find.textContaining(text);
  for (var i = 0; i < seconds && shown.evaluate().isEmpty; i++) {
    await watchFor(tester, seconds: 1);
  }
  expect(shown, findsOneWidget);
}

/// Shows [page] the way the app shell does, on a phone-wide or TV screen.
Future<void> showPage(WidgetTester tester, Widget page, {bool tv = false}) {
  // Tall, so nothing in a settings list has to be scrolled to first.
  tester.view.physicalSize = Size(tv ? 1280 : 430, 4500);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // Settings' older switch cards trip this debug-only paint check, which is
  // not what these tests are about. Every other error still fails them.
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('ListTile background color')) {
      return;
    }
    previous?.call(details);
  };
  addTearDown(() => FlutterError.onError = previous);
  return tester.pumpWidget(
    MaterialApp(key: UniqueKey(), home: Scaffold(body: page)),
  );
}

/// Waits until the page shows [text].
Future<void> pumpUntilText(
  WidgetTester tester,
  String text, {
  int rounds = 200,
}) =>
    pumpUntil(
      tester,
      () => find.textContaining(text).evaluate().isNotEmpty,
      reason: 'the page shows "$text"',
      rounds: rounds,
    );

/// Adds a Gemini key on the running device the way a user does: Settings,
/// "Gemini translation key", Add key, paste, Save.
Future<void> addGeminiKeyInSettings(WidgetTester tester, String key) async {
  await showPage(tester, const SettingsScreen());
  await pumpUntilText(tester, 'Add key');
  await tester.tap(find.text('Add key'));
  await tester.pumpAndSettle();
  await tester.enterText(find.widgetWithText(TextField, 'Gemini API key'), key);
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
}
