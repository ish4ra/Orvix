// "Translate full subtitle before playing": the whole title is translated
// while the video waits. The controller, the resolver, the scheduler, the
// journal on disk and the hold are real; the subtitle sources, the
// translation service, the player's clock and time are not.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/acquire/media_context.dart';
import 'package:orvix/ai_subtitles/acquire/sources/cache_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/embedded_progressive_source.dart';
import 'package:orvix/ai_subtitles/acquire/sources/transcript_source.dart';
import 'package:orvix/ai_subtitles/ai_subtitle_controller.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/core/subtitle_timeline.dart';
import 'package:orvix/ai_subtitles/render/full_translation_hold.dart';
import 'package:orvix/ai_subtitles/schedule/full_translation.dart';
import 'package:orvix/ai_subtitles/schedule/session_state.dart';
import 'package:orvix/ai_subtitles/translate/provider_registry.dart';
import 'package:orvix/ai_subtitles/translate/validation/error_taxonomy.dart';
import 'package:orvix/ai_subtitles/v2_engine_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_playback_clock.dart';
import 'fakes/fake_transcript_source.dart';
import 'fakes/film_night.dart';
import 'fakes/manual_time_source.dart';
import 'fakes/scripted_provider.dart';

const _embedded = SourceIdentity(
  kind: 'embedded',
  locator: '2',
  timingTrust: TimingTrust.exact,
);
const _online = SourceIdentity(
  kind: 'addon',
  locator: 'OpenSubtitles v3:1',
  timingTrust: TimingTrust.unverified,
);

/// Two hours with a line every six seconds.
const _length = Duration(hours: 2);
final List<NormalizedCue> _film =
    dialogueCues(1190, spacing: const Duration(seconds: 6));

/// One evening in front of the TV: a session, and the wait before the film.
class _Evening {
  _Evening({
    this.film,
    this.root,
    Duration startsAt = Duration.zero,
    bool Function(ScriptedCall call, Duration now)? instead,
    List<TranscriptSource> Function(_Evening evening, AcquisitionRequest)?
        sources,
  }) {
    clock = FakePlaybackClock(time: time, position: startsAt);
    translator = streamingTranslator(
      time,
      firstLine: const Duration(seconds: 1),
      perLine: const Duration(milliseconds: 20),
      instead: (call, now) {
        busiest = math.max(busiest, translator.open.length);
        return instead?.call(call, now) ?? false;
      },
    );
    embedded = FakeTranscriptSource('embedded', tier: SourceTier.exact);
    addon = FakeTranscriptSource('addon',
        tier: SourceTier.fallback, trust: TimingTrust.unverified);
    controller = AiSubtitleController(
      preferences: V2EnginePreferences(),
      providerResolver: (_) async => ResolvedProvider(
        provider: translator,
        config: ProviderRegistry.orvixManaged,
      ),
      storeRoot: () async => root,
      timerFactory: manualTimers(time),
      monotonicNow: () => time.now,
      resolverTimerFactory: (delay, callback) =>
          time.schedule(delay, callback).cancel,
      transcriptSources: (request) =>
          sources?.call(this, request) ??
          <TranscriptSource>[
            if (request.storeRoot != null)
              CacheSource(root: request.storeRoot!, titleKey: request.titleKey),
            embedded,
            addon,
          ],
    )..attachClock(clock);
    addTearDown(controller.dispose);
  }

  final List<NormalizedCue>? film;
  final Directory? root;
  final ManualTimeSource time = ManualTimeSource();
  late final FakePlaybackClock clock;
  late final ScriptedProvider translator;
  late final FakeTranscriptSource embedded;
  late final FakeTranscriptSource addon;
  late final AiSubtitleController controller;
  late final FullTranslationHold hold;
  FullTranslationRelease? release;

  /// The most requests that were open at once.
  int busiest = 0;

  int get requests => translator.calls.length;

  int get linesSent =>
      translator.calls.fold(0, (sum, call) => sum + call.ids.length);

