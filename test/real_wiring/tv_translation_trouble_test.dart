// When no Sinhala can come, the TV has to say why.
//
// The server's answer to a request it cannot serve counted as a passing
// hiccup, retried for as long as the video ran while the status chip read
// "preparing". A provider whose replies are of no use even ended as "ready".
//
// Trouble that may pass is only worth interrupting the film for once there
// has been no Sinhala for half a minute, and then once.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';
import '../support/tv_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalOrvixCloud cloud;
  late TvPlayback playback;
  late int asked;

  setUp(() async {
    asked = 0;
    final internet = await LocalInternet.start();
    cloud = LocalOrvixCloud(internet)..subtitleHosts();
    LocalOpenSubtitles(internet, srt: englishSrt(cues: 100));
    playback = TvPlayback(internet);
  });

  Future<void> play(WidgetTester tester) async {
    await tester.runAsync(() async {
      await TestDevice.tv().start();
      await TestDevice.tv().signIn();
      await TvPlayback.turnOnAiSinhalaV2();
    });
    await playback.open(tester);
  }

  /// Plays until the first lines were sent to be translated.
  Future<void> playUntilAsked(WidgetTester tester) async {
    await play(tester);
    await pumpUntil(tester, () => asked > 0,
        reason: 'a translation was asked for', rounds: 600);
  }

  /// Answers every translation request with what [answer] says.
  void managed(void Function(WireRequest, HttpResponse) answer) =>
      cloud.functions['translate-subtitle-si'] = (request, response) {
        asked++;
        answer(request, response);
      };

  /// Every line as the server streams it, with [sinhala] for item `id`.
  void Function(WireRequest, HttpResponse) lines(
          String Function(int) sinhala) =>
      (request, response) {
        final items = (request.json as Map)['items'] as List;
        replyText(
          response,
          [
            for (final item in items.cast<Map>())
              'data: ${item['id']}|${sinhala(int.parse('${item['id']}'))}\n\n',
            'data: [DONE]\n\n',
          ].join(),
          type: 'text/event-stream',
        );
      };

  playbackTest('a server without its quota storage asks for an own key',
      (tester) async {
    cloud.managedWithoutQuotaStorage();
    await play(tester);
    await pumpUntilText(tester, 'add your own AI key in Settings', rounds: 400);
  });

  playbackTest('a failing server: says so, and goes on when it is back',
      (tester) async {
    managed((request, response) =>
        replyJson(response, {'error': 'translation_unavailable'}, status: 503));
    await playUntilAsked(tester);
    await watchFor(tester, seconds: 20);
    expect(find.textContaining('retrying'), findsNothing);
    await watchFor(tester, seconds: 12);
    expect(find.text('සිංහල • retrying'), findsOneWidget);
    await watchFor(tester, seconds: 10);
    expect(find.textContaining('retrying'), findsNothing);

    managed(lines(sinhalaFor));
    await watchFor(tester, seconds: 60);
    expect(find.text(sinhalaFor(1)), findsOneWidget);
    expect(find.textContaining('සිංහල •'), findsNothing);
  });

  playbackTest('trouble that is over is not named any more', (tester) async {
    managed((request, response) =>
        replyJson(response, {'error': 'translation_unavailable'}, status: 503));
    await playUntilAsked(tester);
    await watchFor(tester, seconds: 20);
    managed(lines(sinhalaFor));
    for (var i = 0; i < 60; i++) {
      await watchFor(tester, seconds: 1);
      expect(find.textContaining('retrying'), findsNothing);
    }
    expect(find.text(sinhalaFor(1)), findsOneWidget);
  });

  playbackTest('a rate limit that does not pass is named', (tester) async {
    managed((request, response) {
      response.headers.set('retry-after', '1');
      replyJson(response,
          {'error': 'rate_limited', 'status': 429, 'retryAfterSeconds': 1},
          status: 429);
    });
    await playUntilAsked(tester);
    await watchFor(tester, seconds: 32);
    expect(find.text('සිංහල • slowing down for the provider'), findsOneWidget);
  });

  playbackTest('replies without a usable line are not "ready"', (tester) async {
    managed(lines((id) => 'This is what they say, again ($id).'));
    await playUntilAsked(tester);
    await watchFor(tester, seconds: 32);
    expect(find.text('සිංහල • some lines stay in English'), findsOneWidget);
    expect(find.textContaining('ready'), findsNothing);
  });
}
