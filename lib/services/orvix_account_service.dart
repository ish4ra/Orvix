import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai_subtitles/secrets/ai_credential_sync.dart';
import '../ai_subtitles/secrets/provider_choice_store.dart';
import '../ai_subtitles/v2_engine_preferences.dart';
import 'ai_translation_credentials_service.dart';
import 'cloud_preferences_service.dart';
import 'orvix_account_backend.dart';
import 'platform_profile.dart';
import 'secure_storage_factory.dart';
import 'supabase_orvix_account_backend.dart';

/// The account/cloud-sync facade used by the UI and app lifecycle.
///
/// Local-first: Orvix data lives in SharedPreferences and secure storage, and
/// is merged with the cloud copy only while signed in. All backend access goes
/// through [backend] (see orvix_account_backend.dart).
class OrvixAccountService {
  OrvixAccountService._();

  /// The active account backend. Supabase is the only production backend;
  /// replace this to move Orvix accounts to another provider (or in tests).
  static OrvixAccountBackend get backend => _backend;
  static set backend(OrvixAccountBackend value) {
    _backend = value;
    _deletedUserId = null;
  }

  static OrvixAccountBackend _backend = SupabaseOrvixAccountBackend();

  static const _watchlistKey = 'pikora_watchlist_v1';
  static const _libraryKey = 'pikora_media_library_v1';
  static const _progressKey = 'pikora_continue_watching_v1';
  static const _recoveryPendingKey = 'orvix_password_recovery_pending_v1';
  static const _localOnlyPreferenceKeys = <String>{
    'pikora_source_addons',
    'pikora_integrated_torrentio_url_v1',
    _recoveryPendingKey,
    // The AI Sinhala V2 kill switch is a per-device test switch: turning it
    // on for one device must never turn it on for another on sign-in.
    V2EnginePreferences.engineEnabledKey,
    // The V2 provider follows the account together with its key instead (see
    // [ProviderChoiceStore]). This channel only fills in what is missing, one
    // value at a time, and every device overwrites it with its own.
    V2EnginePreferences.providerKey,
    V2EnginePreferences.modelKey,
    V2EnginePreferences.endpointKey,
  };

  /// Password rules checked before asking the backend. Six characters is the
  /// existing sign-up minimum; 72 is the longest password Supabase accepts.
  static const minPasswordLength = 6;
  static const maxPasswordLength = 72;

  /// True between a verified recovery code and the end of password recovery.
  static bool _recoverySessionActive = false;

  /// True from the password check until the deleted account is signed out.
  static bool _accountDeletionInProgress = false;

  /// The account deleted during this run. A stale session for it is never
  /// treated as signed in again.
  static String? _deletedUserId;

  /// The secure-storage keys of each provider that follow the Orvix account.
  ///
  /// PikPak's CAPTCHA token and device id are deliberately missing: they
  /// belong to this device and are recreated by PikPak when needed.
  static const _providerCredentialKeys = <CloudProvider, List<String>>{
    CloudProvider.torbox: ['orvix_torbox_api_token_v1'],
    CloudProvider.realDebrid: ['orvix_real_debrid_token_v1'],
    CloudProvider.premiumize: ['orvix_premiumize_token_v1'],
    CloudProvider.pikpak: [
      'pikpak_access_token',
      'pikpak_refresh_token',
      'pikpak_username',
      'pikpak_user_id',
    ],
  };
  static final List<String> _credentialKeys = [
    for (final keys in _providerCredentialKeys.values) ...keys,
  ];

  /// Device-local bookkeeping for credential sync, kept in secure storage
  /// and never uploaded. See [_CredentialSyncState].
  static const _credentialSyncStateKey = 'orvix_credential_sync_state_v1';
  static final FlutterSecureStorage _secureStorage = createOrvixSecureStorage();

  /// Credential syncs run one at a time so a provider change and a full
  /// merge never read and write the cloud copy over each other.
  static bool _credentialSyncRunning = false;
  static final List<Completer<void>> _credentialSyncWaiters = [];

  static final ValueNotifier<int> _providerCredentialRevision =
      ValueNotifier<int>(0);

  /// Increases whenever a sync restores or replaces a provider credential
  /// on this device, so provider screens that are already open can check
  /// their connection again without being rebuilt.
  static ValueListenable<int> get providerCredentialRevision =>
      _providerCredentialRevision;

  /// The secure-storage keys of [provider] that sync with the account.
  static List<String> providerCredentialKeys(CloudProvider provider) =>
      _providerCredentialKeys[provider]!;

  /// The AI Sinhala V2 provider keys, which sync through the same
  /// credential set as the debrid tokens (see [AiSubtitleKeySlots]).
  static AiSubtitleCredentialStore _aiSubtitleCredentials =
      KeyVaultCredentialStore();

  @visibleForTesting
  static set aiSubtitleCredentialStore(AiSubtitleCredentialStore store) =>
      _aiSubtitleCredentials = store;

  /// Everything about AI Sinhala that syncs with the credential set: the V2
  /// keys, the Gemini key of the main Settings page and the V2 provider.
  /// Each is read on its own, so one that cannot be read never holds back
  /// the others.
  static List<AiSubtitleCredentialStore> get _aiCredentialStores => [
        _aiSubtitleCredentials,
        const AiTranslationCredentialStore(),
        ProviderChoiceStore(),
      ];

  static final ValueNotifier<int> _aiSubtitleCredentialRevision =
      ValueNotifier<int>(0);

  /// Increases whenever a sync copies an AI Sinhala key or the V2 provider
  /// from the account onto this device, so an open AI settings page can read
  /// them again.
  static ValueListenable<int> get aiSubtitleCredentialRevision =>
      _aiSubtitleCredentialRevision;