  Future<void> begin({
    bool wholeTitleFirst = true,
    bool waitsForEmbedded = true,
    Duration? mediaDuration = _length,
  }) async {
    await controller.startSession(
      mediaIdentity: 'tt0000042',
      wholeTitleFirst: wholeTitleFirst,
      media: MediaContext(
        mediaUrl: 'https://cdn.example.invalid/film.mkv',
        title: 'Film',
        releaseName: 'Film.2160p.mkv',
        mediaDuration: mediaDuration,
      ),
    );
    hold = FullTranslationHold(controller);
    addTearDown(hold.dispose);
    unawaited(hold.released.then((how) => release = how));
    // The store is looked at first, however long the disk takes for it.
    for (var i = 0; i < 500 && !embedded.opened && release == null; i++) {
      if (controller.fullTranslation.total > 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      if (!waitsForEmbedded) break;
    }
    await settle();
  }

  /// Lets files and futures finish.
  Future<void> settle() async {
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      await pumpEventQueue();
    }
  }

  /// Lets time pass until the wait is over. Saving takes real time, which the
  /// simulated one would run ahead of.
  Future<void> passUntilReleased() async {
    await pass(const Duration(minutes: 20),
        done: () => release != null || hold.progress.isDone);
    if (hold.progress.isDone) {
      await hold.released.timeout(const Duration(seconds: 5));
    }
    await pumpEventQueue();
  }

  /// Lets time pass until [done], or for [limit].
  Future<bool> pass(
    Duration limit, {
    bool Function()? done,
    Duration step = const Duration(milliseconds: 500),
  }) async {
    final end = time.now + limit;
    while (time.now < end) {
      if (done?.call() ?? false) return true;
      time.advance(step);
      await pumpEventQueue(times: 3);
    }
    return done?.call() ?? false;
  }

  /// The first [count] lines were read out of the video.
  void read(int count, {bool isComing = true, bool knowsLength = true}) {
    final all = film ?? _film;
    final isFinal = count >= all.length;
    embedded.emit(CueChunk(
      'embedded',
      cues: all.take(count).toList(),
      identity: _embedded,
      coveredFrom: Duration.zero,
      coveredTo: isFinal ? _length : all[count - 1].end,
      isFinal: isFinal,
      wholeTrackIsComing: isComing,
      mediaDuration: knowsLength ? _length : null,
    ));
  }

  void readAll() => read((film ?? _film).length);

  /// Every line on screen at [at], and whether all of them are in Sinhala.
  bool isSinhalaAt(Duration at) {
    final showing = controller.displayAt(at);
    return showing.isNotEmpty && showing.every((cue) => cue.isTranslated);
  }
}

/// Finished with everything but the saving.
class _SlowToSave extends AiSubtitleController {
  final Completer<void> saved = Completer<void>();

  @override
  FullTranslationProgress get fullTranslation => const FullTranslationProgress(
      isReading: false, isDone: true, translated: 1, total: 1);

  @override
  Future<void> flushTranslations() => saved.future;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Directory store() {
    final root = Directory.systemTemp.createTempSync('orvix_full_');
    addTearDown(() => root.deleteSync(recursive: true));
    return root;
  }

  /// Translations in the store.
  int savedLines(Directory root) => root
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.jsonl'))
      .fold(0, (sum, file) => sum + file.readAsLinesSync().length);

