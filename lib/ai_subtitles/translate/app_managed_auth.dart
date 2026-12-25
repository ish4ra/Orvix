import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/orvix_backend_config.dart';
import 'provider_registry.dart';

/// The app's sign-in for Orvix Managed, shared by the settings screens and
/// both players.
///
/// The players must pass it to their controller: without it the default
/// provider cannot translate anything during playback, even though Test
/// connection in Settings succeeds.
class AppManagedAuth {
  const AppManagedAuth._();

  /// Null when the backend is not configured.
  static ManagedAuth? current() {
    try {
      final backend = OrvixBackendConfig.current;
      return ManagedAuth(
        endpoint: '${backend.url}/functions/v1/translate-subtitle-si',
        publicApiKey: backend.publishableKey,
        accessToken: accessToken,
        renewedAccessToken: renewedAccessToken,
      );
    } catch (_) {
      return null;
    }
  }

  /// The signed-in user's access token, or null for a guest.
  ///
  /// A token lasts an hour. The Supabase client renews it before its own
  /// requests and while the app is open, so after standby the stored one may
  /// have run out. It is renewed here the same way. Throws when that is not
  /// possible right now, for example without a network.
  static Future<String?> accessToken() =>
      _token(renew: (session) => session.isExpired);

  /// The same after the server refused the stored token. The client goes by
  /// the device's clock to tell whether one has run out, and a television's
  /// clock can be hours behind.
  static Future<String?> renewedAccessToken() => _token(renew: (_) => true);

  static Future<String?> _token({
    required bool Function(Session session) renew,
  }) async {
    final GoTrueClient auth;
    try {
      auth = Supabase.instance.client.auth;
    } catch (_) {
      return null;
    }
    final session = auth.currentSession;
    if (session != null && renew(session)) {
      try {
        await auth.refreshSession().timeout(const Duration(seconds: 20));
      } catch (_) {
        // A sign-in the server no longer accepts has been removed.
        if (auth.currentSession != null) rethrow;
      }
    }
    return auth.currentSession?.accessToken;
  }
}