  static final ValueNotifier<int> _syncRevision = ValueNotifier<int>(0);

  /// Increases after every account sync, so a page that stays open can read
  /// again what the sync may have filled in.
  static ValueListenable<int> get syncRevision => _syncRevision;

  /// The signed-in user. A password recovery session is not a sign-in: while
  /// one is active this stays null, so nothing syncs into that account.
  static OrvixAccountUser? get currentUser {
    if (_recoverySessionActive) return null;
    final user = backend.currentUser;
    if (user != null && user.id == _deletedUserId) return null;
    return user;
  }

  static bool get isSignedIn => currentUser != null;

  /// Whether [deleteAccount] is running. Cloud sync and TV approval are
  /// paused meanwhile so nothing is written back into the account.
  static bool get isDeletingAccount => _accountDeletionInProgress;

  /// Whether cloud data may still be written for [user]: it is the signed-in
  /// account and is not being deleted.
  static bool _cloudWritesAllowed(OrvixAccountUser user) =>
      !_accountDeletionInProgress && currentUser?.id == user.id;

  /// Signs in, then merges the account into this device.
  ///
  /// Throws only when signing in fails. A sync problem after a successful
  /// sign-in is reported in [OrvixSignInResult.sync]; the user stays signed
  /// in and Sync now retries.
  static Future<OrvixSignInResult> signIn({
    required String email,
    required String password,
  }) async {
    final response = await backend.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    return OrvixSignInResult(response, sync: await mergeCloudIntoLocal());
  }

  /// Same contract as [signIn]; nothing syncs until a session exists.
  static Future<OrvixSignInResult> signUp({
    required String email,
    required String password,
  }) async {
    final response = await backend.signUp(
      email: email.trim(),
      password: password,
    );
    return OrvixSignInResult(
      response,
      sync: response.hasSession ? await mergeCloudIntoLocal() : null,
    );
  }

  /// Same contract as [signIn]; nothing syncs until a session exists.
  static Future<OrvixSignInResult> verifySignupOtp({
    required String email,
    required String token,
  }) async {
    final response = await backend.verifySignupCode(
      email: email.trim(),
      token: token.trim(),
    );
    return OrvixSignInResult(
      response,
      sync: response.hasSession ? await mergeCloudIntoLocal() : null,
    );
  }

  static Future<void> resendSignupConfirmation({
    required String email,
  }) {
    return backend.resendSignupConfirmation(email: email.trim());
  }

  static Future<void> signOut() => backend.signOut();

  /// Whether a recovery code was verified and a new password can be set.
  static bool get isPasswordRecoveryVerified => _recoverySessionActive;

  /// Sends (or resends) a password recovery code to [email].
  static Future<void> requestPasswordRecovery({required String email}) {
    return backend.requestPasswordRecovery(email: email.trim());
  }

  /// Verifies the recovery code. The recovery session that this starts never
  /// counts as signed in; finish with [updateRecoveredPassword] or
  /// [cancelPasswordRecovery].
  static Future<void> verifyPasswordRecovery({
    required String email,
    required String token,
  }) async {
    await _endRecoverySession();
    if (backend.currentUser != null) {
      throw StateError('Sign out before resetting the account password.');
    }
    // Set before the request so nothing syncs into the account the moment
    // the session appears, and marked on disk so a recovery interrupted by
    // the app closing is discarded on the next start.
    _recoverySessionActive = true;
    await _setRecoveryPending(true);
    try {
      await backend.verifyPasswordRecoveryCode(
        email: email.trim(),
        token: token.trim(),
      );
    } catch (_) {
      await _endRecoverySession();
      rethrow;
    }
  }

  /// Sets the new password and ends the recovery session, leaving this device
  /// signed out so the user signs in with the new password.
  ///
  /// When the backend rejects the password itself (too weak, unchanged) the
  /// recovery session is kept so another password can be tried without a new
  /// code. When the session is gone the user has to request a new code.
  static Future<void> updateRecoveredPassword({
    required String newPassword,
  }) async {
    if (!_recoverySessionActive) {
      throw const OrvixAuthException(
        'Password recovery session is missing.',
        kind: OrvixAuthErrorKind.sessionMissing,
      );
    }
    try {
      await backend.updateRecoveredPassword(newPassword: newPassword);
    } on OrvixAuthException catch (error) {
      if (error.kind == OrvixAuthErrorKind.sessionMissing) {
        await _endRecoverySession();
      }
      rethrow;
    }
    await _endRecoverySession();
  }

  /// Changes the signed-in user's password; this device stays signed in and
  /// nothing is synced. When the backend asks for a verification code
  /// ([OrvixAuthErrorKind.reauthenticationRequired]), send one with
  /// [requestPasswordChangeCode] and retry with [verificationCode].
  static Future<void> changePassword({
    required String newPassword,
    String? verificationCode,
  }) async {
    // currentUser is null during password recovery, so a recovery session is
    // never used here.
    if (currentUser == null) {
      throw const OrvixAuthException(
        'Sign in before changing the account password.',
        kind: OrvixAuthErrorKind.sessionMissing,
      );
    }
    final code = verificationCode?.trim();
    await backend.changePassword(
      newPassword: newPassword,
      verificationCode: code == null || code.isEmpty ? null : code,
    );
  }

  /// Sends (or resends) the verification code needed by [changePassword].
  static Future<void> requestPasswordChangeCode() async {
    if (currentUser == null) {
      throw const OrvixAuthException(
        'Sign in before changing the account password.',
        kind: OrvixAuthErrorKind.sessionMissing,
      );
    }
    await backend.requestReauthentication();
  }

