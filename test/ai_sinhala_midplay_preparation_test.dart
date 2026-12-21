import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/widgets/player_loading_overlay.dart';

void main() {
  group('AI Sinhala preparing while the video plays', () {
    late String player;

    setUpAll(() {
      player = File('lib/screens/player_screen.dart').readAsStringSync();
    });

    testWidgets('the status card shows progress and lets taps through',
        (tester) async {
      var pressed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Positioned.fill(
                  child: TextButton(
                    onPressed: () => pressed++,
                    child: const SizedBox.expand(),
                  ),
                ),
                const AiSinhalaPreparingCard(
                  detail: 'English subtitle track found. '
                      'Preparing the first Sinhala buffer…',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Preparing AI Sinhala'), findsOneWidget);
      expect(
        find.text(
          'English subtitle track found. Preparing the first Sinhala buffer…',
        ),
        findsOneWidget,
      );

      // A tap on the card reaches the player control under it.
      await tester.tap(find.text('Preparing AI Sinhala'), warnIfMissed: false);
      expect(pressed, 1);

      // Nothing in the card can take keyboard or DPAD focus.
      expect(
        find.descendant(
          of: find.byType(AiSinhalaPreparingCard),
          matching: find.byType(ExcludeFocus),
        ),
        findsOneWidget,
      );
    });

    test('only startup and complete-file preparation cover the video', () {
      expect(
        player,
        contains(
          'bool get _aiPreparingOverPlayback =>\n'
          '      _aiSubtitleLoading && _playbackStarted && '
          '!_aiPreparationHoldsPlayback;',
        ),
      );
      expect(
        player,
        contains(
          'if (_error == null && _aiSubtitleLoading)\n'
          '                  _aiPreparingOverPlayback\n'
          '                      ? _aiPreparationStatusCard()\n'
          '                      : PlayerLoadingOverlay(',
        ),
      );
      // The buffering spinner still shows while Sinhala gets ready.
      expect(
        player,
        contains('(!_aiSubtitleLoading || _aiPreparingOverPlayback) &&'),
      );
    });

    test('choosing an online subtitle for AI Sinhala still holds playback',
        () {
      final start = player.indexOf(
        'Future<void> _activateAiSinhalaFromOnlineSubtitle(',
      );
      final end = player.indexOf('Future<void> _showOnlineSubtitles()', start);
      final online = player.substring(start, end);

      expect(online, contains('await widget.playback.player.pause();'));
      final hold = online.indexOf('_aiPreparationHoldsPlayback = true;');
      expect(hold, greaterThan(0));
      expect(
        hold,
        lessThan(online.indexOf('_transitionAi(AiSinhalaRuntimeMode.preparing);')),
      );
      expect(
        online,
        contains('} finally {\n      _aiPreparationHoldsPlayback = false;'),
      );
      // No other path holds playback.
      expect(
        '_aiPreparationHoldsPlayback = true;'.allMatches(player),
        hasLength(1),
      );
    });

    test('the first Sinhala lines are the ones at the playback position', () {
      final start = player.indexOf('Future<bool> _prepareBufferedNativeCueAi({');
      final end =
          player.indexOf('Future<bool> _activateProgressiveNativeCueAi({', start);
      final prepare = player.substring(start, end);

      expect(
        prepare,
        contains(
          'await AiSinhalaSubtitleService.ensureTranslatedAround(\n'
          '        prepared,\n'
          '        widget.playback.player.state.position,\n'
          '        lookBehind: 0,\n'
          '        lookAhead: 36,\n',
        ),
      );
      expect(prepare, isNot(contains('        Duration.zero,\n')));
    });

    test('the in-player menu does not promise a pause that never happens',
        () {
      expect(
        player,
        contains("'Preparing • the video keeps playing meanwhile'"),
      );
      expect(
        player,
        contains('The video keeps playing meanwhile.'),
      );
    });
  });
}
