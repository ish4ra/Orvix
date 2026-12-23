import '../core/cancel_token.dart';
import 'contract/line_protocol.dart';
import 'contract/prompt_builder.dart';
import 'validation/error_taxonomy.dart';

/// The families of translation backends (decision D6).
enum ProviderKind {
  /// Orvix Managed v2: the Orvix Edge Function with the Orvix key, for
  /// signed-in users within their daily quota (D1).
  orvixManaged,

  /// Google Gemini called directly with the user's own key (BYOK).
  geminiDirect,

  /// Any OpenAI-compatible `/chat/completions` endpoint, cloud or local.
  openAiCompatible,
}

/// What a provider can do.
class ProviderDescriptor {
  const ProviderDescriptor({
    required this.kind,
    required this.id,
    required this.displayName,
    this.targets = const <String>{'si'},
    this.supportsStreaming = true,
    this.supportsJsonSchema = false,
    this.isLocalExperimental = false,
    this.requiresKey = true,
  });

  final ProviderKind kind;

  /// Stable id, for example `gemini`, `openrouter` or `ollama`.
  final String id;
  final String displayName;

  /// Target language tags the provider is known to handle.
  final Set<String> targets;
  final bool supportsStreaming;
  final bool supportsJsonSchema;

  /// A model running on the user's machine or network: quality varies, so
  /// the UI should label it experimental.
  final bool isLocalExperimental;
  final bool requiresKey;

  bool supportsTarget(String language) =>
      targets.contains(language.toLowerCase().split(RegExp('[-_]')).first);
}

/// One batch to translate.
class TranslationRequest {
  TranslationRequest({
    required this.prompt,
    CancelToken? cancel,
    this.timeout = const Duration(seconds: 90),
    this.targetLanguage = 'si',
    this.maxOutputTokens,
  }) : cancel = cancel ?? CancelToken.none;

  final PromptBundle prompt;
  final CancelToken cancel;

  /// Overall limit for the request, first byte to last.
  final Duration timeout;
  final String targetLanguage;
  final int? maxOutputTokens;

  List<PromptItem> get items => prompt.items;
  ResponseProtocol get protocol => prompt.protocol;
}

/// One event of a translation stream.
sealed class TranslatedItem {
  const TranslatedItem();
}

/// An item as the model returned it, ready for [CueValidator].
final class ItemOk extends TranslatedItem {
  const ItemOk(this.id, this.text);

  final String id;
  final String text;

  ParsedItem toParsed() => ParsedItem(id, text);

  @override
  bool operator ==(Object other) =>
      other is ItemOk && other.id == id && other.text == text;

  @override
  int get hashCode => Object.hash(id, text);

  @override
  String toString() => 'ItemOk($id)';
}

/// An item the provider could not accept: an id that was not requested,
/// or a repeat of an id already returned.
final class ItemRejected extends TranslatedItem {
  const ItemRejected(this.id, this.reason, {this.text});

  final String id;
  final String reason;
  final String? text;

  @override
  String toString() => 'ItemRejected($id, $reason)';
}

/// The request failed. Items already emitted stay valid. Always the last
/// event of a stream when present.
final class BatchFailed extends TranslatedItem {
  const BatchFailed(this.error);

  final ClassifiedError error;

  @override
  String toString() => 'BatchFailed($error)';
}

/// Result of a connection and key check.
class ProbeResult {
  const ProbeResult({
    required this.ok,
    this.error,
    this.latency = Duration.zero,
    this.model,
    this.insteadOf,
  });

  final bool ok;
  final ClassifiedError? error;
  final Duration latency;
  final String? model;

  /// Why the selected provider cannot be used, when this is the result of
  /// the one that takes over for it.
  final ClassifiedError? insteadOf;

  @override
  String toString() => ok
      ? 'ProbeResult(ok, ${latency.inMilliseconds} ms${model == null ? '' : ', $model'})'
      : 'ProbeResult(failed, $error)';
}

/// A subtitle translation backend.
///
/// [translate] never throws: failures arrive as a final [BatchFailed].
/// Items are emitted as soon as their line is complete.
abstract interface class SubtitleTranslationProvider {
  ProviderDescriptor get descriptor;

  Stream<TranslatedItem> translate(TranslationRequest request);

  /// Checks that the endpoint answers and the credentials work.
  Future<ProbeResult> probe({CancelToken? cancel});
}

/// Turns parsed reply items into stream events: the first occurrence of a
/// requested id is an [ItemOk], anything else an [ItemRejected].
class ItemGate {
  ItemGate(Iterable<PromptItem> items)
      : _expected = <String>{for (final item in items) item.id.toLowerCase()};

  final Set<String> _expected;
  final Set<String> _seen = <String>{};

  int get acceptedCount => _seen.length;

  TranslatedItem admit(ParsedItem item) {
    if (!_expected.contains(item.id)) {
      return ItemRejected(item.id, 'unknown id', text: item.text);
    }
    if (!_seen.add(item.id)) {
      return ItemRejected(item.id, 'duplicate id', text: item.text);
    }
    return ItemOk(item.id, item.text);
  }
}