  /// Permanently deletes the signed-in account and its cloud data after
  /// confirming [currentPassword], then leaves this device signed out.
  ///
  /// Local Orvix data (library, watchlist, progress, preferences and
  /// device-stored provider credentials) is kept. Nothing syncs while this
  /// runs. When anything fails the account is not reported as deleted and,
  /// unless the server already removed it, this device stays signed in.
  /// The password is passed straight to the backend and never kept.
  static Future<void> deleteAccount({required String currentPassword}) async {
    final user = currentUser;
    if (user == null) {
      throw const OrvixAuthException(
        'Sign in before deleting the account.',
        kind: OrvixAuthErrorKind.sessionMissing,
      );
    }
    if (_accountDeletionInProgress) {
      throw StateError('Account deletion is already in progress.');
    }
    final email = user.email?.trim() ?? '';
    if (email.isEmpty) {
      throw const OrvixAuthException(
        'The account has no email address to confirm the password with.',
      );
    }

    _accountDeletionInProgress = true;
    OrvixPasswordProof? proof;
    try {
      proof = await backend.verifyCurrentPassword(
        email: email,
        password: currentPassword,
      );
      // Only the account that started the deletion may be deleted.
      if (proof.userId != user.id || currentUser?.id != user.id) {
        throw const OrvixAuthException(
          'The signed-in account changed during account deletion.',
          kind: OrvixAuthErrorKind.accountChanged,
        );
      }
      await backend.deleteAccount(proof);
      _deletedUserId = user.id;
    } finally {
      if (proof != null) {
        try {
          await backend.discardPasswordProof(proof);
        } catch (_) {}
      }
      _accountDeletionInProgress = false;
    }
  }

  /// Abandons password recovery and discards any recovery session.
  static Future<void> cancelPasswordRecovery() => _endRecoverySession();

  static Future<void> _endRecoverySession() async {
    if (_recoverySessionActive) {
      try {
        await backend.endPasswordRecovery();
      } catch (_) {
        // The local session is discarded even when the server call fails.
      }
      _recoverySessionActive = false;
    }
    await _setRecoveryPending(false);
  }

