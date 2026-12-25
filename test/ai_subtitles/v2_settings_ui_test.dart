// The AI Sinhala V2 settings screens: one widget per surface (phone,
// desktop, TV), all driven by AiSubtitleV2SettingsController. The engine
// switch is off by default and toggles with one tap; Test Connection shows a
// latency or a fixed message and never the key; an unsigned Mac says where
// its key really is; and every TV control is reachable with the DPAD.
//
// Every key here is a made-up placeholder.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/core/cancel_token.dart';
import 'package:orvix/ai_subtitles/secrets/key_vault.dart';
import 'package:orvix/ai_subtitles/secrets/lan_key_pairing_server.dart';
import 'package:orvix/ai_subtitles/translate/provider.dart';
import 'package:orvix/ai_subtitles/translate/provider_config.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';
import 'package:orvix/ai_subtitles/ui/desktop/ai_subtitle_v2_desktop_settings.dart';
import 'package:orvix/ai_subtitles/ui/phone/ai_subtitle_v2_phone_settings.dart';
import 'package:orvix/ai_subtitles/ui/shared/ai_subtitle_v2_settings_controller.dart';
import 'package:orvix/ai_subtitles/ui/tv/ai_subtitle_v2_tv_settings.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:orvix/services/orvix_account_service.dart';
import 'package:orvix/services/platform_profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _secretKey = 'AIzaSy-ui-test-secret-key-0000000000000';

/// A vault in memory that reports a chosen backend.
class _MemoryVault extends KeyVault {
  _MemoryVault({this.backendForWrites = KeyStorageBackend.secureStorage})
      : super(secure: _NoSecure(), posix: false);

  final Map<String, String> values = {};
  KeyStorageBackend backendForWrites;

  @override
  Future<KeyStorageBackend> write(String slot, String value) async {
    values[slot] = value;
    return backendForWrites;
  }

  @override
  Future<String?> read(String slot) async => values[slot];

  @override
  Future<String?> readForSync(String slot) async => values[slot];

  @override
  Future<void> delete(String slot) async => values.remove(slot);

  @override
  Future<KeyStorageBackend?> locate(String slot) async =>
      values.containsKey(slot) ? backendForWrites : null;
}

class _NoSecure implements SecureStoreAdapter {
  @override
  Future<void> delete(String key) async {}
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

class _FakeProvider implements SubtitleTranslationProvider {
  _FakeProvider(this.result);

  final ProbeResult result;

  @override
  ProviderDescriptor get descriptor => const ProviderDescriptor(
      kind: ProviderKind.geminiDirect, id: 'fake', displayName: 'Fake');

  @override
  Future<ProbeResult> probe({CancelToken? cancel}) async => result;

  @override
  Stream<TranslatedItem> translate(TranslationRequest request) =>
      const Stream<TranslatedItem>.empty();
}

/// Returns a canned probe result and records which key it was given.
class _FakeRegistry extends ProviderRegistry {
  ProbeResult result =
      const ProbeResult(ok: true, latency: Duration(milliseconds: 123));
  final keys = <String?>[];

  @override
  SubtitleTranslationProvider create(ProviderConfig config,
      {String? apiKey, ManagedAuth? managed}) {
    keys.add(apiKey);
    return _FakeProvider(result);
  }
}

/// A pairing server that never opens a socket.
class _FakePairing extends LanKeyPairingServer {
  _FakePairing(this.paired) : super(address: () async => null);

  final void Function(LanPairingResult) paired;
  final ValueNotifier<LanPairingStatus> _fakeStatus =
      ValueNotifier<LanPairingStatus>(LanPairingStatus.idle);
  LanPairingSession? _fakeSession;
  int stops = 0;

  @override
  ValueListenable<LanPairingStatus> get status => _fakeStatus;

  @override
  LanPairingSession? get session => _fakeSession;

  @override
  Future<LanPairingSession?> start() async {
    _fakeSession = LanPairingSession(
      url: Uri.parse('http://192.168.1.40:41234/pair'),
      pin: '482913',
      expiresAt: DateTime.now().add(const Duration(seconds: 120)),
    );
    _fakeStatus.value = LanPairingStatus.waiting;
    return _fakeSession;
  }

  @override
  Future<void> stop() async {
    stops++;
    _fakeSession = null;
    _fakeStatus.value = LanPairingStatus.stopped;
  }

