import 'provider.dart';

/// A rejected endpoint or provider setting.
class ProviderConfigException implements Exception {
  const ProviderConfigException(this.message);

  final String message;

  @override
  String toString() => 'ProviderConfigException: $message';
}

/// Which endpoint URLs a provider may call.
///
/// `https://` is always allowed. Plain `http://` is allowed only for hosts
/// on the user's own machine or network: `localhost`, loopback
/// (`127.0.0.0/8`, `::1`), private IPv4 ranges (`10.0.0.0/8`,
/// `172.16.0.0/12`, `192.168.0.0/16`) and `*.local` names. Credentials in
/// the URL, other schemes, fragments and missing hosts are rejected.
class EndpointPolicy {
  const EndpointPolicy._();

  /// The parsed endpoint without a trailing slash; throws
  /// [ProviderConfigException] when it is not allowed.
  static Uri validate(String endpoint) {
    final trimmed = endpoint.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const ProviderConfigException('endpoint is not an absolute URL');
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      throw const ProviderConfigException('endpoint must use https');
    }
    if (uri.userInfo.isNotEmpty) {
      throw const ProviderConfigException(
          'endpoint must not contain credentials');
    }
    if (uri.hasFragment) {
      throw const ProviderConfigException('endpoint must not have a fragment');
    }
    if (scheme == 'http' && !isPrivateHost(uri.host)) {
      throw const ProviderConfigException(
          'plain http is only allowed for local network hosts; use https');
    }
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return uri.replace(path: path);
  }

  /// Whether [endpoint] passes [validate].
  static bool isAllowed(String endpoint) {
    try {
      validate(endpoint);
      return true;
    } on ProviderConfigException {
      return false;
    }
  }

  /// Whether [host] is on this machine or a private network.
  static bool isPrivateHost(String host) {
    if (isThisMachine(host)) return true;
    final h = _bare(host);
    if (h.endsWith('.local') && h.length > '.local'.length) return true;
    final octets = _ipv4(h);
    if (octets == null) return false;
    final a = octets[0];
    final b = octets[1];
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }

  /// Whether [host] is a loopback name or address, which means another
  /// machine on every other device.
  static bool isThisMachine(String host) {
    final h = _bare(host);
    if (h == 'localhost' || h.endsWith('.localhost')) return true;
    if (h == '::1' || h == '0:0:0:0:0:0:0:1') return true;
    return _ipv4(h)?.first == 127;
  }

  static String _bare(String host) {
    var h = host.toLowerCase();
    if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
    if (h.endsWith('.')) h = h.substring(0, h.length - 1);
    return h;
  }

  static List<int>? _ipv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return null;
    final octets = <int>[];
    for (final part in parts) {
      if (part.isEmpty || part.length > 3 || !RegExp(r'^\d+$').hasMatch(part)) {
        return null;
      }
      final value = int.parse(part);
      if (value > 255) return null;
      octets.add(value);
    }
    return octets;
  }
}

/// Saved settings of one provider. Never holds a secret: the key lives in
/// the key vault under [keySlot].
class ProviderConfig {
  const ProviderConfig({
    required this.kind,
    required this.id,
    required this.model,
    this.endpoint,
    this.displayName,
    this.keySlot,
    this.extraHeaders = const <String, String>{},
    this.requestsPerMinute,
    this.tokensPerMinute,
    this.maxConcurrency = 2,
    this.temperature = 0.3,
    this.supportsStreaming = true,
    this.supportsJsonSchema = false,
    this.isLocalExperimental = false,
  });

  final ProviderKind kind;
  final String id;
  final String model;

  /// Base URL (for example `https://openrouter.ai/api/v1`). Required for
  /// OpenAI-compatible providers; optional override for the others.
  final String? endpoint;
  final String? displayName;

  /// Key vault slot holding the API key, if the provider needs one.
  final String? keySlot;

