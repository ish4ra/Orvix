// When no Sinhala can come, the TV has to say why.
//
// The server's answer to a request it cannot serve counted as a passing
// hiccup, retried for as long as the video ran while the status chip read
// "preparing". A provider whose replies are of no use even ended as "ready".

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/local_ai_hosts.dart';
import '../support/real_wiring.dart';
import '../support/tv_playback.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalOrvixCloud cloud;
  late TvPlayback playback;

  setUp(() async {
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

  /// Answers every translation request with what [answer] says.
  void managed(void Function(WireRequest, HttpResponse) answer) =>
      cloud.functions['translate-subtitle-si'] = answer;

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
    await play(tester);
    await pumpUntilText(tester, 'සිංහල • retrying', rounds: 400);

    managed(lines(sinhalaFor));
    await pumpUntilText(tester, sinhalaFor(1), rounds: 400);
    expect(find.textContaining('retrying'), findsNothing);
  });

  playbackTest('a rate limit that does not pass is named', (tester) async {
    managed((request, response) {
      response.headers.set('retry-after', '1');
      replyJson(response,
          {'error': 'rate_limited', 'status': 429, 'retryAfterSeconds': 1},
          status: 429);
    });
    await play(tester);
    await pumpUntilText(tester, 'slowing down for the provider', rounds: 600);
  });

  playbackTest('replies without a usable line are not "ready"', (tester) async {
    managed(lines((id) => 'This is what they say, again ($id).'));
    await play(tester);
    await pumpUntilText(tester, 'some lines stay in English', rounds: 400);
    expect(find.textContaining('ready'), findsNothing);
  });
}