  @override
  Future<void> dispose() => stop();
}

class _Harness {
  _Harness({KeyStorageBackend backend = KeyStorageBackend.secureStorage})
      : vault = _MemoryVault(backendForWrites: backend);

  final _MemoryVault vault;
  final registry = _FakeRegistry();
  final saved = <String>[];
  final removed = <String>[];
  final pairings = <_FakePairing>[];
  final revision = ValueNotifier<int>(0);

  AiSubtitleV2SettingsController controller() => AiSubtitleV2SettingsController(
        preferences: V2EnginePreferences(),
        keyVault: () => vault,
        savedGeminiKey: () async => null,
        registry: registry,
        // Signed out: the backend is there, the access token is not.
        managedAuth: () => ManagedAuth(
          endpoint: 'https://orvix.example/functions/v1/translate-subtitle-si',
          publicApiKey: 'public',
          accessToken: () async => null,
        ),
        cacheRoot: () async => null,
        onKeySaved: (slot) async {
          saved.add(slot);
          return ProviderCredentialSyncResult.localOnly;
        },
        onKeyRemoved: (slot) async {
          removed.add(slot);
          return ProviderCredentialSyncResult.localOnly;
        },
        syncFromAccount: () async {},
        isSignedIn: () => false,
        accountKeyRevision: revision,
        pairingServer: (onPaired) {
          final fake = _FakePairing(onPaired);
          pairings.add(fake);
          return fake;
        },
      );
}

ThemeData _theme() => ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFB9FF45),
        brightness: Brightness.dark,
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Pumps [page] at [size], returning any layout overflow messages.
Future<List<String>> _pump(WidgetTester tester, Widget page, Size size,
    {double textScale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final overflows = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    final message = details.exceptionAsString();
    if (message.contains('overflowed')) {
      overflows.add(message.split('\n').first);
    } else {
      previous?.call(details);
    }
  };
  try {
    await tester.pumpWidget(MaterialApp(
      theme: _theme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: page,
        ),
      ),
    ));
    await _settle(tester);
  } finally {
    FlutterError.onError = previous;
  }
  return overflows;
}

/// Every string drawn on screen.
List<String> _renderedText(WidgetTester tester) => [
      for (final element in find.byType(RichText).evaluate())
        (element.renderObject! as RenderParagraph).text.toPlainText(),
      for (final element in find.byType(EditableText).evaluate())
        (element.widget as EditableText).controller.text,
    ];

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await _settle(tester);
}