  static Future<void> _setRecoveryPending(bool pending) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (pending) {
        await prefs.setBool(_recoveryPendingKey, true);
      } else if (prefs.containsKey(_recoveryPendingKey)) {
        await prefs.remove(_recoveryPendingKey);
      }
    } catch (_) {}
  }

  /// Discards a recovery session left behind when the app closed mid-reset.
  static Future<void> _discardInterruptedRecovery() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_recoveryPendingKey) != true) return;
      if (backend.currentUser != null) {
        await backend.endPasswordRecovery();
      }
      await prefs.remove(_recoveryPendingKey);
    } catch (_) {}
  }

  static Future<void> restoreSignedInState() async {
    await _discardInterruptedRecovery();
    if (!isSignedIn) return;
    try {
      await mergeCloudIntoLocal();
    } catch (_) {
      // Keep Orvix fully usable offline/local-first when cloud sync is unavailable.
    }
  }

  static Future<void> pushLocalStateIfSignedIn() async {
    final user = currentUser;
    if (user == null || !_cloudWritesAllowed(user)) return;

    final prefs = await SharedPreferences.getInstance();
    final watchlist =
        _decodeJsonValue(prefs.getString(_watchlistKey), const <dynamic>[]);
    final library =
        _decodeJsonValue(prefs.getString(_libraryKey), const <dynamic>[]);
    final progress = _decodeJsonValue(
        prefs.getString(_progressKey), const <String, dynamic>{});
    final preferences = _collectAppPreferences(prefs);

    if (!_cloudWritesAllowed(user)) return;
    await backend.saveUserState(user.id, {
      'watchlist': watchlist,
      'library': library,
      'progress': progress,
      'home_sections':
          preferences['pikora_home_sections_v1'] ?? const <dynamic>[],
      'preferred_cloud':
          preferences['orvix_preferred_cloud_v1']?.toString() ?? 'pikpak',
      'preferences': preferences,
    });
  }

  /// Reconciles this device's provider credentials with the account.
  ///
  /// Per credential, against what this device last reconciled:
  /// * changed here (connected, reconnected or refreshed, also with the same
  ///   value as before): this device's value is uploaded;
  /// * unchanged here but replaced in the cloud by another device: the cloud
  ///   value is adopted;
  /// * missing here: the cloud value is restored, unless this device
  ///   explicitly disconnected the provider ([providerDisconnected]), in
  ///   which case it is removed from the cloud instead;
  /// * removed from the cloud by another device: kept here, not re-uploaded.
  /// Before the first reconciliation for an account every value present
  /// here counts as changed here.
  ///
  /// A failed upload never touches this device's credentials; the next sync
  /// retries. Credential values are never logged or put into errors.
  static Future<void> syncCredentialsIfSignedIn() async {
    final user = currentUser;
    if (user == null || !_cloudWritesAllowed(user)) return;
    await _serializeCredentials(() => _syncCredentials(user));
  }

  /// Uploads [provider]'s credentials right after it was connected on this
  /// device (its service has already stored them). Never throws: when only
  /// the upload fails, the provider stays connected here and the next sync
  /// retries.
  static Future<ProviderCredentialSyncResult> providerConnected(
      CloudProvider provider) {
    return _changeCredentials(providerCredentialKeys(provider),
        disconnected: false);
  }

  /// Removes [provider]'s credentials from the account right after it was
  /// disconnected on this device (its service has already deleted them).
  /// Other providers are untouched. Never throws: when the cloud cannot be
  /// reached, the removal is remembered and finished by a later sync, so the
  /// old credential is never restored.
  static Future<ProviderCredentialSyncResult> providerDisconnected(
      CloudProvider provider) {
    return _changeCredentials(providerCredentialKeys(provider),
        disconnected: true);
  }

  /// Uploads the AI Sinhala V2 key in [slot] right after it was saved on
  /// this device (the vault already holds it). Same contract as
  /// [providerConnected].
  static Future<ProviderCredentialSyncResult> aiSubtitleKeySaved(String slot) {
    return _changeCredentials([AiSubtitleKeySlots.accountKey(slot)],
        disconnected: false);
  }

  /// Removes the AI Sinhala V2 key in [slot] from the account right after it
  /// was deleted on this device. Same contract as [providerDisconnected].
  static Future<ProviderCredentialSyncResult> aiSubtitleKeyRemoved(
      String slot) {
    return _changeCredentials([AiSubtitleKeySlots.accountKey(slot)],
        disconnected: true);
  }

  /// Uploads the Gemini key of the main Settings page right after it was
  /// saved on this device. Same contract as [providerConnected].
  static Future<ProviderCredentialSyncResult> aiTranslationKeySaved() {
    return _changeCredentials(const [AiTranslationCredentialsService.accountKey],
        disconnected: false);
  }

  /// Removes the Gemini key of the main Settings page from the account right
  /// after it was deleted on this device. Same contract as
  /// [providerDisconnected].
  static Future<ProviderCredentialSyncResult> aiTranslationKeyRemoved() {
    return _changeCredentials(const [AiTranslationCredentialsService.accountKey],
        disconnected: true);
  }

  /// Uploads the V2 provider, with its model and endpoint, right after it
  /// was changed on this device. Going back to Orvix Managed takes the
  /// earlier choice out of the account; a model on this computer leaves the
  /// account as it is. Same contract as [providerConnected].
  static Future<ProviderCredentialSyncResult> aiSubtitleProviderChanged() async {
    final bool chosen;
    try {
      chosen = (await ProviderChoiceStore().readAll()).isNotEmpty;
    } catch (_) {
      return ProviderCredentialSyncResult.localOnly;
    }
    return _changeCredentials(const [ProviderChoiceStore.accountKey],
        disconnected: !chosen);
  }

  static Future<ProviderCredentialSyncResult> _changeCredentials(
    List<String> keys, {
    required bool disconnected,
  }) async {
    try {
      final user = currentUser;
      final signedIn = user != null && _cloudWritesAllowed(user);
      return await _serializeCredentials(() async {
        final state = await _readCredentialSyncState();
        final ownState = signedIn && state.userId == user.id;
        if (disconnected) {
          // The fingerprints of a disconnected provider are never needed
          // again; without an account the cloud copy is left alone.
          state.synced.removeWhere((key, _) => keys.contains(key));
          if (signedIn) {
            if (!ownState) {
              state
                ..synced.clear()
                ..removed.clear();
            }
            state.removed.addAll(keys);
            await _writeCredentialSyncState(state, userId: user.id);
          } else if (state.userId != null) {
            await _writeCredentialSyncState(state, userId: state.userId!);
          }
        } else if (ownState) {
          // Saving is a new choice, even of the value this device already
          // had: it counts as changed here, so it is uploaded again when
          // another device had removed it from the account.
          state.synced.removeWhere((key, _) => keys.contains(key));
          state.removed.removeWhere(keys.contains);
          await _writeCredentialSyncState(state, userId: user.id);
        }
        if (!signedIn) return ProviderCredentialSyncResult.localOnly;
        final sync = await _syncCredentials(user);
        if (sync == null) return ProviderCredentialSyncResult.localOnly;
        if (keys.any(sync.notKept.contains)) {
          return ProviderCredentialSyncResult.notKept;
        }
        return keys.any(sync.pending.contains)
            ? ProviderCredentialSyncResult.failed
            : ProviderCredentialSyncResult.synced;
      });
    } catch (_) {
      // The error may come from the backend; it is not passed on so no
      // response detail can reach the UI next to a credential.
      return ProviderCredentialSyncResult.failed;
    }
  }

  static Future<T> _serializeCredentials<T>(
      Future<T> Function() action) async {
    while (_credentialSyncRunning) {
      final turn = Completer<void>();
      _credentialSyncWaiters.add(turn);
      await turn.future;
    }
    _credentialSyncRunning = true;
    try {
      return await action();
    } finally {
      _credentialSyncRunning = false;
      if (_credentialSyncWaiters.isNotEmpty) {
        _credentialSyncWaiters.removeAt(0).complete();
      }
    }
  }

  /// How long one credential request to the account may take. A request
  /// that never answers would otherwise hold the credential sync lock, and
  /// every later Sync now would wait behind it and time out.
  @visibleForTesting
  static Duration credentialRequestTimeout = const Duration(seconds: 15);

  /// Returns null when nothing was synced because the account may no longer
  /// be written to. `pending` names the credentials that are not the same
  /// here and in the account yet; the next sync tries them again. `notKept`
  /// are those among them that the account answered without keeping.
  static Future<
      ({
        ProviderCredentialSummary summary,
        Set<String> pending,
        Set<String> notKept,
      })?> _syncCredentials(OrvixAccountUser user) async {
    if (!_cloudWritesAllowed(user)) return null;
    final stored = await _readCredentialSyncState();
    final state = stored.userId == user.id
        ? stored
        : _CredentialSyncState(userId: user.id);
    final local = <String, String>{};
    for (final key in _credentialKeys) {
      final value = await _secureStorage.read(key: key);
      if (value != null && value.isNotEmpty) local[key] = value;
    }
    // AI Sinhala keys join the set only when they can be read here.
    // Otherwise they are left as they are, in the account and on this
    // device, like keys this version does not know.
    final aiStores = <String, AiSubtitleCredentialStore>{};
    for (final store in _aiCredentialStores) {
      try {
        final ai = await store.readAll();
        for (final key in store.keys) {
          aiStores[key] = store;
          final value = ai[key];
          if (value != null && value.isNotEmpty) local[key] = value;
        }
      } catch (_) {
        // Left alone.
      }
    }
    final syncKeys = <String>[..._credentialKeys, ...aiStores.keys];
    // AI entries left out of this sync, on both sides.
    final untouched = {
      for (final store in _aiCredentialStores)
        for (final key in store.keys)
          if (!aiStores.containsKey(key)) key,
    };

    final remote = Map<String, String>.from(
        await backend.loadCredentials().timeout(credentialRequestTimeout))
      ..removeWhere((_, value) => value.isEmpty);
    if (!_cloudWritesAllowed(user)) return null;

    // Credentials this version does not know about stay in the cloud as is.
    final merged = <String, String>{
      for (final entry in remote.entries)
        if (!syncKeys.contains(entry.key)) entry.key: entry.value,
    };
    final restore = <String, String>{};
    for (final key in syncKeys) {
      final mine = local[key];
      final cloud = remote[key];
      final last = state.synced[key];
      if (mine == null) {
        if (state.removed.contains(key)) continue;
        if (cloud != null) merged[key] = restore[key] = cloud;
        continue;
      }
      final unchangedHere = last != null && _fingerprint(mine) == last;
      if (!unchangedHere || cloud == mine) {
        merged[key] = mine;
      } else if (cloud != null) {
        merged[key] = restore[key] = cloud;
      }
      // Otherwise another device removed it: keep it here, do not upload.
    }

    final aiRestored = <String>{};
    final notSavedHere = <String>{};
    for (final entry in restore.entries.toList()) {
      if (_credentialKeys.contains(entry.key)) {
        await _secureStorage.write(key: entry.key, value: entry.value);
        continue;
      }
      try {
        await aiStores[entry.key]!.write(entry.key, entry.value);
        aiRestored.add(entry.key);
      } catch (_) {
        // Not saved here: no fingerprint is kept, so the next sync retries.
        restore.remove(entry.key);
        notSavedHere.add(entry.key);
      }
    }
    if (restore.keys.any(_credentialKeys.contains)) {
      _providerCredentialRevision.value++;
    }
    if (aiRestored.isNotEmpty) _aiSubtitleCredentialRevision.value++;

    final uploaded = <String>{
      for (final entry in merged.entries)
        if (syncKeys.contains(entry.key) &&
            remote[entry.key] != entry.value &&
            !restore.containsKey(entry.key))
          entry.key,
    };
    final notKept = <String>{};
    if (!mapEquals(merged, remote)) {
      if (!_cloudWritesAllowed(user)) return null;
      // The other way round for AI entries, which came later than the
      // account's credential store: a store that only keeps names it knows
      // would drop them without an error, and no other device ever got the
      // key. Without a fingerprint the next sync sends them again.
      final aiUploaded = uploaded.where(aiStores.containsKey).toSet();
      try {
        await backend.saveCredentials(merged).timeout(credentialRequestTimeout);
      } on TimeoutException {
        rethrow;
      } catch (_) {
        if (aiUploaded.isEmpty) rethrow;
        // Or it refuses the whole set because of them. That must not stop
        // the providers from syncing: if it takes the set as it was before
        // the new AI entries, those were the reason.
        for (final key in aiUploaded) {
          final before = remote[key];
          if (before == null) {
            merged.remove(key);
          } else {
            merged[key] = before;
          }
        }
        await backend.saveCredentials(merged).timeout(credentialRequestTimeout);
        notKept.addAll(aiUploaded);
      }
      // The payload sent is the complete credential set. When it drops keys
      // (a disconnect), make sure the account really lost them: a backend
      // that merged instead of replacing would bring the old credential back
      // on the next sync. The removal then stays pending and is retried.
      final dropped = remote.keys.where((key) => !merged.containsKey(key));
      if (dropped.isNotEmpty || aiUploaded.length > notKept.length) {
        final after =
            await backend.loadCredentials().timeout(credentialRequestTimeout);
        if (dropped.any((key) => after[key]?.isNotEmpty ?? false)) {
          throw StateError('The account kept removed provider credentials.');
        }
        notKept.addAll(aiUploaded.where((key) => after[key]?.isEmpty ?? true));
      }
    }

    final now = {...local, ...restore}
      ..removeWhere((key, _) => notKept.contains(key));
    // AI keys left out of this sync keep their earlier bookkeeping.
    await _writeCredentialSyncState(
      _CredentialSyncState(
        userId: user.id,
        synced: {
          for (final entry in state.synced.entries)
            if (untouched.contains(entry.key)) entry.key: entry.value,
          for (final entry in now.entries) entry.key: _fingerprint(entry.value),
        },
        removed: state.removed.where(untouched.contains).toSet(),
      ),
      userId: user.id,
    );
    final chosenProvider = aiRestored.contains(ProviderChoiceStore.accountKey)
        ? ProviderChoiceStore.nameOf(restore[ProviderChoiceStore.accountKey]!)
        : null;
    return (
      summary: ProviderCredentialSummary(
        restored: _providersOf(restore.keys),
        uploaded: _providersOf(uploaded),
        inAccount: _providersOf(merged.keys),
        onDevice: _providersOf(now.keys),
        ai: AiCredentialSummary(
          restored: _keyOwnersOf(aiRestored),
          uploaded: _keyOwnersOf(uploaded.difference(notKept)),
          inAccount: _keyOwnersOf(
              merged.keys.where((key) => !notKept.contains(key))),
          notSavedHere: _keyOwnersOf(notSavedHere),
          notKept: _keyOwnersOf(notKept),
          unreadable: _keyOwnersOf(untouched).isNotEmpty,
          provider: chosenProvider,
          missing: _keyOwnersOf({...merged.keys, ...local.keys}).isEmpty,
        ),
      ),
      pending: {...notKept, ...notSavedHere, ...untouched},
      notKept: notKept,
    );
  }

  /// Whose AI Sinhala keys are among [keys]. Names only, never values.
  static Set<String> _keyOwnersOf(Iterable<String> keys) =>
      keys.map(AiSubtitleKeySlots.ownerOf).whereType<String>().toSet();

  /// The providers that own any of [keys]. Key names only, never values.
  static Set<CloudProvider> _providersOf(Iterable<String> keys) => {
        for (final entry in _providerCredentialKeys.entries)
          if (entry.value.any(keys.contains)) entry.key,
      };

  static String _fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  static Future<_CredentialSyncState> _readCredentialSyncState() async {
    try {
      final raw = await _secureStorage.read(key: _credentialSyncStateKey);
      if (raw == null || raw.isEmpty) return _CredentialSyncState();
      final json = jsonDecode(raw);
      if (json is! Map) return _CredentialSyncState();
      final synced = json['synced'];
      final removed = json['removed'];
      return _CredentialSyncState(
        userId: json['user']?.toString(),
        synced: synced is Map
            ? synced.map((k, v) => MapEntry(k.toString(), v.toString()))
            : null,
        removed:
            removed is List ? removed.map((e) => e.toString()).toSet() : null,
      );
    } catch (_) {
      return _CredentialSyncState();
    }
  }

  static Future<void> _writeCredentialSyncState(
    _CredentialSyncState state, {
    required String userId,
  }) {
    return _secureStorage.write(
      key: _credentialSyncStateKey,
      value: jsonEncode({
        'user': userId,
        'synced': state.synced,
        'removed': state.removed.toList()..sort(),
      }),
    );
  }

  /// Merges the account into this device and this device into the account.
  ///
  /// Provider credentials and account state (library, watchlist, progress,
  /// preferences) sync independently: a failure in one never stops or undoes
  /// the other, and each is reported in the result. Never throws for a sync
  /// failure; a failed part keeps this device's data as it is and the next
  /// sync retries it. No backend detail is kept in the result.
  static Future<OrvixSyncResult> mergeCloudIntoLocal() async {
    final user = currentUser;
    if (user == null || !_cloudWritesAllowed(user)) {
      return OrvixSyncResult.skipped;
    }

    OrvixSyncStatus credentials;
    ProviderCredentialSummary? providers;
    try {
      providers =
          (await _serializeCredentials(() => _syncCredentials(user)))?.summary;
      credentials =
          providers != null ? OrvixSyncStatus.synced : OrvixSyncStatus.skipped;
    } catch (error) {
      _logSyncFailure('provider credentials', error);
      credentials = OrvixSyncStatus.failed;
    }

    OrvixSyncStatus state;
    try {
      state = await _mergeUserState(user)
          ? OrvixSyncStatus.synced
          : OrvixSyncStatus.skipped;
    } catch (error) {
      _logSyncFailure('account data', error);
      state = OrvixSyncStatus.failed;
    }
    _syncRevision.value++;
    return OrvixSyncResult(
        credentials: credentials, state: state, providers: providers);
  }

  /// Only the error type is logged: backend messages may echo request data.
  static void _logSyncFailure(String part, Object error) {
    debugPrint('Orvix account sync: $part did not sync (${error.runtimeType}).');
  }

  /// Returns false when nothing was synced because the account may no
  /// longer be written to.
  static Future<bool> _mergeUserState(OrvixAccountUser user) async {
    if (!_cloudWritesAllowed(user)) return false;
    final prefs = await SharedPreferences.getInstance();
    final stored = await backend.loadUserState(user.id);
    if (!_cloudWritesAllowed(user)) return false;

    if (stored == null) {
      await pushLocalStateIfSignedIn();
      return true;
    }

    final remote = Map<String, dynamic>.from(stored);
    final localWatchlist = _asList(
        _decodeJsonValue(prefs.getString(_watchlistKey), const <dynamic>[]));
    final localLibrary = _asList(
        _decodeJsonValue(prefs.getString(_libraryKey), const <dynamic>[]));
    final localProgress = _asMap(_decodeJsonValue(
        prefs.getString(_progressKey), const <String, dynamic>{}));

    final mergedWatchlist =
        _mergeMediaLists(_asList(remote['watchlist']), localWatchlist);
    final mergedLibrary =
        _mergeMediaLists(_asList(remote['library']), localLibrary);
    final mergedProgress =
        _mergeProgress(_asMap(remote['progress']), localProgress);

    await prefs.setString(_watchlistKey, jsonEncode(mergedWatchlist));
    await prefs.setString(_libraryKey, jsonEncode(mergedLibrary));
    await prefs.setString(_progressKey, jsonEncode(mergedProgress));

    final remotePreferences = _asMap(remote['preferences'])
      ..removeWhere((key, _) => _localOnlyPreferenceKeys.contains(key));
    await _restorePreferences(prefs, remotePreferences);

    // Local keys win only when they actually exist on this device. This keeps
    // intentional local changes while allowing a fresh install to inherit the cloud.
    final mergedPreferences = <String, dynamic>{
      ...remotePreferences,
      ..._collectAppPreferences(prefs),
    };

    if (!_cloudWritesAllowed(user)) return false;
    await backend.saveUserState(user.id, {
      'watchlist': mergedWatchlist,
      'library': mergedLibrary,
      'progress': mergedProgress,
      'home_sections':
          mergedPreferences['pikora_home_sections_v1'] ?? const <dynamic>[],
      'preferred_cloud':
          mergedPreferences['orvix_preferred_cloud_v1']?.toString() ?? 'pikpak',
      'preferences': mergedPreferences,
    });
    return true;
  }

  static dynamic _decodeJsonValue(String? raw, dynamic fallback) {
    if (raw == null || raw.isEmpty) return fallback;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return fallback;
    }
  }

  static List<dynamic> _asList(dynamic value) =>
      value is List ? List<dynamic>.from(value) : <dynamic>[];

  static Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return Map<String, dynamic>.from(value);
    if (value is Map) {
      return value.map((key, value) => MapEntry(key.toString(), value));
    }
    return <String, dynamic>{};
  }

  static List<dynamic> _mergeMediaLists(
      List<dynamic> remote, List<dynamic> local) {
    final merged = <String, dynamic>{};

    void addAll(List<dynamic> values) {
      for (final entry in values) {
        if (entry is! Map) continue;
        final map = entry.map((key, value) => MapEntry(key.toString(), value));
        final id = map['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final kind = map['kind']?.toString() ?? 'movie';
        merged['$kind:$id'] = map;
      }
    }

    addAll(remote);
    addAll(local);
    return merged.values.toList(growable: false);
  }

  static Map<String, dynamic> _mergeProgress(
    Map<String, dynamic> remote,
    Map<String, dynamic> local,
  ) {
    final merged = <String, dynamic>{...remote};
    for (final entry in local.entries) {
      final existing = merged[entry.key];
      if (existing is! Map || entry.value is! Map) {
        merged[entry.key] = entry.value;
        continue;
      }
      final existingMap =
          existing.map((key, value) => MapEntry(key.toString(), value));
      final localMap = (entry.value as Map)
          .map((key, value) => MapEntry(key.toString(), value));
      final remoteAt =
          DateTime.tryParse(existingMap['updatedAt']?.toString() ?? '');
      final localAt =
          DateTime.tryParse(localMap['updatedAt']?.toString() ?? '');
      if (remoteAt == null || (localAt != null && localAt.isAfter(remoteAt))) {
        merged[entry.key] = localMap;
      }
    }
    return merged;
  }

  static Map<String, dynamic> _collectAppPreferences(SharedPreferences prefs) {
    final out = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith('orvix_') && !key.startsWith('pikora_')) continue;
      if (key == _watchlistKey || key == _libraryKey || key == _progressKey)
        continue;
      if (_localOnlyPreferenceKeys.contains(key)) continue;
      final value = prefs.get(key);
      if (value is String ||
          value is bool ||
          value is int ||
          value is double ||
          value is List<String>) {
        out[key] = value;
      }
    }
    return out;
  }

  static Future<void> _restorePreferences(
    SharedPreferences prefs,
    Map<String, dynamic> values,
  ) async {
    for (final entry in values.entries) {
      final key = entry.key;
      if (!key.startsWith('orvix_') && !key.startsWith('pikora_')) continue;
      if (_localOnlyPreferenceKeys.contains(key)) continue;
      if (prefs.containsKey(key)) continue;
      final value = entry.value;
      if (value is String) {
        await prefs.setString(key, value);
      } else if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is int) {
        await prefs.setInt(key, value);
      } else if (value is double) {
        await prefs.setDouble(key, value);
      } else if (value is List) {
        await prefs.setStringList(
            key, value.map((e) => e.toString()).toList(growable: false));
      }
    }
  }
}

