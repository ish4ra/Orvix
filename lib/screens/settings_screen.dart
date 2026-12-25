import 'dart:io';

import 'package:flutter/material.dart';

import '../ai_subtitles/secrets/ai_credential_sync.dart';
import '../ai_subtitles/secrets/key_vault.dart';
import '../ai_subtitles/ui/desktop/ai_subtitle_v2_desktop_settings.dart';
import '../ai_subtitles/ui/phone/ai_subtitle_v2_phone_settings.dart';
import '../ai_subtitles/ui/shared/ai_subtitle_v2_surface.dart';
import '../ai_subtitles/ui/tv/ai_subtitle_v2_tv_settings.dart';
import '../desktop/desktop_style.dart';
import '../desktop/desktop_widgets.dart';
import '../services/ai_sinhala_preferences_service.dart';
import '../services/ai_sinhala_subtitle_service.dart';
import '../services/ai_translation_credentials_service.dart';
import '../services/online_subtitle_service.dart';
import '../services/orvix_account_service.dart';
import '../services/player_engine_preferences_service.dart';
import '../services/source_start_preferences_service.dart';
import '../services/subtitle_preferences_service.dart';
import '../models/media_item.dart';
import '../services/platform_profile.dart';
import '../services/skip_segment_service.dart';
import '../services/watch_party/watch_party_feature.dart';
import '../tv/tv_focus.dart';
import '../tv/tv_theme.dart';
import '../tv/tv_widgets.dart';
import '../widgets/update_check_section.dart';
import '../widgets/watch_party_entry.dart';