  /// Extra non-secret headers (for example OpenRouter's `X-Title`).
  final Map<String, String> extraHeaders;
  final int? requestsPerMinute;
  final int? tokensPerMinute;
  final int maxConcurrency;
  final double temperature;
  final bool supportsStreaming;
  final bool supportsJsonSchema;
  final bool isLocalExperimental;

  static const Set<String> _forbiddenHeaders = <String>{
    'authorization',
    'x-goog-api-key',
    'x-orvix-gemini-key',
    'apikey',
    'x-api-key',
    'cookie',
    'host',
    'content-length',
  };

  /// Checks the endpoint and headers; throws [ProviderConfigException].
  void validate() {
    if (model.trim().isEmpty && kind != ProviderKind.orvixManaged) {
      throw const ProviderConfigException('model is required');
    }
    if (kind == ProviderKind.openAiCompatible && endpoint == null) {
      throw const ProviderConfigException('endpoint is required');
    }
    if (endpoint != null) EndpointPolicy.validate(endpoint!);
    for (final name in extraHeaders.keys) {
      if (_forbiddenHeaders.contains(name.toLowerCase())) {
        throw ProviderConfigException(
            'header $name is set by Orvix and cannot be overridden');
      }
    }
  }

  ProviderConfig copyWith({
    String? model,
    String? endpoint,
    String? displayName,
    String? keySlot,
    Map<String, String>? extraHeaders,
    int? requestsPerMinute,
    int? tokensPerMinute,
    int? maxConcurrency,
    double? temperature,
  }) =>
      ProviderConfig(
        kind: kind,
        id: id,
        model: model ?? this.model,
        endpoint: endpoint ?? this.endpoint,
        displayName: displayName ?? this.displayName,
        keySlot: keySlot ?? this.keySlot,
        extraHeaders: extraHeaders ?? this.extraHeaders,
        requestsPerMinute: requestsPerMinute ?? this.requestsPerMinute,
        tokensPerMinute: tokensPerMinute ?? this.tokensPerMinute,
        maxConcurrency: maxConcurrency ?? this.maxConcurrency,
        temperature: temperature ?? this.temperature,
        supportsStreaming: supportsStreaming,
        supportsJsonSchema: supportsJsonSchema,
        isLocalExperimental: isLocalExperimental,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'kind': kind.name,
        'id': id,
        'model': model,
        'endpoint': endpoint,
        'displayName': displayName,
        'keySlot': keySlot,
        'extraHeaders': extraHeaders,
        'rpm': requestsPerMinute,
        'tpm': tokensPerMinute,
        'maxConcurrency': maxConcurrency,
        'temperature': temperature,
        'streaming': supportsStreaming,
        'jsonSchema': supportsJsonSchema,
        'localExperimental': isLocalExperimental,
      };

  static ProviderConfig fromJson(Map<String, dynamic> json) {
    final kindName = json['kind'];
    final kind = ProviderKind.values.firstWhere(
      (value) => value.name == kindName,
      orElse: () =>
          throw const ProviderConfigException('unknown provider kind'),
    );
    final id = json['id'];
    final model = json['model'];
    if (id is! String || model is! String) {
      throw const ProviderConfigException('provider id and model are required');
    }
    final headers = json['extraHeaders'];
    final temperature = json['temperature'];
    return ProviderConfig(
      kind: kind,
      id: id,
      model: model,
      endpoint: json['endpoint'] as String?,
      displayName: json['displayName'] as String?,
      keySlot: json['keySlot'] as String?,
      extraHeaders: headers is Map
          ? <String, String>{
              for (final entry in headers.entries)
                if (entry.key is String && entry.value is String)
                  entry.key as String: entry.value as String,
            }
          : const <String, String>{},
      requestsPerMinute: json['rpm'] as int?,
      tokensPerMinute: json['tpm'] as int?,
      maxConcurrency: (json['maxConcurrency'] as int?) ?? 2,
      temperature: temperature is num ? temperature.toDouble() : 0.3,
      supportsStreaming: json['streaming'] != false,
      supportsJsonSchema: json['jsonSchema'] == true,
      isLocalExperimental: json['localExperimental'] == true,
    );
  }
}
