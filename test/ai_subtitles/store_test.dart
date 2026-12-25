import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/ai_subtitles/core/normalized_cue.dart';
import 'package:orvix/ai_subtitles/core/source_identity.dart';
import 'package:orvix/ai_subtitles/store/cache_index.dart';
import 'package:orvix/ai_subtitles/store/source_cache.dart';
import 'package:orvix/ai_subtitles/store/store_files.dart';
import 'package:orvix/ai_subtitles/store/translation_journal.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('orvix_ai_store_');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<TranslationJournal> openJournal({
    String model = 'm1hash000000',
    String prompt = 'p1',
    bool older = false,
    int Function()? clock,
  }) =>
      TranslationJournal.open(
        root: root,
        titleKey: 'movie-tt1',
        target: 'si',
        providerModelHash: model,
        promptVersion: prompt,
        includeOlderVersions: older,
        clock: clock ?? () => 1000,
      );

  group('contextHash', () {
    test('uses only the last two normalized cues and is deterministic', () {
      final a =
          contextHash(<String>['zero', 'Hello  there', 'General\tKenobi']);
      final b = contextHash(<String>['other', 'Hello there', 'General Kenobi']);
      expect(a, b);
      expect(a, hasLength(12));
      expect(contextHash(const <String>[]), contextHash(const <String>[]));
      expect(contextHash(<String>['a', 'b']),
          isNot(contextHash(<String>['b', 'a'])));
    });
  });

  group('TranslationJournal', () {
    test('appends batches and reloads them', () async {
      final journal = await openJournal();
      await journal.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'k1', contextHash: 'c1', sinhala: 'ආයුබෝවන්'),
        JournalEntry(textKey: 'k2', contextHash: 'c2', sinhala: 'ශ්‍රී ලංකාව'),
      ]);
      await journal.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'k3', contextHash: 'c3', sinhala: 'ක්‍රමය'),
      ]);
      expect(
          journal.file.path, endsWith('movie-tt1/tm.si.m1hash000000.p1.jsonl'));

      final lines = await journal.file.readAsLines();
      expect(lines, hasLength(3));
      expect(jsonDecode(lines.first),
          <String, Object>{'k': 'k1', 'c': 'c1', 'si': 'ආයුබෝවන්', 't': 1000});

      final reloaded = await openJournal();
      expect(reloaded.length, 3);
      expect(reloaded.skippedLines, 0);
      expect(reloaded.lookup('k2', 'c2')!.sinhala, 'ශ්‍රී ලංකාව');
      expect(reloaded.lookup('k2', 'c2')!.sinhala, contains('‍'));
    });

    test('recovers from a torn trailing line without losing earlier entries',
        () async {
      final journal = await openJournal();
      await journal.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'k1', contextHash: 'c1', sinhala: 'එක'),
        JournalEntry(textKey: 'k2', contextHash: 'c2', sinhala: 'දෙක'),
      ]);
      // Simulate a crash in the middle of the next append.
      await journal.file
          .writeAsString('{"k":"k3","c":"c3","si":"තු', mode: FileMode.append);

      final reloaded = await openJournal();
      expect(reloaded.length, 2);
      expect(reloaded.skippedLines, 1);
      expect(reloaded.lookup('k1', 'c1')!.sinhala, 'එක');
      expect(reloaded.lookup('k3', 'c3'), isNull);

      // The torn bytes are gone, so the next record starts on a clean line.
      await reloaded.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'k3', contextHash: 'c3', sinhala: 'තුන'),
      ]);
      final again = await openJournal();
      expect(again.length, 3);
      expect(again.skippedLines, 0);
      expect(again.lookup('k3', 'c3')!.sinhala, 'තුන');
    });

    test('keeps a complete last record that only lacks its newline', () async {
      final journal = await openJournal();
      await journal.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'k1', contextHash: 'c1', sinhala: 'එක'),
      ]);
      await journal.file.writeAsString('{"k":"k2","c":"c2","si":"දෙක","t":5}',
          mode: FileMode.append);
      final reloaded = await openJournal();
      expect(reloaded.length, 2);
      await reloaded.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'k3', contextHash: 'c3', sinhala: 'තුන'),
      ]);
      expect(await reloaded.file.readAsLines(), hasLength(3));
    });

    test('skips corrupt lines in the middle', () async {
      final journal = await openJournal();
      await journal.file.writeAsString(
        '{"k":"k1","c":"c1","si":"එක","t":1}\n'
        'not json\n'
        '{"k":"","c":"c","si":"x"}\n'
        '{"k":"k2","c":"c2","si":"දෙක","t":2}\n',
      );
      final reloaded = await openJournal();
      expect(reloaded.length, 2);
      expect(reloaded.skippedLines, 2);
    });

    test('prefers the exact context, then falls back to the text key',
        () async {
      final journal = await openJournal();
      await journal.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'run', contextHash: 'race', sinhala: 'දුවන්න'),
        JournalEntry(
            textKey: 'run', contextHash: 'code', sinhala: 'ධාවනය කරන්න'),
      ]);
      final exact = journal.lookup('run', 'race')!;
      expect(exact.match, JournalMatch.exact);
      expect(exact.sinhala, 'දුවන්න');

      final fallback = journal.lookup('run', 'unseen-context')!;
      expect(fallback.match, JournalMatch.textOnly);
      expect(fallback.sinhala, 'ධාවනය කරන්න');

      expect(journal.lookup('walk', 'race'), isNull);
    });

    test('reads older model and prompt journals only when asked', () async {
      final old = await openJournal(model: 'oldmodel0000', prompt: 'p0');
      await old.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'k1', contextHash: 'c1', sinhala: 'පරණ එක'),
        JournalEntry(textKey: 'k2', contextHash: 'c2', sinhala: 'පරණ දෙක'),
      ]);

      final without = await openJournal();
      expect(without.lookup('k1', 'c1'), isNull);

      final withOlder = await openJournal(older: true);
      await withOlder.commitBatch(const <JournalEntry>[
        JournalEntry(textKey: 'k2', contextHash: 'c2', sinhala: 'අලුත් දෙක'),
      ]);
      expect(withOlder.lookup('k1', 'c1')!.match, JournalMatch.olderExact);
      expect(
          withOlder.lookup('k1', 'other')!.match, JournalMatch.olderTextOnly);
      // The current journal always wins over an older one.
      expect(withOlder.lookup('k2', 'c2')!.sinhala, 'අලුත් දෙක');
      expect(withOlder.lookup('k2', 'c2')!.match, JournalMatch.exact);

      // Older journals are never written to.
      expect(await old.file.readAsLines(), hasLength(2));
    });

    test('rejects unsafe path segments', () {
      expect(
        () => TranslationJournal.open(
          root: root,
          titleKey: '../escape',
          target: 'si',
          providerModelHash: 'h',
          promptVersion: 'p',
        ),
        throwsArgumentError,
      );
      expect(isSafePathSegment(titleKeyFor('movie:tt0111161')), isTrue);
      expect(titleKeyFor('series:1399:1:3'), startsWith('series-1399-1-3-'));
    });
  });

  group('SourceCache', () {
    test('round-trips cues, flags, dash structure, ZWJ and alignment',
        () async {
      final cache = SourceCache(root);
      final cues = <NormalizedCue>[
        NormalizedCue(
          start: const Duration(milliseconds: 1500),
          end: const Duration(milliseconds: 3200),
          lines: const <CueLine>[
            CueLine('Who is there?', speakerDash: true),
            CueLine('Me.', speakerDash: true),
          ],
          flags: const CueFlags(italicAll: true, top: true),
        ),
        NormalizedCue(
          start: const Duration(seconds: 4),
          end: const Duration(seconds: 6),
          lines: const <CueLine>[CueLine('ශ්‍රී ලංකා ♪')],
          flags: const CueFlags(lyrics: true, sign: true, sdhOnly: true),
        ),
      ];
      const identity = SourceIdentity(kind: 'file', locator: 'a.srt');
      final id = identity.transcriptId(cues);
      final entry = SourceCacheEntry(
        transcriptId: id,
        cues: cues,
        timingTrust: TimingTrust.aligned,
        alignment: const AlignmentParams(
          offset: Duration(milliseconds: -1250),
          scale: 1.001,
          medianResidual: Duration(milliseconds: 80),
          anchorCount: 12,
        ),
        sourceKind: identity.kind,
        sourceLocator: identity.locator,
      );
      await cache.save('movie-tt1', entry);

      final dir = Directory('${root.path}/movie-tt1/sources');
      final names =
          await dir.list().map((e) => e.uri.pathSegments.last).toList();
      expect(names, <String>['$id.json'], reason: 'no temp files left behind');

      final loaded = (await cache.load('movie-tt1', id))!;
      expect(loaded.cues, cues);
      expect(loaded.cues.first.lines.first.speakerDash, isTrue);
      expect(loaded.cues.last.text, contains('‍'));
      expect(loaded.timingTrust, TimingTrust.aligned);
      expect(loaded.alignment, entry.alignment);
      expect(loaded.sourceLocator, 'a.srt');
      expect(loaded.isWhole, isTrue);
      expect(identity.transcriptId(loaded.cues), id);

      // Older versions also saved tracks that they had read in part, and did
      // not say so.
      final file = File('${dir.path}/$id.json');
      final json = jsonDecode(await file.readAsString()) as Map;
      await file.writeAsString(jsonEncode(json..remove('whole')));
      expect((await cache.load('movie-tt1', id))!.isWhole, isFalse);
    });

    test('overwrites atomically and treats a corrupt file as missing',
        () async {
      final cache = SourceCache(root);
      final cue = NormalizedCue(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        lines: const <CueLine>[CueLine('One')],
      );
      await cache.save('t1',
          SourceCacheEntry(transcriptId: 'abc', cues: <NormalizedCue>[cue]));
      await cache.save(
          't1',
          SourceCacheEntry(transcriptId: 'abc', cues: <NormalizedCue>[
            cue,
            cue.shifted(const Duration(seconds: 2))
          ]));
      expect((await cache.load('t1', 'abc'))!.cues, hasLength(2));

      await cache.fileFor('t1', 'abc').writeAsString('{"v":1,"transcriptId":');
      expect(await cache.load('t1', 'abc'), isNull);
      expect(await cache.load('t1', 'missing'), isNull);

      await cache.delete('t1', 'abc');
      expect(await cache.fileFor('t1', 'abc').exists(), isFalse);
    });
  });

  group('CacheIndex', () {
    Future<void> fill(String title, int bytes) async {
      final file = File('${root.path}/$title/tm.si.x.p.jsonl');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(List<int>.filled(bytes, 0x61));
    }

    test('tracks bytes and evicts oldest titles but never the active one',
        () async {
      var now = 100;
      final index =
          await CacheIndex.open(root, budgetBytes: 250, clock: () => now);
      await fill('a', 100);
      await index.touch('a');
      now = 200;
      await fill('b', 100);
      await index.touch('b');
      now = 300;
      await fill('c', 100);
      await index.touch('c');
      expect(index.totalBytes, 300);

      // 'a' is the oldest, but it is the active title.
      final evicted = await index.enforceBudget(activeTitleKey: 'a');
      expect(evicted, <String>['b']);
      expect(await Directory('${root.path}/a').exists(), isTrue);
      expect(await Directory('${root.path}/b').exists(), isFalse);
      expect(index.totalBytes, 200);

      final persisted = jsonDecode(await index.file.readAsString()) as Map;
      expect((persisted['titles'] as Map).keys,
          unorderedEquals(<String>['a', 'c']));
    });

    test('keeps an active title that alone exceeds the budget', () async {
      final index =
          await CacheIndex.open(root, budgetBytes: 50, clock: () => 1);
      await fill('big', 500);
      await index.touch('big');
      expect(await index.enforceBudget(activeTitleKey: 'big'), isEmpty);
      expect(await Directory('${root.path}/big').exists(), isTrue);
    });

    test('reloads its state and rebuilds from disk', () async {
      var now = 10;
      final index = await CacheIndex.open(root, clock: () => now);
      await fill('a', 10);
      await index.touch('a');
      await fill('b', 20);
      now = 20;
      await index.touch('b');

      final reopened = await CacheIndex.open(root);
      expect(reopened.titles['a'], const TitleUsage(bytes: 10, lastUsed: 10));
      expect(reopened.titles['b'], const TitleUsage(bytes: 20, lastUsed: 20));
      expect(reopened.budgetBytes, kDefaultCacheBudgetBytes);

      await reopened.file.writeAsString('{corrupt');
      final rebuilt = await CacheIndex.open(root);
      expect(rebuilt.titles.keys, unorderedEquals(<String>['a', 'b']));
      expect(rebuilt.totalBytes, 30);
    });

    test('evicts one title and clears everything', () async {
      final index = await CacheIndex.open(root, clock: () => 1);
      await fill('a', 10);
      await fill('b', 10);
      await index.touch('a');
      await index.touch('b');

      await index.evictTitle('a');
      expect(index.titles.keys, <String>['b']);
      expect(await Directory('${root.path}/a').exists(), isFalse);

      await index.clearAll();
      expect(index.titles, isEmpty);
      expect(index.totalBytes, 0);
      expect(await root.list().isEmpty, isTrue);
    });
  });
}