/// Preferred online subtitle languages, in picker order.
const _subtitleLanguages = <(String, String)>[
  ('eng', 'English'),
  ('sin', 'Sinhala'),
  ('tam', 'Tamil'),
  ('hin', 'Hindi'),
  ('spa', 'Spanish'),
  ('fre', 'French'),
  ('ger', 'German'),
  ('ita', 'Italian'),
  ('por', 'Portuguese'),
  ('dut', 'Dutch'),
  ('rus', 'Russian'),
  ('ara', 'Arabic'),
  ('jpn', 'Japanese'),
  ('kor', 'Korean'),
  ('chi', 'Chinese'),
  ('ind', 'Indonesian'),
  ('tur', 'Turkish'),
];

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.onOpenMedia, this.onOpenWatchParty});

  /// Opens a title's details. Used by Watch Party to take a participant to
  /// the room's title.
  final Future<void> Function(MediaItem item)? onOpenMedia;

  /// Shows Watch Party's own navigation destination, in builds that have
  /// one. Without it the Watch Party entry opens the room screen on top.
  final VoidCallback? onOpenWatchParty;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _aiSinhala;
  String? _preferredSubtitleLanguage;
  PlayerEnginePreference? _playerEngine;
  SourceStartMode? _sourceStart;
  bool? _skipSegments;
  bool _hasGeminiKey = false;

  /// A Gemini key entered for Engine V2, which only Engine V2 uses.
  bool _hasV2GeminiKey = false;

  /// This page stays alive while Account syncs, and a sync can fill in both
  /// the preferences and the Gemini key it shows.
  final Listenable _accountSync = Listenable.merge([
    OrvixAccountService.syncRevision,
    OrvixAccountService.aiSubtitleCredentialRevision,
  ]);

  @override
  void initState() {
    super.initState();
    _accountSync.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _accountSync.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final enabled = await AiSinhalaPreferencesService.isEnabled();
    final language = await SubtitlePreferencesService.preferredLanguage();
    final playerEngine = await PlayerEnginePreferencesService.get();
    final sourceStart =
        await SourceStartPreferencesService.get(_sourceStartSurface);
    final skipSegments = await SkipSegmentPreferencesService.isEnabled();
    final hasGeminiKey = await AiTranslationCredentialsService.hasGeminiApiKey();
    var hasV2GeminiKey = false;
    if (PlatformProfile.isAndroidTv && !hasGeminiKey) {
      try {
        hasV2GeminiKey =
            await KeyVault().locate(AiSubtitleKeySlots.gemini) != null;
      } catch (_) {
        // Shown as not set.
      }
    }
    if (!mounted) return;
    setState(() {
      _aiSinhala = enabled;
      _preferredSubtitleLanguage =
          OnlineSubtitleService.normalizeLanguage(language);
      _playerEngine = playerEngine;
      _sourceStart = sourceStart;
      _skipSegments = skipSegments;
      _hasGeminiKey = hasGeminiKey;
      _hasV2GeminiKey = hasV2GeminiKey;
    });
  }

  Future<void> _setPlayerEngine(PlayerEnginePreference value) async {
    setState(() => _playerEngine = value);
    await PlayerEnginePreferencesService.set(value);
  }

  SourceStartSurface get _sourceStartSurface =>
      SourceStartPreferencesService.surfaceFor(
        androidPlayback: Platform.isAndroid || PlatformProfile.isAndroidTv,
        androidTv: PlatformProfile.isAndroidTv,
      );

  Future<void> _setSourceStart(SourceStartMode value) async {
    setState(() => _sourceStart = value);
    await SourceStartPreferencesService.set(_sourceStartSurface, value);
  }

  static const _sourceStartLabels = <SourceStartMode, String>{
    SourceStartMode.autoPlayBest: 'Auto-play best source',
    SourceStartMode.chooseFromList: 'Choose from source list',
  };

  /// Shorter Android TV tab labels, so both choices fit on one row.
  static const _tvSourceStartLabels = <SourceStartMode, String>{
    SourceStartMode.autoPlayBest: 'Auto-play best',
    SourceStartMode.chooseFromList: 'Choose from list',
  };

  /// What the selected start mode does, and this product's default.
  String _sourceStartHelp({bool tv = false}) {
    final fallback = SourceStartPreferencesService.defaultFor(
      _sourceStartSurface,
    );
    final mode = _sourceStart ?? fallback;
    final labels = tv ? _tvSourceStartLabels : _sourceStartLabels;
    final what = mode == SourceStartMode.autoPlayBest
        ? 'Play starts a pinned source, a direct link or a Free P2P torrent '
            'that a live check confirmed is delivering video. If no torrent '
            'is confirmed live, the source list opens with the check '
            'results.'
        : 'Play always opens the source list, with the healthiest sources '
            'ranked first.';
    return '$what Default on this device: ${labels[fallback]}.';
  }

  Future<void> _setPreferredSubtitleLanguage(String language) async {
    final normalized = OnlineSubtitleService.normalizeLanguage(language);
    setState(() => _preferredSubtitleLanguage = normalized);
    await SubtitlePreferencesService.setPreferredLanguage(normalized);
  }

  Future<void> _setSkipSegments(bool enabled) async {
    setState(() => _skipSegments = enabled);
    await SkipSegmentPreferencesService.setEnabled(enabled);
  }

  Future<void> _configureGeminiKey() async {
    final controller = TextEditingController();
    var obscure = true;
    final saved = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Gemini API key'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'The current AI Sinhala engine needs a Gemini API key on this device before it starts. The key is stored in this device’s secure storage and, while you are signed in, in your Orvix account, so your other devices get it when they sync. It is sent with each translation request: to the Orvix translation endpoint, or directly to Google when Engine V2 is on.',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  obscureText: obscure,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Gemini API key',
                    hintText: 'Paste API key',
                    suffixIcon: IconButton(
                      onPressed: () => setDialogState(() => obscure = !obscure),
                      icon: Icon(obscure
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    // Not disposed here: the closing dialog still draws the field. Nothing
    // else holds the controller, so it goes away with the dialog.
    if (saved == null || saved.trim().isEmpty) return;
    await AiTranslationCredentialsService.setGeminiApiKey(saved);
    if (mounted) setState(() => _hasGeminiKey = true);
    final sync = await OrvixAccountService.aiTranslationKeySaved();
    _showGeminiKeyMessage(switch (sync) {
      ProviderCredentialSyncResult.synced =>
        'Gemini API key saved and synced to your Orvix account.',
      ProviderCredentialSyncResult.localOnly =>
        'Gemini API key saved securely on this device.',
      ProviderCredentialSyncResult.failed =>
        'Gemini API key saved on this device. It did not reach your Orvix account yet; Sync now tries again.',
      ProviderCredentialSyncResult.notKept =>
        'Gemini API key saved on this device. Your Orvix account did not keep it, so other devices cannot get it from there. ${AiCredentialSummary.pairOnTv}',
    });
  }

  Future<void> _removeGeminiKey() async {
    await AiTranslationCredentialsService.clearGeminiApiKey();
    if (mounted) setState(() => _hasGeminiKey = false);
    final sync = await OrvixAccountService.aiTranslationKeyRemoved();
    _showGeminiKeyMessage(switch (sync) {
      ProviderCredentialSyncResult.synced =>
        'Gemini API key removed from this device and your Orvix account.',
      ProviderCredentialSyncResult.localOnly =>
        'Gemini API key removed from this device.',
      ProviderCredentialSyncResult.failed ||
      ProviderCredentialSyncResult.notKept =>
        'Gemini API key removed from this device. Your Orvix account still has it; the next sync removes it.',
    });
  }

  void _showGeminiKeyMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setAiSinhala(bool enabled) async {
    setState(() => _aiSinhala = enabled);
    await AiSinhalaPreferencesService.setEnabled(enabled);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          enabled
              ? 'AI Sinhala subtitles enabled. Orvix uses the video’s own synced English text track as the timing ground truth, matches an OpenSubtitles transcript by dialogue, pre-translates the full transcript, then shows Sinhala on the video’s real cue events.'
              : 'AI Sinhala subtitles disabled.',
        ),
      ),
    );
  }

  String _languageLabel(String? code) {
    final value =
        code ?? SubtitlePreferencesService.defaultPreferredLanguage;
    for (final (language, label) in _subtitleLanguages) {
      if (language == value) return label;
    }
    return value.toUpperCase();
  }

  Future<void> _chooseTvSubtitleLanguage() async {
    final value = await showTvOptionsDialog<String>(
      context,
      title: 'Online subtitle language',
      options: _subtitleLanguages,
      selected: _preferredSubtitleLanguage ??
          SubtitlePreferencesService.defaultPreferredLanguage,
    );
    if (value != null && mounted) await _setPreferredSubtitleLanguage(value);
  }

  Future<void> _manageTvGeminiKey() async {
    if (!_hasGeminiKey) return _configureGeminiKey();
    final action = await showTvOptionsDialog<String>(
      context,
      title: 'Gemini translation key',
      options: const [('replace', 'Replace key'), ('remove', 'Remove key')],
      selected: 'replace',
    );
    if (!mounted) return;
    if (action == 'replace') await _configureGeminiKey();
    if (action == 'remove') await _removeGeminiKey();
  }

  Widget _tvSection(String title, List<Widget> tiles) => Padding(
        padding: const EdgeInsets.only(bottom: 26),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TvSectionHeader(title),
            const SizedBox(height: 12),
            for (final tile in tiles) ...[
              tile,
              const SizedBox(height: 10),
            ],
          ],
        ),
      );

  Widget _buildTv(BuildContext context) {
    final engine = _playerEngine;
    const engines = [
      (PlayerEnginePreference.auto, 'Auto', Icons.alt_route_rounded),
      (PlayerEnginePreference.exoPlayer, 'ExoPlayer', Icons.android_rounded),
      (PlayerEnginePreference.mpv, 'MPV', Icons.smart_display_rounded),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        TvMetrics.pageHorizontal,
        TvMetrics.pageTop,
        TvMetrics.pageHorizontal,
        TvMetrics.pageBottom,
      ),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const TvPageHeader(
                  title: 'Settings',
                  subtitle: 'Playback and subtitle preferences for Orvix.',
                ),
                const SizedBox(height: 24),
                _tvSection('App updates', const [TvUpdateCheckSection()]),
                if (WatchPartyFeature.enabled)
                  _tvSection('Watch Party', [
                    WatchPartyEntry(
                      onOpenMedia: widget.onOpenMedia,
                      onOpen: widget.onOpenWatchParty,
                      tv: true,
                    ),
                  ]),
                _tvSection('Player engine', [
                  TvTabGroup(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final (value, label, icon) in engines)
                          TvTab(
                            key: ValueKey('tv-settings-engine-${value.name}'),
                            label: label,
                            icon: icon,
                            selected: engine == value,
                            preferred: value == PlayerEnginePreference.auto,
                            onPressed: () => _setPlayerEngine(value),
                          ),
                      ],
                    ),
                  ),
                  const Text(
                    'Auto: ExoPlayer on Android TV, with embedded, external and OpenSubtitles subtitles and full subtitle styling. With AI Sinhala on, Free P2P plays in MPV automatically. If ExoPlayer cannot play a stream, its error screen offers MPV. MPV stays available here.',
                    style: TvText.caption,
                  ),
                ]),
                _tvSection('When you press Play', [
                  TvTabGroup(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        TvTab(
                          key: const ValueKey('tv-settings-start-list'),
                          label: _tvSourceStartLabels[
                              SourceStartMode.chooseFromList]!,
                          icon: Icons.format_list_bulleted_rounded,
                          selected:
                              _sourceStart == SourceStartMode.chooseFromList,
                          onPressed: () =>
                              _setSourceStart(SourceStartMode.chooseFromList),
                        ),
                        TvTab(
                          key: const ValueKey('tv-settings-start-auto'),
                          label: _tvSourceStartLabels[
                              SourceStartMode.autoPlayBest]!,
                          icon: Icons.play_circle_rounded,
                          selected:
                              _sourceStart == SourceStartMode.autoPlayBest,
                          onPressed: () =>
                              _setSourceStart(SourceStartMode.autoPlayBest),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    'Play, Continue Watching and the next episode follow '
                    'this choice; episodes and Sources always open the '
                    'source browser. ${_sourceStartHelp(tv: true)}',
                    style: TvText.caption,
                  ),
                ]),
                _tvSection('Playback', [
                  TvSettingsTile(
                    key: const ValueKey('tv-settings-skip'),
                    icon: Icons.fast_forward_rounded,
                    title: 'Skip intro, recap and outro',
                    subtitle:
                        'Use community timestamps from IntroDB to show skip actions during playback. Falls back to normal playback when no timestamp is available.',
                    toggle: _skipSegments ?? true,
                    enabled: _skipSegments != null,
                    onPressed: () => _setSkipSegments(!(_skipSegments ?? true)),
                  ),
                ]),
                _tvSection('Subtitles', [
                  TvSettingsTile(
                    key: const ValueKey('tv-settings-language'),
                    icon: Icons.closed_caption_rounded,
                    title: 'Online subtitle language',
                    subtitle:
                        'Placed first in the online subtitle picker. Every language returned by the addon stays selectable.',
                    value: _languageLabel(_preferredSubtitleLanguage),
                    onPressed: _chooseTvSubtitleLanguage,
                  ),
                  TvSettingsTile(
                    key: const ValueKey('tv-settings-ai-sinhala'),
                    icon: Icons.translate_rounded,
                    title: 'AI Sinhala subtitles',
                    badge: 'BETA',
                    subtitle: AiSinhalaSubtitleService.canTranslate
                        ? 'Translates English subtitles to Sinhala while a title plays in MPV. Needs a Gemini API key on this device.'
                        : 'Sign in to your Orvix account first.',
                    toggle: _aiSinhala ?? false,
                    enabled: _aiSinhala != null,
                    onPressed: () => _setAiSinhala(!(_aiSinhala ?? false)),
                  ),
                  TvSettingsTile(
                    key: const ValueKey('tv-settings-gemini'),
                    icon: Icons.key_rounded,
                    title: 'Gemini translation key',
                    subtitle:
                        'Required for AI Sinhala. A key added on your phone or computer arrives with Sync now on the Account page.',
                    value: _hasGeminiKey
                        ? 'Configured'
                        : _hasV2GeminiKey
                            ? 'Engine V2 only'
                            : 'Not set',
                    onPressed: _manageTvGeminiKey,
                  ),
                  const AiSubtitleV2TvEntry(),
                ]),
                _tvSection('Built-in addon stack', const [
                  TvInfoCard(
                    icon: Icons.local_movies_rounded,
                    title: 'AIO Metadata + Cinemeta',
                    text:
                        'Rich metadata first, with Cinemeta v3 as the built-in movie/series fallback.',
                  ),
                  TvInfoCard(
                    icon: Icons.subtitles_rounded,
                    title: 'OpenSubtitles + SubDL fallback',
                    text:
                        'OpenSubtitles v3 powers the online picker; AI Sinhala also uses official OpenSubtitles exact-file matching and a server-side SubDL transcript fallback automatically.',
                  ),
                  TvInfoCard(
                    icon: Icons.hub_rounded,
                    title: 'Torrentio + provider pool',
                    text:
                        'Torrentio-compatible results plus the default Comet and MediaFusion provider pool. AIOStreams remains optional.',
                  ),
                ]),
                _tvSection('Diagnostics', const [
                  TvInfoCard(
                    icon: Icons.shield_rounded,
                    title: 'Diagnostics',
                    text:
                        'Orvix uses limited technical diagnostics to improve reliability, performance, and compatibility across devices. Orvix does not store raw IP addresses, precise location, or unique hardware identifiers.',
                  ),
                ]),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (PlatformProfile.isAndroidTv) return _buildTv(context);
    final enabled = _aiSinhala;
    return ListView(
      padding: const EdgeInsets.all(34),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Settings',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: headingWeight,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                'Playback and subtitle preferences for Orvix.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 26),
              const UpdateCheckCard(),
              const SizedBox(height: 22),
              if (WatchPartyFeature.enabled) ...[
                WatchPartyEntry(
                  onOpenMedia: widget.onOpenMedia,
                  onOpen: widget.onOpenWatchParty,
                ),
                const SizedBox(height: 22),
              ],
              Container(
                padding: const EdgeInsets.all(18),
                decoration: _sectionBox,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.play_circle_outline_rounded),
                        const SizedBox(width: 10),
                        Text('Player engine', style: _sectionTitle),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      Platform.isAndroid
                          ? 'Choose how Orvix plays video on Android mobile and Android TV.'
                          : 'MPV is used on this platform. ExoPlayer is available on Android mobile and Android TV.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _EngineChoice(
                          selected:
                              _playerEngine == PlayerEnginePreference.auto,
                          icon: Icons.alt_route_rounded,
                          label: 'Auto',
                          enabled: Platform.isAndroid,
                          onPressed: () => _setPlayerEngine(
                            PlayerEnginePreference.auto,
                          ),
                        ),
                        _EngineChoice(
                          selected:
                              _playerEngine == PlayerEnginePreference.exoPlayer,
                          icon: Icons.android_rounded,
                          label: 'ExoPlayer',
                          enabled: Platform.isAndroid,
                          onPressed: () => _setPlayerEngine(
                            PlayerEnginePreference.exoPlayer,
                          ),
                        ),
                        _EngineChoice(
                          selected:
                              _playerEngine == PlayerEnginePreference.mpv ||
                              !Platform.isAndroid,
                          icon: Icons.smart_display_rounded,
                          label: 'MPV',
                          enabled: true,
                          onPressed: () => _setPlayerEngine(
                            PlayerEnginePreference.mpv,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Auto: MPV on Android phones and tablets for now, and ExoPlayer on Android TV. Choose ExoPlayer to try it on this device; its error screen offers MPV if a stream will not play. With AI Sinhala on, Free P2P plays in MPV.',
                      style: TextStyle(
                        color: _noteColor,
                        fontSize: 12.5,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              Container(
                key: const ValueKey('settings-source-start'),
                padding: const EdgeInsets.all(18),
                decoration: _sectionBox,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.play_arrow_rounded),
                        const SizedBox(width: 10),
                        Flexible(
                          child:
                              Text('When you press Play', style: _sectionTitle),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Play, Continue Watching and the next episode follow this choice. Sources always opens the source list.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _EngineChoice(
                          key: const ValueKey('settings-start-auto'),
                          selected:
                              _sourceStart == SourceStartMode.autoPlayBest,
                          icon: Icons.play_circle_outline_rounded,
                          label: _sourceStartLabels[
                              SourceStartMode.autoPlayBest]!,
                          enabled: _sourceStart != null,
                          onPressed: () =>
                              _setSourceStart(SourceStartMode.autoPlayBest),
                        ),
                        _EngineChoice(
                          key: const ValueKey('settings-start-list'),
                          selected:
                              _sourceStart == SourceStartMode.chooseFromList,
                          icon: Icons.format_list_bulleted_rounded,
                          label: _sourceStartLabels[
                              SourceStartMode.chooseFromList]!,
                          enabled: _sourceStart != null,
                          onPressed: () =>
                              _setSourceStart(SourceStartMode.chooseFromList),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _sourceStartHelp(),
                      style: TextStyle(
                        color: _noteColor,
                        fontSize: 12.5,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              DesktopRow(
                radius: DesktopMetrics.panelRadius,
                builder: (focusNode) => Container(
                  decoration: _sectionBox,
                  child: SwitchListTile.adaptive(
                    focusNode: focusNode,
                    value: _skipSegments ?? true,
                    onChanged: _skipSegments == null ? null : _setSkipSegments,
                    secondary: const Icon(Icons.fast_forward_rounded),
                    title: Text(
                      'Skip intro, recap and outro',
                      style: TextStyle(fontWeight: headingWeight),
                    ),
                    subtitle: const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Use community timestamps from IntroDB to show skip actions during playback. Enabled by default and falls back to normal playback when no timestamp is available.',
                        style: TextStyle(height: 1.45),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              DesktopRow(
                radius: DesktopMetrics.panelRadius,
                builder: (focusNode) => Container(
                  decoration: _sectionBox,
                  child: SwitchListTile.adaptive(
                    focusNode: focusNode,
                    value: enabled ?? false,
                    onChanged: enabled == null ? null : _setAiSinhala,
                    secondary: const Icon(Icons.translate_rounded),
                    title: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'AI Sinhala subtitles',
                          style: TextStyle(fontWeight: headingWeight),
                        ),
                        const _BetaBadge(),
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        AiSinhalaSubtitleService.canTranslate
                            ? 'BETA • Translates English subtitles to Sinhala while a title plays in MPV. Needs a Gemini API key on this device.'
                            : 'BETA • Sign in to your Orvix account first.',
                        style: const TextStyle(height: 1.45),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: desktopOr(
                  DesktopStyle.panel,
                  BoxDecoration(
                    color: const Color(0xFF0B0F0C),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF263827)),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Gemini translation key',
                            style: TextStyle(fontWeight: labelWeight),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _hasGeminiKey
                                ? 'Configured on this device'
                                : 'Required for AI Sinhala. Sent with each translation request.',
                            style: TextStyle(color: _noteColor, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                    if (_hasGeminiKey)
                      TextButton(
                        onPressed: _removeGeminiKey,
                        child: const Text('Remove'),
                      ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _configureGeminiKey,
                      child: Text(_hasGeminiKey ? 'Replace' : 'Add key'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Automatic mode does not trust provider timestamps and does not require users to configure subtitle API keys. OpenSubtitles and the server-side SubDL fallback are built into the AI Sinhala transcript pipeline. Each Sinhala line follows the timing of the video’s own English subtitle track, and that English line stays on screen until its Sinhala is ready. If no safe transcript can be verified, Orvix keeps normal/native subtitles instead of guessing. Engine V2 below is a separate beta: it stays off unless you turn it on, and runs only while AI Sinhala is on.',
                style: TextStyle(
                    fontSize: 12.5, height: 1.5, color: _noteColor),
              ),
              const SizedBox(height: 12),
              AiSubtitleV2Surface.current == AiSubtitleV2Surface.phone
                  ? const AiSubtitleV2PhoneEntry()
                  : const AiSubtitleV2DesktopEntry(),
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: _sectionBox,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.closed_caption_rounded),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            'Online subtitle language',
                            style: _sectionTitle,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'OpenSubtitles v3 is built into Orvix. This language is placed first in the online subtitle picker, but every language returned by the addon remains selectable.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: 300,
                      child: DropdownButtonFormField<String>(
                        value: _preferredSubtitleLanguage ??
                            SubtitlePreferencesService.defaultPreferredLanguage,
                        decoration: const InputDecoration(
                          labelText: 'Preferred language',
                          prefixIcon: Icon(Icons.language_rounded),
                        ),
                        items: [
                          for (final (code, label) in _subtitleLanguages)
                            DropdownMenuItem(
                              value: code,
                              child: Text(label),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            _setPreferredSubtitleLanguage(value);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: _sectionBox,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Built-in addon stack', style: _sectionTitle),
                    const SizedBox(height: 12),
                    const _AddonLine(
                      icon: Icons.local_movies_outlined,
                      title: 'AIO Metadata + Cinemeta',
                      detail:
                          'Rich metadata first, with Cinemeta v3 as the built-in movie/series fallback.',
                    ),
                    const _AddonLine(
                      icon: Icons.subtitles_rounded,
                      title: 'OpenSubtitles + SubDL fallback',
                      detail:
                          'OpenSubtitles v3 powers the online picker; AI Sinhala also uses official OpenSubtitles exact-file matching and a server-side SubDL transcript fallback automatically.',
                    ),
                    const _AddonLine(
                      icon: Icons.hub_rounded,
                      title: 'Torrentio + provider pool',
                      detail:
                          'Torrentio-compatible results plus the default Comet and MediaFusion provider pool. AIOStreams remains optional.',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: _sectionBox,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.shield_outlined),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Diagnostics', style: _sectionTitle),
                          const SizedBox(height: 6),
                          Text(
                            'Orvix uses limited technical diagnostics to improve reliability, performance, and compatibility across devices. Orvix does not store raw IP addresses, precise location, or unique hardware identifiers.',
                            style: TextStyle(color: _noteColor, height: 1.45),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The frame, title and secondary text colour of a Settings section.
BoxDecoration get _sectionBox => desktopOr(
      DesktopStyle.panel,
      BoxDecoration(
        color: const Color(0xFF0D120E),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF263827)),
      ),
    );

TextStyle get _sectionTitle =>
    TextStyle(fontWeight: headingWeight, fontSize: 16);

Color get _noteColor =>
    desktopOr(DesktopColors.textMuted, const Color(0xFF9CA99E));

class _EngineChoice extends StatefulWidget {
  const _EngineChoice({
    super.key,
    required this.selected,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
  });

  final bool selected;
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  State<_EngineChoice> createState() => _EngineChoiceState();
}

class _EngineChoiceState extends State<_EngineChoice> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (PlatformProfile.isDesktop) return _buildDesktop();
    final primary = Theme.of(context).colorScheme.primary;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 90),
      decoration: BoxDecoration(
        color: widget.selected
            ? primary.withValues(alpha: .13)
            : const Color(0xFF151A16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _focused
              ? Colors.white
              : widget.selected
                  ? primary.withValues(alpha: .7)
                  : const Color(0xFF303832),
          width: _focused ? 2 : 1,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          canRequestFocus: widget.enabled,
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          onFocusChange: (value) => setState(() => _focused = value),
          onTap: widget.enabled ? widget.onPressed : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  widget.selected ? Icons.check_rounded : widget.icon,
                  size: 18,
                  color: widget.enabled
                      ? widget.selected
                          ? primary
                          : const Color(0xFFD2D8D3)
                      : const Color(0xFF646C66),
                ),
                const SizedBox(width: 8),
                // A long label wraps on a narrow phone instead of overflowing.
                Flexible(
                  child: Text(
                    widget.label,
                    style: TextStyle(
                      color: widget.enabled
                          ? const Color(0xFFE8ECE9)
                          : const Color(0xFF646C66),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Filled without an outline: lime with black content when chosen.
  Widget _buildDesktop() {
    final chosen = widget.selected && widget.enabled;
    final content = !widget.enabled
        ? DesktopColors.textDim
        : chosen
            ? DesktopColors.onPrimary
            : DesktopColors.text;
    const radius =
        BorderRadius.all(Radius.circular(DesktopMetrics.controlRadius));
    return DesktopFocusRing(
      focused: _focused,
      radius: DesktopMetrics.controlRadius,
      child: Material(
        color: !widget.enabled
            ? DesktopColors.card
            : chosen
                ? DesktopColors.primary
                : DesktopColors.control,
        borderRadius: radius,
        child: InkWell(
          canRequestFocus: widget.enabled,
          focusColor: Colors.transparent,
          borderRadius: radius,
          onFocusChange: (value) => setState(() => _focused = value),
          onTap: widget.enabled ? widget.onPressed : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  widget.selected ? Icons.check_rounded : widget.icon,
                  size: 18,
                  color: content,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    widget.label,
                    style: DesktopText.label.copyWith(color: content),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddonLine extends StatelessWidget {
  const _AddonLine({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontWeight: labelWeight),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.4,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


class _BetaBadge extends StatelessWidget {
  const _BetaBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: desktopOr(
        DesktopStyle.badge,
        BoxDecoration(
          color: const Color(0xFFB9FF45).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0xFFB9FF45).withValues(alpha: 0.45)),
        ),
      ),
      child: const Text(
        'BETA',
        style: TextStyle(
          color: Color(0xFFB9FF45),
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}