bool _focusIn(WidgetTester tester, Finder finder) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null || finder.evaluate().isEmpty) return false;
  final target = tester.element(finder);
  if (context == target) return true;
  var found = false;
  context.visitAncestorElements((ancestor) {
    if (ancestor == target) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

void _expectFocus(WidgetTester tester, String key) {
  expect(_focusIn(tester, find.byKey(ValueKey(key))), isTrue,
      reason: '$key focused (focus: ${FocusManager.instance.primaryFocus})');
  final box = FocusManager.instance.primaryFocus!.context!.findRenderObject()!
      as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final screen = Offset.zero & tester.view.physicalSize;
  expect(
      screen.contains(rect.topLeft) &&
          screen.contains(rect.bottomRight - const Offset(1, 1)),
      isTrue,
      reason: '$key at $rect is off screen');
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() => PlatformProfile.debugAndroidTvOverride = null);

  group('all three surfaces render without overflow', () {
    testWidgets('phone', (tester) async {
      final h = _Harness();
      for (final size in const [Size(360, 740), Size(430, 932)]) {
        for (final scale in const [1.0, 1.3]) {
          final overflows = await _pump(tester,
              AiSubtitleV2PhoneSettings(controller: h.controller()), size,
              textScale: scale);
          expect(overflows, isEmpty, reason: '$size x$scale');
          await tester.pumpWidget(const SizedBox());
        }
      }
      final entry = await _pump(
          tester,
          Scaffold(
              body: ListView(children: [
            AiSubtitleV2PhoneEntry(controller: h.controller()),
          ])),
          const Size(360, 740));
      expect(entry, isEmpty);
      expect(find.text('AI Sinhala Engine V2 (Beta)'), findsOneWidget);
    });

    testWidgets('desktop', (tester) async {
      final h = _Harness();
      for (final size in const [Size(1024, 700), Size(1600, 1000)]) {
        final overflows = await _pump(tester,
            AiSubtitleV2DesktopSettings(controller: h.controller()), size);
        expect(overflows, isEmpty, reason: '$size');
        await tester.pumpWidget(const SizedBox());
      }
      final entry = await _pump(
          tester,
          Scaffold(
              body: ListView(children: [
            AiSubtitleV2DesktopEntry(controller: h.controller()),
          ])),
          const Size(900, 600));
      expect(entry, isEmpty);
      // Local LLM presets carry the honest experimental label.
      await _pump(
          tester,
          AiSubtitleV2DesktopSettings(controller: h.controller()),
          const Size(1280, 900));
      expect(find.byKey(const ValueKey('ai-v2-local-experimental')),
          findsOneWidget);
      for (final id in ['ollama', 'lmstudio', 'llamacpp']) {
        expect(find.byKey(ValueKey('ai-v2-provider-$id')), findsOneWidget);
      }
    });

    testWidgets('TV', (tester) async {
      PlatformProfile.debugAndroidTvOverride = true;
      final h = _Harness();
      for (final size in const [
        Size(960, 540),
        Size(1280, 720),
        Size(1920, 1080)
      ]) {
        final controller = h.controller();
        final overflows = await _pump(
            tester, AiSubtitleV2TvSettings(controller: controller), size);
        expect(overflows, isEmpty, reason: '$size');
        // With the pairing panel open as well.
        await controller.startPairing();
        await _settle(tester);
        await tester.pumpWidget(const SizedBox());
        await _settle(tester);
      }
      final overflows = await _pump(
          tester,
          Scaffold(
              body: ListView(children: [
            AiSubtitleV2TvEntry(controller: h.controller()),
          ])),
          const Size(960, 540));
      expect(overflows, isEmpty);
    });
  });

  testWidgets('the V2 switch says that AI Sinhala has to be on as well',
      (tester) async {
    PlatformProfile.debugAndroidTvOverride = true;
    final h = _Harness();
    for (final page in [
      Scaffold(body: AiSubtitleV2PhoneEntry(controller: h.controller())),
      Scaffold(body: AiSubtitleV2DesktopEntry(controller: h.controller())),
      Scaffold(body: AiSubtitleV2TvEntry(controller: h.controller())),
      AiSubtitleV2TvSettings(controller: h.controller()),
    ]) {
      await _pump(tester, page, const Size(960, 540));
      // First, because an unfocused TV tile shows two lines only.
      expect(find.textContaining(RegExp('^Needs AI Sinhala subtitles on')),
          findsOneWidget,
          reason: '$page');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the V2 switch defaults to off and persists with one tap',
      (tester) async {
    final h = _Harness();
    await _pump(
        tester,
        Scaffold(body: AiSubtitleV2PhoneEntry(controller: h.controller())),
        const Size(400, 800));
    final tile = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('ai-v2-engine-switch')));
    expect(tile.value, isFalse);
    expect(await V2EnginePreferences().isV2EngineEnabled(), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(V2EnginePreferences.engineEnabledKey), isFalse,
        reason: 'opening Settings never writes the switch');

    await tester.tap(find.byKey(const ValueKey('ai-v2-engine-switch')));
    await _settle(tester);
    expect(await V2EnginePreferences().isV2EngineEnabled(), isTrue);

    // A fresh screen reads it back; one more tap is the instant rollback.
    await tester.pumpWidget(const SizedBox());
    await _pump(
        tester,
        Scaffold(body: AiSubtitleV2DesktopEntry(controller: h.controller())),
        const Size(1000, 400));
    expect(
        tester
            .widget<SwitchListTile>(
                find.byKey(const ValueKey('ai-v2-engine-switch')))
            .value,
        isTrue);
    await tester.tap(find.byKey(const ValueKey('ai-v2-engine-switch')));
    await _settle(tester);
    expect(await V2EnginePreferences().isV2EngineEnabled(), isFalse);
  });

  testWidgets(
      'Test Connection shows latency, or a redacted error, never the key',
      (tester) async {
    final h = _Harness();
    final logs = <String>[];
    final previousPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
    addTearDown(() => debugPrint = previousPrint);

    final controller = h.controller();
    await _pump(tester, AiSubtitleV2PhoneSettings(controller: controller),
        const Size(430, 1400));
    await tester.tap(find.byKey(const ValueKey('ai-v2-provider-gemini')));
    await _settle(tester);

    await tester.enterText(
        find.byKey(const ValueKey('ai-v2-key-field')), _secretKey);
    // Let the field's bring-into-view scroll finish before tapping.
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('ai-v2-save-key')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ai-v2-save-key')));
    await _settle(tester);
    expect(h.vault.values['provider.gemini'], _secretKey);
    expect(h.saved, ['provider.gemini'],
        reason: 'saved keys go to the account');
    expect(find.text('Key saved on this device'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('ai-v2-test')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ai-v2-test')));
    await _settle(tester);
    expect(h.registry.keys.last, _secretKey, reason: 'probe used the key');
    expect(find.text('Connected · 123 ms'), findsOneWidget);

    h.registry.result = ProbeResult(
      ok: false,
      error: ClassifiedError(ErrorClass.auth,
          message: 'API key not valid: $_secretKey', statusCode: 400),
      latency: const Duration(milliseconds: 80),
    );
    await tester.tap(find.byKey(const ValueKey('ai-v2-test')));
    await _settle(tester);
    expect(
        find.text('The key is missing or was not accepted.'), findsOneWidget);

    for (final text in _renderedText(tester)) {
      expect(text, isNot(contains(_secretKey)));
      expect(text, isNot(contains('AIzaSy')));
    }
    // Restore it inside the test: older Flutter checks debug variables
    // before tear-downs run.
    debugPrint = previousPrint;
    expect(logs.join('\n'), isNot(contains(_secretKey)));
    expect(controller.message ?? '', isNot(contains(_secretKey)));
  });

  for (final (surface, key, size, page) in <(
    String,
    String,
    Size,
    Widget Function(AiSubtitleV2SettingsController)
  )>[
    (
      'phone',
      'ai-v2-pretranslate',
      const Size(400, 800),
      (controller) => AiSubtitleV2PhoneSettings(controller: controller)
    ),
    (
      'desktop',
      'ai-v2-pretranslate',
      const Size(1200, 800),
      (controller) => AiSubtitleV2DesktopSettings(controller: controller)
    ),
    (
      'TV',
      'ai-v2-tv-pretranslate',
      const Size(1280, 720),
      (controller) => AiSubtitleV2TvSettings(controller: controller)
    ),
  ]) {
    testWidgets(
        '$surface: "Translate full subtitle before playing" is off, and one '
        'tap turns it on for good', (tester) async {
      PlatformProfile.debugAndroidTvOverride = surface == 'TV';
      await _pump(tester, page(_Harness().controller()), size);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey(V2EnginePreferences.pretranslateFullKey),
          isFalse);
      final tile = find.byKey(ValueKey(key));
      await tester.scrollUntilVisible(tile, 200,
          scrollable: find.byType(Scrollable).first);
      await _settle(tester);
      expect(
          find.descendant(
              of: tile,
              matching: find.text('Translate full subtitle before playing')),
          findsOneWidget);
      await tester.tap(tile);
      await _settle(tester);
      expect(await V2EnginePreferences().isPretranslateFullEnabled(), isTrue);
      expect(await V2EnginePreferences().isV2EngineEnabled(), isFalse,
          reason: 'it is not the V2 switch');
      await tester.tap(tile);
      await _settle(tester);
      expect(await V2EnginePreferences().isPretranslateFullEnabled(), isFalse);
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
    });
  }

  testWidgets('desktop says plainly when the key is in the private file',
      (tester) async {
    final h = _Harness(backend: KeyStorageBackend.privateAppFile);
    h.vault.values['provider.gemini'] = _secretKey;
    SharedPreferences.setMockInitialValues(
        {V2EnginePreferences.providerKey: 'gemini'});
    await _pump(tester, AiSubtitleV2DesktopSettings(controller: h.controller()),
        const Size(1280, 1200));
    expect(
        find.text('Stored in Orvix\'s private app data — Keychain unavailable '
            'on this build'),
        findsOneWidget);
    for (final text in _renderedText(tester)) {
      expect(text, isNot(contains(_secretKey)));
    }

    final keychain = _Harness();
    keychain.vault.values['provider.gemini'] = _secretKey;
    await tester.pumpWidget(const SizedBox());
    await _pump(
        tester,
        AiSubtitleV2DesktopSettings(controller: keychain.controller()),
        const Size(1280, 1200));
    expect(find.text('Stored in the system keychain'), findsOneWidget);
  });

  testWidgets('TV: every control is reachable with the DPAD', (tester) async {
    PlatformProfile.debugAndroidTvOverride = true;
    final h = _Harness();
    await _pump(tester, AiSubtitleV2TvSettings(controller: h.controller()),
        const Size(1280, 720));
    _expectFocus(tester, 'ai-v2-tv-engine');

    // OK toggles the engine and keeps focus on the tile.
    await _key(tester, LogicalKeyboardKey.select);
    expect(await V2EnginePreferences().isV2EngineEnabled(), isTrue);
    _expectFocus(tester, 'ai-v2-tv-engine');

    for (final key in [
      'ai-v2-tv-provider',
      'ai-v2-tv-key',
      'ai-v2-tv-sync',
      'ai-v2-tv-pair',
    ]) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
      _expectFocus(tester, key);
    }

    // Pairing shows the QR, the PIN and a countdown, and its Stop button is
    // the next stop for the DPAD.
    await _key(tester, LogicalKeyboardKey.select);
    expect(find.byKey(const ValueKey('ai-v2-tv-pair-qr')), findsOneWidget);
    expect(find.text('482913'), findsOneWidget);
    expect(find.textContaining('Ends in 1:5'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    _expectFocus(tester, 'ai-v2-tv-pair-stop');

    for (final key in [
      'ai-v2-tv-test',
      'ai-v2-tv-tone',
      'ai-v2-tv-gate',
      'ai-v2-tv-pretranslate',
      'ai-v2-tv-dual',
      'ai-v2-tv-clear-cache',
    ]) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
      _expectFocus(tester, key);
    }

    // Back up to Stop pairing and press it.
    for (var i = 0; i < 6; i++) {
      await _key(tester, LogicalKeyboardKey.arrowUp);
    }
    _expectFocus(tester, 'ai-v2-tv-pair-stop');
    await _key(tester, LogicalKeyboardKey.select);
    expect(h.pairings.single.stops, 1);
    expect(find.byKey(const ValueKey('ai-v2-tv-pair-qr')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await _settle(tester);
  });

  test('controller: cache size and Clear Cache use the V2 store', () async {
    final root = await Directory.systemTemp.createTemp('orvix_v2_cache_');
    addTearDown(() => root.delete(recursive: true));
    final title = Directory('${root.path}/tt0000001');
    await title.create(recursive: true);
    await File('${title.path}/tm.si.jsonl').writeAsString('x' * 4096);
    final controller = AiSubtitleV2SettingsController(
      preferences: V2EnginePreferences(),
      keyVault: () => _MemoryVault(),
      managedAuth: () => null,
      cacheRoot: () async => root,
      onKeySaved: (_) async => ProviderCredentialSyncResult.localOnly,
      onKeyRemoved: (_) async => ProviderCredentialSyncResult.localOnly,
      syncFromAccount: () async {},
      isSignedIn: () => false,
      accountKeyRevision: ValueNotifier<int>(0),
    );
    await controller.load();
    await controller.refreshCacheSize();
    expect(controller.cacheBytes, greaterThanOrEqualTo(4096));
    await controller.clearCache();
    expect(controller.cacheBytes, 0);
    expect(await title.exists(), isFalse);
    expect(controller.message, 'AI Sinhala cache cleared.');
    controller.dispose();
  });

  test('controller: Orvix Managed without sign-in reports sign-in, not a key',
      () async {
    final h = _Harness();
    final controller = h.controller();
    await controller.load();
    expect(controller.providerId, 'orvix');
    expect(controller.engineEnabled, isFalse);
    h.registry.result =
        const ProbeResult(ok: false, error: ClassifiedError(ErrorClass.auth));
    await controller.testConnection();
    expect(controller.testMessage,
        'Sign in to your Orvix account to use Orvix Managed.');
    controller.dispose();
  });

  test('controller: a pairing from the phone is synced to the account',
      () async {
    final h = _Harness();
    final controller = h.controller();
    await controller.load();
    await controller.startPairing();
    expect(controller.pairingSession?.pin, '482913');
    h.pairings.single.paired(const LanPairingResult(
        providerId: 'gemini', keySlot: 'provider.gemini', hasKey: true));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(h.saved, ['provider.gemini']);
    controller.dispose();
  });
}