  test(
      'every line is translated and saved before the film starts, and jumping '
      'around for two hours needs no further request', () async {
    final e = _Evening(root: store());
    await e.begin();
    expect(e.hold.progress.headline, 'Finding & reading full subtitle…');
    e.readAll();

    final counts = <int>[];
    e.hold.addListener(() => counts.add(e.hold.progress.translated));
    await e.pass(const Duration(minutes: 1),
        done: () => e.hold.progress.translated > 300);
    expect(e.release, isNull, reason: 'the film waits');
    final part = e.hold.progress;
    expect(
        part.headline,
        'Translating full subtitle to Sinhala — '
        '${part.translated} / ${_film.length} lines (${part.percent}%)');
    expect(part.provider, 'Scripted');

    await e.passUntilReleased();
    await e.settle();
    expect(e.release, FullTranslationRelease.ready);
    expect(e.hold.progress.isDone, isTrue);
    expect(e.hold.progress.translated, _film.length);
    expect(counts, orderedEquals([...counts]..sort()),
        reason: 'the count never goes back');
    expect(e.busiest, greaterThan(1), reason: 'in parallel');
    expect(e.busiest, lessThanOrEqualTo(4), reason: 'but bounded');
    expect(e.linesSent, _film.length, reason: 'each line once');
    // On disk as well, not only in memory.
    expect(savedLines(e.root!), _film.length);

    final requests = e.requests;
    final random = math.Random(7);
    final notices = <String>{};
    e.clock.play();
    for (var jump = 0; jump < 400; jump++) {
      final line = _film[random.nextInt(_film.length)];
      e.clock.seek(line.start + const Duration(milliseconds: 200));
      expect(e.isSinhalaAt(e.clock.position), isTrue,
          reason: 'at ${e.clock.position}, at once');
      await e.pass(const Duration(seconds: 1));
      final notice = e.controller.notice;
      if (notice != null) notices.add(notice);
      expect(e.controller.snapshot.phase, AiSubtitleSessionPhase.ready);
    }
    expect(e.requests, requests, reason: 'nothing is asked for again');
    expect(notices, isEmpty, reason: 'and no word about it');
  });

  test('translation starts while the subtitle is still being read', () async {
    final e = _Evening();
    await e.begin();
    e.read(300);
    await e.pass(const Duration(seconds: 30));
    expect(e.hold.progress.isReading, isTrue);
    expect(e.hold.progress.headline, 'Finding & reading full subtitle…');
    expect(e.hold.progress.detail, contains('300 lines read'));
    expect(e.hold.progress.readShare, closeTo(0.25, 0.01));
    expect(e.hold.progress.translated, greaterThan(200));
    expect(e.release, isNull, reason: 'the rest of the film is missing');

    e.readAll();
    await e.passUntilReleased();
    expect(e.release, FullTranslationRelease.ready);
    expect(e.linesSent, _film.length);
    // A request costs the same with one line as with forty.
    expect(e.requests, lessThan(60));
  });

  test('a film that is resumed is translated from there on, then the start',
      () async {
    final e = _Evening(startsAt: const Duration(hours: 1));
    await e.begin();
    e.readAll();
    await e.pass(const Duration(seconds: 2));
    expect(e.translator.calls.first.cueNumbers.first, greaterThan(595));
    await e.passUntilReleased();
    expect(e.release, FullTranslationRelease.ready);
    expect(e.isSinhalaAt(_film.first.start), isTrue);
  });

