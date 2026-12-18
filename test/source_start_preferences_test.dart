import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/screens/settings_screen.dart';
import 'package:orvix/services/source_start_preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// "When you press Play": each product keeps its own choice, and its default
// is what Play did before the choice existed.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('SourceStartPreferencesService', () {
    test('defaults keep each product\'s previous Play behaviour', () async {
      expect(
        await SourceStartPreferencesService.get(SourceStartSurface.desktop),
        SourceStartMode.autoPlayBest,
      );
      expect(
        await SourceStartPreferencesService.get(
          SourceStartSurface.androidMobile,
        ),
        SourceStartMode.chooseFromList,
      );
      expect(
        await SourceStartPreferencesService.get(SourceStartSurface.androidTv),
        SourceStartMode.chooseFromList,
      );
    });

    test('each product stores its own choice', () async {
      await SourceStartPreferencesService.set(
        SourceStartSurface.androidTv,
        SourceStartMode.autoPlayBest,
      );
      expect(
        await SourceStartPreferencesService.get(SourceStartSurface.androidTv),
        SourceStartMode.autoPlayBest,
      );
      expect(
        await SourceStartPreferencesService.get(
          SourceStartSurface.androidMobile,
        ),
        SourceStartMode.chooseFromList,
        reason: 'the phone keeps its own default',
      );

      await SourceStartPreferencesService.set(
        SourceStartSurface.desktop,
        SourceStartMode.chooseFromList,
      );
      expect(
        await SourceStartPreferencesService.get(SourceStartSurface.desktop),
        SourceStartMode.chooseFromList,
      );
    });

    test('an unknown stored value falls back to the default', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        SourceStartPreferencesService.desktopKey: 'someFutureMode',
      });
      expect(
        await SourceStartPreferencesService.get(SourceStartSurface.desktop),
        SourceStartMode.autoPlayBest,
      );
    });

    test('Android TV and Android Mobile map to their own surface', () {
      expect(
        SourceStartPreferencesService.surfaceFor(
          androidPlayback: true,
          androidTv: true,
        ),
        SourceStartSurface.androidTv,
      );
      expect(
        SourceStartPreferencesService.surfaceFor(
          androidPlayback: true,
          androidTv: false,
        ),
        SourceStartSurface.androidMobile,
      );
      expect(
        SourceStartPreferencesService.surfaceFor(
          androidPlayback: false,
          androidTv: false,
        ),
        SourceStartSurface.desktop,
      );
    });
  });

  testWidgets('Settings saves the desktop Play choice', (tester) async {
    tester.view.physicalSize = const Size(1100, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Settings' SwitchListTiles raise a debug-only ink notice on develop
    // (see desktop_responsive_layout_test.dart); every other error fails.
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('ListTile background color')) {
        return;
      }
      previous?.call(details);
    };
    addTearDown(() => FlutterError.onError = previous);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SettingsScreen())),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('When you press Play'), findsOneWidget);
    expect(find.text('Auto-play best source'), findsOneWidget);
    expect(find.textContaining('Default on this device: Auto-play best'),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settings-start-list')));
    await tester.pump();
    expect(
      await SourceStartPreferencesService.get(SourceStartSurface.desktop),
      SourceStartMode.chooseFromList,
    );
    expect(find.textContaining('Play always opens the source list'),
        findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
