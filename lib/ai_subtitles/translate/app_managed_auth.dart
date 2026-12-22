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
        accessToken: () async {
          try {
            return Supabase.instance.client.auth.currentSession?.accessToken;
          } catch (_) {
            return null;
          }
        },
      );
    } catch (_) {
      return null;
    }
  }
}
