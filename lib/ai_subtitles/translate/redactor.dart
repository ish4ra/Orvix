/// Removes secrets from text before it is logged, traced or shown.
///
/// It replaces, with `[REDACTED]`:
/// - every registered secret value, wherever it appears;
/// - `key=`, `api_key=`, `apikey=`, `access_token=` and `token=` query
///   parameter values;
/// - `Authorization`, `x-goog-api-key`, `X-Orvix-Gemini-Key` and `apikey`
///   header values, in `Name: value`, `Name=value` and JSON forms;
/// - the whole query string of debrid service URLs, which carry account
///   tokens;
/// - strings shaped like Google (`AIza…`) or OpenAI-style (`sk-…`) API keys.
class Redactor {
  Redactor({Iterable<String> secrets = const <String>[]}) {
    secrets.forEach(registerSecret);
  }

  static const String mask = '[REDACTED]';

  /// Values shorter than this are not registered: replacing them would
  /// mangle ordinary text.
  static const int minSecretLength = 6;

  final Set<String> _secrets = <String>{};

  /// Adds [value] to the secrets removed by [redact].
  void registerSecret(String? value) {
    if (value == null) return;
    final trimmed = value.trim();
    if (trimmed.length < minSecretLength) return;
    _secrets.add(trimmed);
    if (trimmed != value) _secrets.add(value);
  }

  static final RegExp _queryParam = RegExp(
    r'([?&;](?:key|api_key|apikey|api-key|access_token|token|auth)=)[^&#\s"]+',
    caseSensitive: false,
  );

  static final RegExp _header = RegExp(
    r'''(["']?(?:authorization|x-goog-api-key|x-orvix-gemini-key|apikey|x-api-key)["']?\s*[:=]\s*["']?)'''
    r'''(?:(?:bearer|basic|token)\s+)?[^\s,;}"']+''',
    caseSensitive: false,
  );

  static final RegExp _debridUrl = RegExp(
    r'(https?://[^\s/?#"]*(?:real-debrid\.com|alldebrid\.com|premiumize\.me|'
    r'debrid-link\.(?:com|fr)|torbox\.app|offcloud\.com|easydebrid\.com|'
    r'debrider\.app)[^\s?#"]*\?)[^\s#"]+',
    caseSensitive: false,
  );

  static final RegExp _keyShapes = RegExp(
    r'AIza[0-9A-Za-z_\-]{30,}|\bsk-(?:or-|proj-)?[A-Za-z0-9_\-]{16,}|\bgsk_[A-Za-z0-9]{16,}',
  );

  /// [input] with every secret replaced by [mask].
  String redact(String input) {
    if (input.isEmpty) return input;
    var out = input;
    // Longest first, so a secret containing another is masked whole.
    final secrets = _secrets.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final secret in secrets) {
      out = out.replaceAll(secret, mask);
    }
    out = out.replaceAllMapped(_debridUrl, (m) => '${m.group(1)}$mask');
    out = out.replaceAllMapped(_queryParam, (m) => '${m.group(1)}$mask');
    out = out.replaceAllMapped(_header, (m) => '${m.group(1)}$mask');
    out = out.replaceAll(_keyShapes, mask);
    return out;
  }

  /// Redacts the values of a header map for logging; names are kept.
  Map<String, String> redactHeaders(Map<String, String> headers) {
    const sensitive = <String>{
      'authorization',
      'x-goog-api-key',
      'x-orvix-gemini-key',
      'apikey',
      'x-api-key',
    };
    return <String, String>{
      for (final entry in headers.entries)
        entry.key: sensitive.contains(entry.key.toLowerCase())
            ? mask
            : redact(entry.value),
    };
  }
}