/// How one part of an account sync ended.
enum OrvixSyncStatus {
  synced,

  /// Could not sync; this device keeps its data and the next sync retries.
  failed,

  /// Not attempted: not signed in, or the account is being deleted.
  skipped,
}

/// The outcome of one account sync. Provider credentials and account state
/// (library, watchlist, progress and preferences) are reported separately
/// because one can sync while the other fails. Holds no backend detail, so
/// it is safe to show.
class OrvixSyncResult {
  const OrvixSyncResult({
    required this.credentials,
    required this.state,
    this.providers,
  });

  static const skipped = OrvixSyncResult(
    credentials: OrvixSyncStatus.skipped,
    state: OrvixSyncStatus.skipped,
  );

  final OrvixSyncStatus credentials;
  final OrvixSyncStatus state;

  /// Which providers the credential sync restored, uploaded and found in
  /// the account. Null when the credential sync did not complete.
  final ProviderCredentialSummary? providers;

  bool get credentialsFailed => credentials == OrvixSyncStatus.failed;
  bool get stateFailed => state == OrvixSyncStatus.failed;
  bool get hasFailure => credentialsFailed || stateFailed;

  /// What did not sync, as one or two sentences for the user, or null when
  /// nothing failed. Callers add how to retry.
  String? get problem {
    if (credentialsFailed && stateFailed) {
      return 'Your cloud data did not sync.';
    }
    if (credentialsFailed) {
      return 'Your library, watchlist, progress and settings synced, but your '
          'cloud provider connections did not. Providers connected on this '
          'device stay connected. AI Sinhala keys did not sync either.';
    }
    if (stateFailed) {
      return 'Your cloud provider connections synced, but your library, '
          'watchlist, progress and settings did not.';
    }
    return null;
  }
}

