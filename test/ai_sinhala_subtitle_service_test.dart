import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/services/ai_sinhala_subtitle_service.dart';

AiPreparedSubtitle _prepared() => AiPreparedSubtitle(
      key: 'test:key',
      title: 'Test',
      sourceUrl: 'https://example.invalid/sub.srt',
      sourceMatch: 'test',
      cues: [
        AiSubtitleCue(
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 2),
          source: 'First line',
          translation: 'පළමු පෙළ',
        ),
        AiSubtitleCue(
          start: const Duration(seconds: 5),
          end: const Duration(seconds: 6),
          source: 'Second line',
        ),
        AiSubtitleCue(
          start: const Duration(seconds: 10),
          end: const Duration(seconds: 11),
          source: 'Third line',
          translation: 'තුන්වන පෙළ',
        ),
      ],
    );

void main() {
  test('subtitleAt never leaks source English for untranslated cues', () {
    final prepared = _prepared();

    expect(
      prepared.subtitleAt(const Duration(milliseconds: 1500)),
      'පළමු පෙළ',
    );
    expect(
      prepared.subtitleAt(const Duration(milliseconds: 5500)),
      isEmpty,
    );
    expect(
      prepared.subtitleAt(const Duration(seconds: 3)),
      isEmpty,
    );
  });

  test('cueIndexNear moves to the next cue after a seek into a gap', () {
    final prepared = _prepared();

    expect(prepared.cueIndexNear(const Duration(milliseconds: 1500)), 0);
    expect(prepared.cueIndexNear(const Duration(seconds: 3)), 1);
    expect(prepared.cueIndexNear(const Duration(milliseconds: 10500)), 2);
  });

  test('source cue matching tolerates subtitle punctuation differences', () {
    final prepared = _prepared();

    expect(prepared.matchSourceCue('First line!')?.source, 'First line');
    expect(prepared.matchSourceCue('Completely unrelated dialogue'), isNull);
  });

  test('substantial English dialogue must come back in Sinhala script', () {
    expect(
      AiSinhalaSubtitleService.isLikelySinhalaTranslation(
        'You are just going to walk out of here',
        'ඔයා මෙතනින් නිකම්ම යන්නද හදන්නේ?',
      ),
      isTrue,
    );
    expect(
      AiSinhalaSubtitleService.isLikelySinhalaTranslation(
        'You are just going to walk out of here',
        'You are just going to walk out of here',
      ),
      isFalse,
    );
    expect(
      AiSinhalaSubtitleService.isLikelySinhalaTranslation(
        'You are just going to walk out of here',
        '',
      ),
      isFalse,
    );
  });

  test('short names and interjections are not falsely rejected', () {
    expect(
      AiSinhalaSubtitleService.isLikelySinhalaTranslation(
        'Michael!',
        'Michael!',
      ),
      isTrue,
    );
    expect(
      AiSinhalaSubtitleService.isLikelySinhalaTranslation(
        'Oh no!',
        'අයියෝ!',
      ),
      isTrue,
    );
  });

  test('embedded ASS subtitles are parsed with timing, commas and style tags intact', () {
    const ass = r'''[Script Info]
Title: Test

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.20,0:00:03.40,Default,,0,0,0,,{\i1}Michael,\Ndon't move.
Dialogue: 0,0:00:04.00,0:00:05.50,Default,,0,0,0,,{\an8}[door slams]
''';

    final cues = AiSinhalaSubtitleService.parseSubtitleForTesting(ass);

    expect(cues, hasLength(2));
    expect(cues[0].start, const Duration(milliseconds: 1200));
    expect(cues[0].end, const Duration(milliseconds: 3400));
    expect(cues[0].source, "Michael,\ndon't move.");
    expect(cues[1].source, '[door slams]');
  });

  test('exact torrent external subtitle matcher keeps the selected episode', () {
    final matching =
        AiSinhalaSubtitleService.externalTorrentSubtitleMatchScoreForTesting(
      'Prison.Break.S01E01.720p.HDTV.x264-LOL.English.srt',
      'Prison.Break.S01E01.720p.HDTV.x264-LOL.mkv',
    );
    final wrongEpisode =
        AiSinhalaSubtitleService.externalTorrentSubtitleMatchScoreForTesting(
      'Prison.Break.S01E02.720p.HDTV.x264-LOL.English.srt',
      'Prison.Break.S01E01.720p.HDTV.x264-LOL.mkv',
    );
    final ambiguousPackSubtitle =
        AiSinhalaSubtitleService.externalTorrentSubtitleMatchScoreForTesting(
      'English.srt',
      'Prison.Break.S01E01.720p.HDTV.x264-LOL.mkv',
    );

    expect(matching, greaterThan(0));
    expect(wrongEpisode, lessThan(0));
    expect(ambiguousPackSubtitle, lessThan(0));
  });

  test('torrent external subtitle content must actually look English', () {
    const english = '''WEBVTT

00:00:01.000 --> 00:00:02.000
What are you doing here?

00:00:03.000 --> 00:00:04.000
You have to get out of here now.

00:00:05.000 --> 00:00:06.000
I know what you are trying to do.

00:00:07.000 --> 00:00:08.000
This is not the place for that.

00:00:09.000 --> 00:00:10.000
We should go before they come back.

00:00:11.000 --> 00:00:12.000
Where did you put the car?

00:00:13.000 --> 00:00:14.000
He was there with your brother.

00:00:15.000 --> 00:00:16.000
They will know when we leave.
''';

    const spanish = '''WEBVTT

00:00:01.000 --> 00:00:02.000
No puedo creer que estés aquí.

00:00:03.000 --> 00:00:04.000
Tenemos que salir de este lugar ahora.

00:00:05.000 --> 00:00:06.000
Ella dijo que vendría mañana.

00:00:07.000 --> 00:00:08.000
Nadie sabe dónde está el coche.

00:00:09.000 --> 00:00:10.000
Vamos antes de que regresen.

00:00:11.000 --> 00:00:12.000
Necesito hablar contigo primero.

00:00:13.000 --> 00:00:14.000
Todo esto parece muy extraño.

00:00:15.000 --> 00:00:16.000
Después podemos volver a casa.
''';

    expect(
      AiSinhalaSubtitleService.subtitleTextLooksEnglishForTesting(english),
      isTrue,
    );
    expect(
      AiSinhalaSubtitleService.subtitleTextLooksEnglishForTesting(spanish),
      isFalse,
    );
  });

  test('native ASS cue formatting does not break transcript matching', () {
    final prepared = AiPreparedSubtitle(
      key: 'ass-match',
      title: 'Test',
      sourceUrl: 'embedded.ass',
      sourceMatch: 'embedded-native-track',
      cues: [
        AiSubtitleCue(
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 3),
          source: "Michael,\ndon't move.",
        ),
      ],
    );

    final match = prepared.matchSourceCueRange(
      r"{\i1}Michael,\Ndon't move.",
    );
    expect(match?.index, 0);
  });

  group('transcript matching after a seek', () {
    // A long title: 900 cues, one every 4 s (about an hour). Every line has
    // its own words, so only the right cue can match.
    AiPreparedSubtitle longTitle() => AiPreparedSubtitle(
          key: 'long-title',
          title: 'Test',
          sourceUrl: 'embedded.srt',
          sourceMatch: 'embedded-native-track',
          cues: [
            for (var i = 0; i < 900; i++)
              AiSubtitleCue(
                start: Duration(seconds: i * 4),
                end: Duration(seconds: i * 4 + 3),
                source: 'alpha$i bravo$i charlie$i',
              ),
          ],
        );

    test('a line late in the title is found from the playback position', () {
      final prepared = longTitle();

      // Cue 700 plays at 46:40, far past the first 520 transcript cues.
      final match = prepared.matchSourceCueRange(
        'alpha700 bravo700 charlie700',
        near: const Duration(seconds: 2801),
      );

      expect(match?.index, 700);
      expect(match?.count, 1);
    });

    test('a transcript running ahead of the video is still in the window', () {
      final prepared = longTitle();

      // The video shows cue 700 about 40 s after the transcript says.
      final match = prepared.matchSourceCueRange(
        'alpha700 bravo700 charlie700',
        near: const Duration(seconds: 2840),
      );

      expect(match?.index, 700);
    });

    test('an exact line outside the window is recovered anywhere', () {
      final prepared = longTitle();

      final match = prepared.matchSourceCueRange(
        'alpha850 bravo850 charlie850',
        near: const Duration(minutes: 5),
      );

      expect(match?.index, 850);
    });

    test('an opening line still matches at the start', () {
      final prepared = longTitle();

      expect(
        prepared
            .matchSourceCueRange(
              'alpha10 bravo10 charlie10',
              near: const Duration(seconds: 41),
            )
            ?.index,
        10,
      );
      expect(
        prepared.matchSourceCueRange('alpha10 bravo10 charlie10')?.index,
        10,
      );
    });

    test('a previous match keeps priority over the position', () {
      final prepared = longTitle();

      final match = prepared.matchSourceCueRange(
        'alpha705 bravo705 charlie705',
        previousIndex: 700,
        near: Duration.zero,
      );

      expect(match?.index, 705);
    });

    test('the player passes its position to the matcher', () {
      final player = File('lib/screens/player_screen.dart').readAsStringSync();
      final start = player.indexOf(
        'Future<void> _handleEmbeddedSubtitleCue(List<String> lines)',
      );
      final end =
          player.indexOf('Future<void> _registerLiveTranslationFailure(', start);
      final handler = player.substring(start, end);

      expect(handler, contains('previousIndex: _nativeAiMatchIndex,'));
      expect(
        handler,
        contains('near: widget.playback.player.state.position,'),
      );
    });
  });

  group('translating ahead of playback', () {
    tearDown(() {
      AiSinhalaSubtitleService.debugTranslationOverride = null;
      AiSinhalaSubtitleService.clearPreparedCache();
    });

    AiPreparedSubtitle dialogue(String key, List<String> lines) =>
        AiPreparedSubtitle(
          key: key,
          title: 'Test',
          sourceUrl: 'embedded.srt',
          sourceMatch: 'embedded-native-track',
          cues: [
            for (var i = 0; i < lines.length; i++)
              AiSubtitleCue(
                start: Duration(seconds: i * 4),
                end: Duration(seconds: i * 4 + 3),
                source: lines[i],
              ),
          ],
        );

    test('a rejected line no longer costs the valid lines of its batch',
        () async {
      final requests = <List<String>>[];
      AiSinhalaSubtitleService.debugTranslationOverride = (body) async {
        final segments = (body['segments'] as List).cast<String>();
        requests.add(segments);
        return (
          status: 200,
          data: <String, Object?>{
            'translations': [
              // The AI keeps answering this lyric in English.
              for (final segment in segments)
                segment.startsWith('Sing along') ? segment : 'සිංහල $segment',
            ],
          },
        );
      };
      final prepared = dialogue('salvage', [
        'Where were you last night',
        'I was at the station all night',
        'Sing along with me now',
        'We have to go right now',
      ]);

      await AiSinhalaSubtitleService.ensureTranslatedAround(
        prepared,
        Duration.zero,
        lookBehind: 0,
        lookAhead: 10,
      );

      expect(prepared.isTranslatedAt(0), isTrue);
      expect(prepared.isTranslatedAt(1), isTrue);
      expect(prepared.isTranslatedAt(3), isTrue);
      expect(prepared.isTranslatedAt(2), isFalse);
      expect(prepared.keepsEnglishAt(2), isTrue);
      expect(prepared.cues[3].translation, 'සිංහල We have to go right now');
      // One request for the batch, then only the rejected line again.
      expect(requests, hasLength(3));
      expect(requests[1], ['Sing along with me now']);
      expect(requests[2], ['Sing along with me now']);

      // Later passes do not ask for that line again.
      await AiSinhalaSubtitleService.ensureTranslatedAround(
        prepared,
        Duration.zero,
        lookBehind: 0,
        lookAhead: 10,
      );
      expect(requests, hasLength(3));
    });

    test('an unusable batch does not stop the batches after it', () async {
      final requests = <int>[];
      AiSinhalaSubtitleService.debugTranslationOverride = (body) async {
        final segments = (body['segments'] as List).cast<String>();
        requests.add(segments.length);
        // The first, full batch always comes back one line short.
        final answered = segments.length == 36
            ? segments.sublist(1)
            : segments;
        return (
          status: 200,
          data: <String, Object?>{
            'translations': [
              for (final segment in answered) 'සිංහල $segment',
            ],
          },
        );
      };
      final prepared = dialogue('batches', [
        for (var i = 0; i < 40; i++) 'Line $i is spoken right here',
      ]);

      await expectLater(
        AiSinhalaSubtitleService.ensureTranslatedAround(
          prepared,
          Duration.zero,
          lookBehind: 0,
          lookAhead: 39,
        ),
        throwsA(
          isA<AiSubtitleException>()
              .having((error) => error.unusableBatch, 'unusableBatch', isTrue),
        ),
      );

      expect(requests, [36, 36, 36, 4]);
      for (var i = 36; i < 40; i++) {
        expect(prepared.isTranslatedAt(i), isTrue, reason: 'cue $i');
      }
      expect(prepared.isTranslatedAt(0), isFalse);
      // A wrong line count is retried later, not kept as English.
      expect(prepared.keepsEnglishAt(0), isFalse);
    });

    test('a failed pass waits longer each time, a quota limit a minute', () {
      Duration delay(int failures, {bool rateLimited = false}) =>
          AiSinhalaSubtitleService.translateAheadRetryDelay(
            failures: failures,
            rateLimited: rateLimited,
          );

      expect(delay(1), const Duration(seconds: 5));
      expect(delay(2), const Duration(seconds: 10));
      expect(delay(3), const Duration(seconds: 20));
      expect(delay(4), const Duration(seconds: 40));
      expect(delay(5), const Duration(minutes: 1));
      expect(delay(40), const Duration(minutes: 1));
      expect(delay(1, rateLimited: true), const Duration(minutes: 1));
    });

    test('a quota limit still stops at the first batch', () async {
      var requests = 0;
      AiSinhalaSubtitleService.debugTranslationOverride = (body) async {
        requests++;
        return (
          status: 429,
          data: <String, Object?>{'error': 'rate_limited'},
        );
      };
      final prepared = dialogue('quota', [
        for (var i = 0; i < 40; i++) 'Line $i is spoken right here',
      ]);

      await expectLater(
        AiSinhalaSubtitleService.ensureTranslatedAround(
          prepared,
          Duration.zero,
          lookBehind: 0,
          lookAhead: 39,
        ),
        throwsA(
          isA<AiSubtitleException>()
              .having((error) => error.rateLimited, 'rateLimited', isTrue),
        ),
      );
      expect(requests, 1);
    });

    test('complete-file translation stays all-or-nothing', () {
      final service = File('lib/services/ai_sinhala_subtitle_service.dart')
          .readAsStringSync();
      final start =
          service.indexOf('static Future<void> _translateIndicesResilient(');
      final end =
          service.indexOf('static Future<void> _translateMissingIndices(', start);
      final resilient = service.substring(start, end);

      expect(resilient, contains('await _translateIndices(prepared, indices);'));
      expect(resilient, isNot(contains('keepValidLines')));
      expect(
        service,
        contains('if (prepared.translatedCount != prepared.cues.length) {'),
      );
    });
  });
}
