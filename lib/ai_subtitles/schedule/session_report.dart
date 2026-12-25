import '../core/source_identity.dart';
import '../translate/validation/error_taxonomy.dart';
import 'session_state.dart';

/// What a session is doing, stage by stage, for the player's "Playback
/// info" and its copyable report.
///
/// It names services, counts and error codes only. It never holds a URL, a
/// key or a subtitle line.
class AiSubtitleReport {
  const AiSubtitleReport({
    required this.snapshot,
    this.transcript,
    this.transcriptIsWhole = true,
    this.sources = const <String, String>{},
    this.translator,
    this.translatorLeft,
    this.problem,
  });

  final AiSubtitleSessionSnapshot snapshot;

  /// The English lines in use, or null while there are none.
  final SourceIdentity? transcript;

  /// False while the lines are still being read from the video.
  final bool transcriptIsWhole;

  /// What every transcript source came to, by source id.
  final Map<String, String> sources;

  /// The service that translates, or null before one is set up.
  final String? translator;

  /// Why the session stopped using Orvix Managed, when it did.
  final ClassifiedError? translatorLeft;

  /// The newest failure since the last translated line.
  final String? problem;

  /// Catching up and ready are one state here: a session changes between
  /// them all the time.
  String get _state => switch (snapshot.phase) {
        AiSubtitleSessionPhase.idle => 'starting',
        AiSubtitleSessionPhase.acquiring => snapshot.acquisitionExhausted
            ? 'no English lines found'
            : 'looking for English lines',
        AiSubtitleSessionPhase.catchingUp ||
        AiSubtitleSessionPhase.ready =>
          snapshot.translatedCueCount == 0
              ? 'waiting for the first line'
              : 'translating',
        AiSubtitleSessionPhase.degraded =>
          'trouble (${snapshot.degradedReason?.name ?? 'unexpected error'})',
        AiSubtitleSessionPhase.stopped => 'stopped',
      };

  String get _transcript {
    final source = transcript;
    if (source == null) {
      return sources.isEmpty
          ? 'None yet'
          : 'None. ${sources.entries.map((e) => '${e.key}: ${e.value}').join(', ')}';
    }
    final kind = switch (source.kind) {
      'embedded' => 'The video\'s own track',
      'addon' => 'Online subtitle',
      'opensubtitles-exact' => 'Online subtitle for this file',
      'sibling' => 'Subtitle file next to the video',
      'chosen' => 'The subtitle you chose',
      final other => other,
    };
    final timing = switch (source.timingTrust) {
      TimingTrust.exact => 'exact timing',
      TimingTrust.aligned => 'timing matched to the video',
      TimingTrust.unverified => 'timing not checked',
    };
    return transcriptIsWhole
        ? '$kind, $timing'
        : '$kind, $timing, still being read';
  }

  String get _translator {
    final name = translator ?? 'None yet';
    final left = translatorLeft;
    return left == null
        ? name
        : '$name, because Orvix Managed failed: ${left.summary}';
  }

  /// Label and value rows to show.
  List<(String, String)> get rows => <(String, String)>[
        (
          'AI Sinhala',
          snapshot.totalCueCount == 0
              ? _state
              : '$_state, ${snapshot.translatedCueCount} of '
                  '${snapshot.totalCueCount} lines'
        ),
        ('AI transcript', _transcript),
        ('AI translator', _translator),
        if (problem != null) ('AI problem', problem!),
      ];

  /// The same for a log, without the counts that change with every line.
  Map<String, Object?> get logFields => <String, Object?>{
        'state': _state,
        'transcript': transcript == null
            ? null
            : '${transcript!.kind}/${transcript!.timingTrust.name}'
                '${transcriptIsWhole ? '' : '/reading'}',
        if (sources.isNotEmpty)
          'sources': <String>[
            for (final entry in sources.entries) '${entry.key}: ${entry.value}',
          ],
        'translator': translator,
        if (translatorLeft != null) 'leftManaged': translatorLeft!.summary,
        if (problem != null) 'problem': problem,
      };
}