/// A successful sign-in, sign-up or email verification, with the sync that
/// followed it. A sync problem never means the sign-in failed.
class OrvixSignInResult extends OrvixAuthResult {
  OrvixSignInResult(OrvixAuthResult auth, {this.sync})
      : super(user: auth.user, hasSession: auth.hasSession);

  /// Null when no sync ran (no session yet).
  final OrvixSyncResult? sync;
}

/// What one credential sync did, per provider. Holds provider names only,
/// never a credential value, so it is safe to show.
class ProviderCredentialSummary {
  const ProviderCredentialSummary({
    this.restored = const {},
    this.uploaded = const {},
    this.inAccount = const {},
    this.onDevice = const {},
    this.ai = const AiCredentialSummary(),
  });

  /// Copied from the account onto this device by this sync.
  final Set<CloudProvider> restored;

  /// Sent from this device to the account by this sync.
  final Set<CloudProvider> uploaded;

  /// Saved in the account after this sync.
  final Set<CloudProvider> inAccount;

  /// Connected on this device after this sync.
  final Set<CloudProvider> onDevice;

  /// The AI Sinhala keys, which travel with the provider credentials.
  final AiCredentialSummary ai;

  static String _names(Set<CloudProvider> providers) => _listOf([
        for (final provider in CloudProvider.values)
          if (providers.contains(provider)) provider.label,
      ]);

