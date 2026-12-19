import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('player exposes a persistent AI Sinhala switch and persists the preference', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    expect(player, contains('class _AiSinhalaSwitchTile'));
    expect(player, contains("title: const Text(\n          'AI Sinhala'"));
    expect(player, contains('AiSinhalaPreferencesService.setEnabled(enabled)'));
    expect(player, contains('_setAiSinhalaEnabledFromPlayer(value)'));
  });

  test('Windows AI startup preserves complete-file preflight and native-cue fallback', () {
    final details = File('lib/screens/details_screen.dart').readAsStringSync();
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    expect(
      details,
      contains('_legacyCompleteFileAiPreflightEnabled => true'),
    );

    final start = player.indexOf('Future<void> _open()');
    final end = player.indexOf('void _onPlaybackError', start);
    final open = player.substring(start, end);
    expect(open, contains('final useProgressiveNativeCueAi ='));
    expect(open, contains('await _activateProgressiveNativeCueAi();'));
    expect(open, contains('await widget.playback.player.play();'));
    expect(
      player,
      contains('Duration maxWait = const Duration(milliseconds: 6500)'),
    );
  });

  test('generated Sinhala track is rendered by the native player, not a live Flutter overlay', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    final start =
        player.indexOf('Future<void> _loadGeneratedAiSubtitleTrack()');
    final end =
        player.indexOf('Future<void> _restoreNativeSubtitleFallback()', start);
    final loader = player.substring(start, end);

    expect(loader, contains('mk.SubtitleTrack.uri('));
    expect(loader, contains("language: 'si'"));
    expect(loader, contains('await _setNativeSubtitleVisibility(true);'));
    expect(loader, contains('_aiDisplaySubtitle ='));
  });

  test('switching AI off removes generated state and restores the native subtitle', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    final start = player.indexOf(
      'Future<void> _setAiSinhalaEnabledFromPlayer(bool enabled)',
    );
    final end =
        player.indexOf('Future<void> _loadSubtitlePreferences()', start);
    final toggle = player.substring(start, end);

    expect(toggle, contains('_generatedAiSubtitlePath = null;'));
    expect(toggle, contains('_generatedAiSubtitleLabel = null;'));
    expect(toggle, contains('await _restoreNativeSubtitleFallback();'));
  });

  test('AI preparation overlay remains available for legacy complete-file operations', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    expect(player, contains('if (_error == null && _aiSubtitleLoading)'));
    // The ordinary startup overlay may be gated by both
    // !AI-loading and !playback-started. What matters here is that the actual
    // AI preparation overlay itself is still independent of playback state.
    const aiOverlay = 'if (_error == null && _aiSubtitleLoading)';
    expect(player, contains(aiOverlay));
    final aiOverlayIndex = player.indexOf(aiOverlay);
    final aiOverlayTail = player.substring(
      aiOverlayIndex,
      (aiOverlayIndex + 700).clamp(0, player.length),
    );
    expect(aiOverlayTail, isNot(contains('&& !_playbackStarted')));
  });

  test('seeking keeps the generated Sinhala SRT native renderer visible', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    final start = player.indexOf('void _afterSeek(Duration target)');
    final end = player.indexOf('Future<void> _toggleMute()', start);
    final seek = player.substring(start, end);

    expect(seek, contains('if (_generatedAiSubtitlePath != null)'));
    expect(seek, contains('unawaited(_setNativeSubtitleVisibility(true));'));
    expect(
      seek.indexOf('if (_generatedAiSubtitlePath != null)'),
      lessThan(seek.indexOf('_setNativeSubtitleVisibility(false)')),
    );
  });

  test('a failed translate-ahead pass waits before asking again', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();

    final start = player.indexOf('Future<void> _ensureAiTranslationNear(');
    final end =
        player.indexOf('Future<void> _ensureEnglishTimingTrack()', start);
    final ensure = player.substring(start, end);

    // The wait is checked before any request is made...
    final gate = ensure.indexOf(
      'if (retryAt != null && DateTime.now().isBefore(retryAt)) return;',
    );
    expect(gate, greaterThan(0));
    expect(
      gate,
      lessThan(ensure.indexOf('AiSinhalaSubtitleService.ensureTranslatedAround(')),
    );
    // ...and every failure, a quota limit included, sets the next one.
    expect(ensure, contains('_aiPrefetchRetryAt = DateTime.now().add('));
    expect(ensure, contains('AiSinhalaSubtitleService.translateAheadRetryDelay('));
    expect(ensure, contains('rateLimited: rateLimited,'));
    // The in-player menu says why Sinhala paused.
    expect(player, contains("_aiPrefetchIssue ??\n"));
  });

  test('a Sinhala line ends with its English cue on mpv', () {
    final player = File('lib/screens/player_screen.dart').readAsStringSync();
    final start =
        player.indexOf('Future<void> _pollNativeSubtitleClock() async {');
    final end = player.indexOf('void _acceptAutoSyncSample(int sample)', start);
    final poll = player.substring(start, end);

    final gap = poll.indexOf('if (startMs == null) {');
    expect(gap, greaterThan(0));
    final gapBranch = poll.substring(gap, poll.indexOf('return;', gap));
    expect(
      gapBranch,
      contains('if (_timingTrackIsText && !_liveAiFallback) {'),
    );
    expect(gapBranch, contains('_lastNativeSubtitleStartMs = null;'));
    expect(gapBranch, contains("setState(() => _aiDisplaySubtitle = '');"));
    // The live Windows path keeps its own authored-duration timing.
    expect(
      poll.indexOf('await _pollLiveExactTextEvents();'),
      lessThan(gap),
    );
  });

  test('Settings describes the English fallback and the V2 beta as they are',
      () {
    final settings =
        File('lib/screens/settings_screen.dart').readAsStringSync();

    // English is no longer hidden while Sinhala is missing.
    expect(
      settings,
      isNot(contains('remains selected but hidden as the live subtitle clock')),
    );
    expect(
      settings,
      contains('that English line stays on screen until its Sinhala is ready'),
    );
    expect(settings, contains('runs only while AI Sinhala is on'));
  });
}
