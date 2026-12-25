// AI Sinhala V2 Phase 5: player routing with the V2 kill switch (D4).
// (AI off / on) x (V2 off / on) x (Android Mobile / Android TV / desktop),
// for every engine preference, plus the title screen's wiring of the switch
// into routing, the MPV -> ExoPlayer fallback and the Windows preflight.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/player_engine_preferences_service.dart';

enum _Surface { mobile, tv, desktop }

PlayerEngineKind _route(
  PlayerEnginePreference preference,
  _Surface surface, {
  required bool ai,
  required bool v2,
}) =>
    PlayerEngineRouter.choose(
      preference: preference,
      isAndroid: surface != _Surface.desktop,
      isAndroidTv: surface == _Surface.tv,
      url: 'https://cdn.example.com/movie.mkv',
      releaseHint: 'Movie.2024.1080p.WEB-DL.mkv',
      aiSinhalaEnabled: ai,
      aiSinhalaV2Enabled: v2,
    );

/// The engine each product picks without AI Sinhala (the legacy rules).
PlayerEngineKind _withoutAi(PlayerEnginePreference preference, _Surface s) {
  if (s == _Surface.desktop) return PlayerEngineKind.mpv;
  return switch (preference) {
    PlayerEnginePreference.exoPlayer => PlayerEngineKind.exoPlayer,
    PlayerEnginePreference.mpv => PlayerEngineKind.mpv,
    PlayerEnginePreference.auto => s == _Surface.tv
        ? AndroidPlayerDefaults.tvAuto
        : AndroidPlayerDefaults.mobileAuto,
  };
}

PlayerEngineKind _expected(
  PlayerEnginePreference preference,
  _Surface surface, {
  required bool ai,
  required bool v2,
}) {
  if (surface == _Surface.desktop) return PlayerEngineKind.mpv;
  // Legacy rule: AI Sinhala forces MPV on Android, unless V2 is on.
  if (ai && !v2) return PlayerEngineKind.mpv;
  return _withoutAi(preference, surface);
}

void main() {
  group('PlayerEngineRouter with the V2 kill switch', () {
    for (final ai in <bool>[false, true]) {
      for (final v2 in <bool>[false, true]) {
        for (final surface in _Surface.values) {
          test('AI ${ai ? 'on' : 'off'} x V2 ${v2 ? 'on' : 'off'} x '
              '${surface.name}', () {
            for (final preference in PlayerEnginePreference.values) {
              expect(
                _route(preference, surface, ai: ai, v2: v2),
                _expected(preference, surface, ai: ai, v2: v2),
                reason: '$preference',
              );
            }
          });
        }
      }
    }

    test('V2 off is exactly the legacy router for every combination', () {
      for (final ai in <bool>[false, true]) {
        for (final surface in _Surface.values) {
          for (final preference in PlayerEnginePreference.values) {
            final legacy = PlayerEngineRouter.choose(
              preference: preference,
              isAndroid: surface != _Surface.desktop,
              isAndroidTv: surface == _Surface.tv,
              url: 'https://cdn.example.com/movie.mkv',
              aiSinhalaEnabled: ai,
            );
            expect(_route(preference, surface, ai: ai, v2: false), legacy,
                reason: 'ai=$ai $surface $preference');
          }
        }
      }
    });

    test('V2 on: Android TV Auto stays on ExoPlayer with AI Sinhala', () {
      expect(
        _route(PlayerEnginePreference.auto, _Surface.tv, ai: true, v2: true),
        PlayerEngineKind.exoPlayer,
      );
      expect(
        _route(PlayerEnginePreference.auto, _Surface.tv, ai: true, v2: false),
        PlayerEngineKind.mpv,
      );
    });

    test('V2 on: Android Mobile keeps its own choice with AI Sinhala', () {
      expect(
        _route(PlayerEnginePreference.auto, _Surface.mobile,
            ai: true, v2: true),
        AndroidPlayerDefaults.mobileAuto,
      );
      expect(
        _route(PlayerEnginePreference.exoPlayer, _Surface.mobile,
            ai: true, v2: true),
        PlayerEngineKind.exoPlayer,
      );
    });

    test('the V2 flag alone (AI Sinhala off) changes nothing', () {
      for (final surface in _Surface.values) {
        for (final preference in PlayerEnginePreference.values) {
          expect(
            _route(preference, surface, ai: false, v2: true),
            _route(preference, surface, ai: false, v2: false),
          );
        }
      }
    });
  });

  group('title screen wiring', () {
    final details = File('lib/screens/details_screen.dart').readAsStringSync();
    final exo =
        File('lib/screens/android_exo_player_screen.dart').readAsStringSync();

    test('cloud library videos follow the same rule', () {
      final library =
          File('lib/screens/library_screen.dart').readAsStringSync();
      expect(library,
          contains('aiSinhala && await V2EnginePreferences()'));
      expect(library, contains('aiSinhalaV2Enabled: aiSinhalaV2,'));
      expect(library, contains('allowAiSinhalaV2: aiSinhalaV2,'));
    });

    test('the kill switch is read only when AI Sinhala is on', () {
      expect(
        details,
        contains('final aiSinhalaV2Enabled =\n'
            '        aiSettingEnabled && '
            'await V2EnginePreferences().isV2EngineEnabled();'),
      );
    });

    test('routing receives the switch; the legacy argument is unchanged', () {
      expect(
        details,
        contains('        aiSinhalaEnabled: aiEnabled && !useLocalMediaBridge,\n'
            '        aiSinhalaV2Enabled: aiSinhalaV2Enabled,\n'),
      );
    });

    test('Windows skips the legacy blocking preflight only while V2 is on',
        () {
      expect(
        details,
        contains('final legacyWindowsAiPreflight = Platform.isWindows &&\n'
            '        aiSettingEnabled &&\n'
            '        !aiSinhalaV2Enabled &&\n'
            '        _legacyCompleteFileAiPreflightEnabled;'),
      );
    });

    test('MPV -> ExoPlayer fallback with AI Sinhala only while V2 is on', () {
      expect(details, contains('(!aiSettingEnabled || aiSinhalaV2Enabled) &&'));
      expect(details, contains('fallbackToExo: androidAutoFallbackToExo'));
      expect(details,
          contains('exoFallbackAllowsAiSinhalaV2: aiSinhalaV2Enabled'));
      expect(details,
          contains('allowAiSinhalaV2: exoFallbackAllowsAiSinhalaV2'));
    });

    test('ExoPlayer is told about V2 only from the switch', () {
      expect(details, contains('allowAiSinhalaV2: aiSinhalaV2Enabled,'));
      expect(details, contains('allowAiSinhalaV2: allowAiSinhalaV2,'));
      expect(exo, contains('this.allowAiSinhalaV2 = false,'));
      expect(
        exo,
        contains('if (widget.allowAiSinhalaV2) {\n'
            '      _aiV2FirstAttach = '
            '_attachAiV2IfEnabled(beforePlayback: true);'),
      );
    });
  });
}