  static String _listOf(List<String> names) {
    if (names.length <= 1) return names.join();
    return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  }

  /// What happened to the provider connections and, on a line of its own, to
  /// the AI Sinhala keys, for Sync now. [usesAiSinhala] says whether AI
  /// Sinhala is on here, so that a missing key is worth a line.
  String describe({bool usesAiSinhala = false}) {
    final parts = <String>[];
    if (restored.isNotEmpty) {
      parts.add('${_names(restored)} connected from your Orvix account. '
          'Clouds checks the connection with the provider when you open it.');
    }
    if (uploaded.isNotEmpty) {
      parts.add('${_names(uploaded)} saved to your Orvix account.');
    }
    if (parts.isEmpty) {
      if (inAccount.isEmpty) {
        parts.add('Your Orvix account has no saved provider connections. '
            'Connect the provider in Clouds on a device signed in to this '
            'account; it is saved to the account automatically.');
      } else {
        parts.add('Provider connections are up to date: '
            '${_names(inAccount.union(onDevice))}.');
      }
    }
    final aiKeys = ai.describe(usesAiSinhala: usesAiSinhala);
    return [parts.join(' '), if (aiKeys != null) aiKeys].join('\n');
  }
}

/// What one credential sync did with the AI Sinhala keys. Holds the names of
/// the services they belong to, never a key, so it is safe to show.
class AiCredentialSummary {
  const AiCredentialSummary({
    this.restored = const {},
    this.uploaded = const {},
    this.inAccount = const {},
    this.notSavedHere = const {},
    this.notKept = const {},
    this.unreadable = false,
    this.provider,
    this.missing = false,
  });