  test('cancelled at 40%, it goes on from 40% the next time', () async {
    final root = store();
    final first = _Evening(root: root);
    await first.begin();
    first.readAll();
    await first.settle();
    await first.pass(const Duration(minutes: 10),
        done: () => first.hold.progress.percent >= 40);
    final had = first.hold.progress.translated;
    expect(had, lessThan(_film.length));
    first.hold.cancel();
    await first.settle();
    expect(first.release, FullTranslationRelease.cancelled);
    final open = first.translator.open;
    first.controller.dispose();
    expect(open.every((call) => call.cancelled), isTrue,
        reason: 'no request is left running');
    final before = first.requests;
    await first.pass(const Duration(minutes: 1));
    expect(first.requests, before);
    // What was translated is still written after the player has closed.
    for (var i = 0; i < 500 && savedLines(root) < had; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(savedLines(root), had);

    final second = _Evening(root: root);
    await second.begin();
    // The film's lines come from the store; nothing is read again.
    await second.passUntilReleased();
    expect(second.release, FullTranslationRelease.ready);
    expect(second.embedded.opened, isFalse);
    expect(second.linesSent, lessThanOrEqualTo(_film.length - had));
    expect(second.linesSent, greaterThan(0));
  });

  test('a film that is fully translated starts at once, without the screen',
      () async {
    final root = store();
    final first = _Evening(root: root);
    await first.begin();
    first.readAll();
    await first.settle();
    await first.passUntilReleased();
    await first.settle();
    expect(first.release, FullTranslationRelease.ready);
    first.controller.dispose();

    final second = _Evening(root: root);
    final watch = Stopwatch()..start();
    await second.begin();
    var wasVisible = false;
    second.hold.addListener(() => wasVisible |= second.hold.isVisible);
    final release = await second.hold.released;
    expect(release, FullTranslationRelease.ready);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    expect(wasVisible, isFalse);
    expect(second.requests, 0);
    expect(second.embedded.opened, isFalse);
    expect(second.isSinhalaAt(_film[700].start), isTrue);
  });

  group('when the service', () {
    test('has no requests left today: it says so, and the viewer decides',
        () async {
      var lines = 0;
      final e = _Evening(instead: (call, _) {
        if (lines + call.ids.length > 500) {
          call.fail(ErrorClass.dailyQuota);
          return true;
        }
        lines += call.ids.length;
        return false;
      });
      await e.begin();
      e.readAll();
      await e.pass(const Duration(minutes: 5),
          done: () => e.hold.progress.isStopped);
      // Batches that were on their way still arrive.
      await e.pass(const Duration(seconds: 10));
      final progress = e.hold.progress;
      expect(progress.isStopped, isTrue);
      expect(progress.headline, 'Daily translation limit reached');
      expect(progress.detail,
          contains('${progress.translated} of ${_film.length} lines'));
      expect(progress.translated, greaterThan(300));
      final requests = e.requests;
      await e.pass(const Duration(minutes: 5));
      expect(e.release, isNull, reason: 'it never decides by itself');
      expect(e.requests - requests, lessThan(3));

      e.hold.playNow();
      await e.settle();
      expect(e.release, FullTranslationRelease.early);
      expect(e.isSinhalaAt(_film[10].start), isTrue);
      expect(
          e.controller.displayAt(_film.last.start).single.isTranslated, isFalse,
          reason: 'English where there is no Sinhala');
    });

    test('needs a key: it says so', () async {
      final e = _Evening(instead: (call, _) {
        call.fail(ErrorClass.auth);
        return true;
      });
      await e.begin();
      e.readAll();
      await e.pass(const Duration(minutes: 1),
          done: () => e.hold.progress.isStopped);
      expect(e.hold.progress.headline, 'Translation needs a sign-in or key');
      expect(e.release, isNull);
    });

    test('is limited or offline for a while: it goes on by itself', () async {
      final e = _Evening(instead: (call, now) {
        if (now.inSeconds < 5 || now.inSeconds > 40) return false;
        call.fail(
            now.inSeconds < 20 ? ErrorClass.rateLimited : ErrorClass.offline);
        return true;
      });
      await e.begin();
      e.readAll();
      await e.passUntilReleased();
      expect(e.release, FullTranslationRelease.ready);
      expect(e.hold.progress.translated, _film.length);
    });
  });

  test('"Play now" starts the film, and the rest follows while it plays',
      () async {
    final e = _Evening();
    await e.begin();
    e.readAll();
    await e.pass(const Duration(seconds: 4));
    expect(e.hold.progress.isDone, isFalse);
    e.hold.playNow();
    await e.settle();
    expect(e.release, FullTranslationRelease.early);
    expect(e.controller.isPreparing, isFalse);
    e.clock.play();
    await e.pass(const Duration(minutes: 5),
        done: () => e.controller.fullTranslation.isDone);
    expect(e.controller.fullTranslation.isDone, isTrue);
    expect(e.linesSent, _film.length);
  });

  group('the English subtitle', () {
    test('is the one inside the video, even if another one is there first',
        () async {
      final e = _Evening();
      await e.begin();
      expect(e.embedded.opened, isTrue);
      expect(e.addon.opened, isFalse, reason: 'the video is asked first');
      e.read(50);
      await e.pass(const Duration(minutes: 2));
      expect(e.addon.opened, isFalse, reason: 'and it delivers');
      e.readAll();
      await e.passUntilReleased();
      expect(e.release, FullTranslationRelease.ready);
    });

    test('comes from the internet when the video has none', () async {
      final e = _Evening();
      await e.begin();
      e.embedded.emit(const SourceFailed('embedded',
          reason: 'no text track', notFound: true));
      await e.settle();
      await e.pass(const Duration(seconds: 15), done: () => e.addon.opened);
      e.addon.emit(FullTranscript('addon', cues: _film, identity: _online));
      await e.passUntilReleased();
      expect(e.release, FullTranslationRelease.ready);
      expect(e.linesSent, _film.length);
    });

    test('is nowhere: it says so', () async {
      final e = _Evening();
      await e.begin();
      e.embedded.emit(const SourceFailed('embedded',
          reason: 'no text track', notFound: true));
      await e.settle();
      await e.pass(const Duration(seconds: 15), done: () => e.addon.opened);
      e.addon
          .emit(const SourceFailed('addon', reason: 'nothing', notFound: true));
      await e.addon.finish();
      await e.embedded.finish();
      await e.pass(const Duration(seconds: 30));
      expect(e.hold.progress.foundNoSubtitle, isTrue);
      expect(e.hold.progress.headline, 'No English subtitle found');
      expect(e.release, isNull);
      expect(e.requests, 0);
    });

    test('that can only be read with the whole video is read to its end',
        () async {
      final film = dialogueCues(200, spacing: const Duration(seconds: 6));
      final e = _Evening(
        film: film,
        sources: (e, request) => <TranscriptSource>[
          EmbeddedProgressiveSource(
            backends: [FilmReader(e.time, film, speed: (_) => 20)],
            playhead: request.playhead,
            wantsWholeTrack: request.wantsWholeTrack,
            monotonicNow: () => e.time.now,
            delay: (delay, cancel) => simulatedWait(e.time, delay, cancel),
            isIos: () => false,
          ),
        ],
      );
      await e.begin(waitsForEmbedded: false);
      await e.passUntilReleased();
      expect(e.release, FullTranslationRelease.ready,
          reason: 'the film never played, so its position never moved');
      expect(e.hold.progress.translated, film.length);
      expect(e.linesSent, film.length);
    });

    test(
        'with better timing is taken after the end only if its lines are the '
        'same', () async {
      final e = _Evening();
      await e.begin();
      e.embedded.emit(const SourceFailed('embedded',
          reason: 'no text track', notFound: true));
      await e.settle();
      await e.pass(const Duration(seconds: 15), done: () => e.addon.opened);
      e.addon.emit(FullTranscript('addon', cues: _film, identity: _online));
      await e.passUntilReleased();
      final requests = e.requests;
      e.addon.emit(FullTranscript('addon',
          cues: [
            for (final cue in _film)
              cue.copyWith(lines: [CueLine('Other words: ${cue.text}')]),
          ],
          identity: _online));
      e.clock.play();
      await e.pass(const Duration(minutes: 2));
      expect(e.requests, requests);
      expect(e.isSinhalaAt(_film[40].start), isTrue);
    });
  });

  for (final (what, endOfTrack) in <(String, void Function(_Evening))>[
    ('breaks off', (e) => unawaited(e.embedded.finish())),
    ('has no known length', (e) {}),
  ]) {
    test('a subtitle that $what: what there is gets translated, and it says so',
        () async {
      final e = _Evening();
      final knowsLength = what == 'breaks off';
      await e.begin(mediaDuration: knowsLength ? _length : null);
      e.read(130, knowsLength: knowsLength);
      await e.settle();
      endOfTrack(e);
      await e.pass(const Duration(seconds: 40), done: () => e.addon.opened);
      expect(e.addon.opened, isTrue, reason: 'others are asked for the rest');
      e.addon
          .emit(const SourceFailed('addon', reason: 'nothing', notFound: true));
      await e.addon.finish();
      await e.pass(const Duration(minutes: 3),
          done: () => e.hold.progress.isStopped);
      final progress = e.hold.progress;
      expect(progress.isStopped, isTrue);
      expect(progress.headline, 'Only a part of the subtitle could be read');
      expect(progress.detail, startsWith('130 of 130 lines are ready.'));
      expect(e.release, isNull);
      e.hold.playNow();
      await e.settle();
      expect(e.release, FullTranslationRelease.early);
      expect(e.isSinhalaAt(_film[129].start), isTrue);
    });
  }

  test('coming back while the last lines are saved does not cut that short',
      () async {
    final e = _SlowToSave();
    addTearDown(e.dispose);
    final hold = FullTranslationHold(e);
    addTearDown(hold.dispose);
    FullTranslationRelease? release;
    unawaited(hold.released.then((how) => release = how));
    await pumpEventQueue();
    hold.didChangeAppLifecycleState(AppLifecycleState.paused);
    hold.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(release, isNull);
    e.saved.complete();
    await pumpEventQueue();
    expect(release, FullTranslationRelease.ready);
  });

  test('a refused line that comes twice in a better subtitle is not new work',
      () async {
    final film = dialogueCues(60, spacing: const Duration(seconds: 6));
    final e = _Evening(film: film);
    await e.begin();
    e.readAll();
    await e.passUntilReleased();
    final scheduler = e.controller.scheduler!;
    SubtitleTimeline twice(NormalizedCue cue) => SubtitleTimeline([
          ...film,
          cue.copyWith(
              start: const Duration(hours: 1),
              end: const Duration(hours: 1, seconds: 2)),
        ]);
    expect(scheduler.hasLinesOf(SubtitleTimeline(film)), isTrue);
    expect(scheduler.hasLinesOf(twice(film.first)), isTrue,
        reason: 'its translation is known');

    final refusing = _Evening(
      film: film,
      instead: (call, _) {
        for (final item in call.request.items) {
          if (item.english != film.first.text) call.item(item.id);
        }
        call.close();
        return true;
      },
    );
    await refusing.begin();
    refusing.readAll();
    await refusing.passUntilReleased();
    final other = refusing.controller.scheduler!;
    expect(other.isWholeTitleDone, isTrue);
    expect(other.translatedCueCount, film.length - 1);
    expect(other.hasLinesOf(SubtitleTimeline(film)), isTrue);
    expect(other.hasLinesOf(twice(film.first)), isFalse);
  });

  test('the film does not start behind another app', () async {
    addTearDown(() =>
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    final e = _Evening();
    await e.begin();
    e.readAll();
    await e.pass(const Duration(seconds: 2));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await e.pass(const Duration(minutes: 10));
    expect(e.hold.progress.isDone, isTrue);
    expect(e.release, isNull);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await e.settle();
    expect(e.release, FullTranslationRelease.ready);
  });

  test('says so when nothing moves for a long time', () async {
    final e = _Evening();
    await e.begin();
    final hold = FullTranslationHold(
      e.controller,
      showAfter: Duration.zero,
      slowAfter: const Duration(milliseconds: 20),
    );
    addTearDown(hold.dispose);
    expect(hold.isSlow, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(hold.isVisible, isTrue);
    expect(hold.isSlow, isTrue);
    e.read(40);
    await e.settle();
    expect(hold.isSlow, isFalse);
  });

  test('off, a session is the one it always was', () async {
    AcquisitionRequest? asked;
    final e = _Evening(sources: (e, request) {
      asked = request;
      return <TranscriptSource>[e.embedded, e.addon];
    });
    await e.begin(wholeTitleFirst: false);
    expect(e.controller.isPreparing, isFalse);
    expect(asked!.wantsWholeTrack, isNull);
    e.readAll();
    await e.pass(const Duration(minutes: 3));
    // Orvix Managed: ten minutes ahead, never the whole title.
    expect(e.linesSent, inInclusiveRange(80, 200));
    expect(e.controller.fullTranslation.isDone, isFalse);
  });

  test('the option is off until it is turned on, and is remembered', () async {
    final preferences = V2EnginePreferences();
    expect(V2EnginePreferences.pretranslateFullKey,
        'orvix_ai_sub_v2_pretranslate_full_v1');
    expect(await preferences.isPretranslateFullEnabled(), isFalse);
    expect((await preferences.load()).pretranslateFull, isFalse);
    SharedPreferences.setMockInitialValues(
        <String, Object>{V2EnginePreferences.pretranslateFullKey: true});
    expect(await V2EnginePreferences().isPretranslateFullEnabled(), isTrue);
    expect((await V2EnginePreferences().load()).pretranslateFull, isTrue);
  });
}
