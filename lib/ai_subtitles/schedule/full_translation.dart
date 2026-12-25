import '../translate/provider.dart';
import '../translate/validation/error_taxonomy.dart';

/// How far a session is that translates the whole subtitle before the video
/// starts ("Translate full subtitle before playing").
class FullTranslationProgress {
  const FullTranslationProgress({
    this.isReading = true,
    this.isDone = false,
    this.translated = 0,
    this.total = 0,
    this.readShare,
    this.provider,
    this.providerKind,
    this.problem,
    this.isStopped = false,
    this.foundNoSubtitle = false,
    this.endsEarly = false,
  });

  /// The English subtitle is still being looked for or read. What is there
  /// of it is being translated already.
  final bool isReading;

  /// Every line is there, and nothing is left to translate.
  final bool isDone;

  /// Lines in Sinhala, and lines known so far.
  final int translated;
  final int total;

  /// Share of the title whose lines have been read, 0.0 to 1.0, or null while
  /// that is not known.
  final double? readShare;

  /// The translation service in use, by name.
  final String? provider;
  final ProviderKind? providerKind;

  /// Why no more lines arrive; null while they do.
  final ErrorClass? problem;

  /// It does not go on by itself: the user has to decide.
  final bool isStopped;

  /// No English subtitle was found for the title.
  final bool foundNoSubtitle;

  /// Only a part of the English subtitle could be read, and no source is left
  /// that could bring the rest.
  final bool endsEarly;

  /// Whole percent, 100 only once every line is there.
  int get percent => total == 0 ? 0 : translated * 100 ~/ total;

  /// What the progress screen says first.
  String get headline {
    if (foundNoSubtitle) return 'No English subtitle found';
    if (isStopped) {
      return switch (problem) {
        ErrorClass.dailyQuota => 'Daily translation limit reached',
        ErrorClass.auth => 'Translation needs a sign-in or key',
        null when endsEarly => 'Only a part of the subtitle could be read',
        _ => 'Translation stopped',
      };
    }
    if (isReading) return 'Finding & reading full subtitle…';
    return 'Translating full subtitle to Sinhala — '
        '$translated / $total lines ($percent%)';
  }

  /// One more sentence, or null for none. Fixed words only: it never holds a
  /// key, a URL or provider output.
  String? get detail {
    final managed = providerKind == ProviderKind.orvixManaged;
    if (foundNoSubtitle) {
      return 'There is nothing to translate for this video. '
          'You can play it without AI Sinhala.';
    }
    if (isStopped) {
      final ready = total == 0
          ? 'No lines are ready yet.'
          : '$translated of $total lines are ready.';
      return switch (problem) {
        ErrorClass.dailyQuota => managed
            ? '$ready Add your own AI key in Settings, or go on tomorrow.'
            : '$ready Your AI key has no requests left for today.',
        ErrorClass.auth => managed
            ? '$ready Sign in to Orvix, or add your own AI key in Settings.'
            : '$ready Check your AI key in Settings.',
        ErrorClass.config => managed
            ? '$ready Add your own AI key in Settings.'
            : '$ready Check the AI provider in Settings.',
        null when endsEarly => '$ready You can start with them.',
        _ => '$ready Something unexpected happened.',
      };
    }
    switch (problem) {
      case ErrorClass.offline:
        return 'No connection. Trying again…';
      case ErrorClass.rateLimited:
        return 'The translation service asked for a pause. It goes on soon.';
      case ErrorClass.transient:
      case ErrorClass.malformed:
      case ErrorClass.refusal:
        return 'The translation service has trouble. Trying again…';
      case ErrorClass.dailyQuota:
      case ErrorClass.auth:
      case ErrorClass.config:
      case ErrorClass.cancelled:
      case null:
        break;
    }
    if (isReading) {
      return total == 0 ? null : '$total lines read, $translated translated';
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is FullTranslationProgress &&
      other.isReading == isReading &&
      other.isDone == isDone &&
      other.translated == translated &&
      other.total == total &&
      other.readShare == readShare &&
      other.provider == provider &&
      other.providerKind == providerKind &&
      other.problem == problem &&
      other.isStopped == isStopped &&
      other.foundNoSubtitle == foundNoSubtitle &&
      other.endsEarly == endsEarly;

  @override
  int get hashCode => Object.hash(
      isReading,
      isDone,
      translated,
      total,
      readShare,
      provider,
      providerKind,
      problem,
      isStopped,
      foundNoSubtitle,
      endsEarly);

  @override
  String toString() => 'FullTranslationProgress($translated/$total'
      '${isReading ? ', reading' : ''}${isDone ? ', done' : ''}'
      '${problem == null ? '' : ', ${problem!.name}'}'
      '${isStopped ? ', stopped' : ''})';
}