  /// Copied from the account onto this device by this sync.
  final Set<String> restored;

  /// Sent from this device to the account by this sync.
  final Set<String> uploaded;

  /// Saved in the account after this sync.
  final Set<String> inAccount;

  /// In the account, but this device could not save them.
  final Set<String> notSavedHere;

  /// Sent to the account, which did not have them when it was read back.
  final Set<String> notKept;

  /// Some keys on this device could not be read and were left alone.
  final bool unreadable;

  /// The Engine V2 provider this sync selected on this device.
  final String? provider;

  /// No key is on this device or in the account.
  final bool missing;

  /// How a key gets onto a TV without the account.
  static const pairOnTv = 'On the TV, open Settings, AI Sinhala V2 settings, '
      'and use Pair via Phone QR.';

  static String _keys(Set<String> owners) =>
      '${ProviderCredentialSummary._listOf(owners.toList()..sort())} '
      '${owners.length == 1 ? 'key' : 'keys'}';

  /// One line, or null when there is nothing to say about AI Sinhala.
  String? describe({bool usesAiSinhala = false}) {
    final parts = [
      if (restored.isNotEmpty) '${_keys(restored)} copied to this device.',
      if (provider != null) 'Engine V2 now translates with $provider.',
      if (uploaded.isNotEmpty) '${_keys(uploaded)} saved to your account.',
      if (notSavedHere.isNotEmpty)
        '${_keys(notSavedHere)} could not be saved on this device.',
      if (notKept.isNotEmpty)
        'Your account did not keep the ${_keys(notKept)}, so your other '
            'devices cannot get it. $pairOnTv',
      if (unreadable) 'A key saved on this device could not be read.',
    ];
    if (parts.isEmpty && inAccount.isNotEmpty) {
      parts.add('${_keys(inAccount)} up to date.');
    }
    if (parts.isEmpty && missing && usesAiSinhala) {
      parts.add(PlatformProfile.isAndroidTv
          ? 'Your account has no Gemini key yet. Save it in Settings on your '
              'phone, signed in to this account, or use Pair via Phone QR in '
              'AI Sinhala V2 settings.'
          : 'No Gemini key on this device or in your account.');
    }
    return parts.isEmpty ? null : 'AI Sinhala: ${parts.join(' ')}';
  }
}

/// What happened to the account copy of a provider credential change.
enum ProviderCredentialSyncResult {
  /// Not signed in: the change stays on this device.
  localOnly,

  /// The account copy matches this device.
  synced,

  /// The account could not be updated. This device keeps its credentials
  /// and the next sync retries.
  failed,

  /// The account answered but does not keep this AI Sinhala entry, so other
  /// devices cannot get it from there. This device keeps it and the next
  /// sync sends it again.
  notKept,
}

/// What this device last reconciled with one account's credential cloud
/// copy. Holds only SHA-256 fingerprints and key names, never values.
class _CredentialSyncState {
  _CredentialSyncState({
    this.userId,
    Map<String, String>? synced,
    Set<String>? removed,
  })  : synced = synced ?? <String, String>{},
        removed = removed ?? <String>{};

  final String? userId;

  /// Key -> fingerprint of this device's value after the last sync.
  final Map<String, String> synced;

  /// Keys of providers disconnected here whose removal has not reached the
  /// cloud yet.
  final Set<String> removed;
}
