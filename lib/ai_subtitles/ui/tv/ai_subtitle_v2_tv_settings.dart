import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../tv/tv_focus.dart';
import '../../../tv/tv_theme.dart';
import '../../../tv/tv_widgets.dart';
import '../../secrets/lan_key_pairing_server.dart';
import '../../translate/contract/prompt_builder.dart';
import '../shared/ai_subtitle_v2_settings_controller.dart';

/// The Android TV entry in Settings: the 1-tap V2 switch and a row that
/// opens the TV V2 settings. Both are large DPAD-focusable tiles.
class AiSubtitleV2TvEntry extends StatefulWidget {
  const AiSubtitleV2TvEntry({super.key, this.controller});

  final AiSubtitleV2SettingsController? controller;

  @override
  State<AiSubtitleV2TvEntry> createState() => _AiSubtitleV2TvEntryState();
}

class _AiSubtitleV2TvEntryState extends State<AiSubtitleV2TvEntry> {
  late final AiSubtitleV2SettingsController _controller =
      widget.controller ?? AiSubtitleV2SettingsController();

  @override
  void initState() {
    super.initState();
    _controller.load();
  }

  @override
  void dispose() {
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => const AiSubtitleV2TvSettings(),
    ));
    if (mounted) await _controller.load();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TvSettingsTile(
            key: const ValueKey('tv-settings-ai-v2'),
            icon: Icons.subtitles_rounded,
            title: 'AI Sinhala Engine V2',
            badge: 'BETA',
            subtitle: 'Needs AI Sinhala subtitles on as well. Off by default. '
                'Turn it off at any time to go back to the current engine '
                'from the next video.',
            toggle: _controller.engineEnabled,
            enabled: _controller.loaded,
            onPressed: () =>
                _controller.setEngineEnabled(!_controller.engineEnabled),
          ),
          const SizedBox(height: 10),
          TvSettingsTile(
            key: const ValueKey('tv-settings-ai-v2-open'),
            icon: Icons.tune_rounded,
            title: 'AI Sinhala V2 settings',
            subtitle: 'Provider, key from your phone or account, tone and '
                'cache.',
            onPressed: _open,
          ),
        ],
      ),
    );
  }
}

/// The TV V2 settings page: DPAD-first rows, no typing with the remote.
/// Keys arrive from the Orvix account or from a phone over LAN QR pairing.
class AiSubtitleV2TvSettings extends StatefulWidget {
  const AiSubtitleV2TvSettings({super.key, this.controller});

  final AiSubtitleV2SettingsController? controller;

  @override
  State<AiSubtitleV2TvSettings> createState() => _AiSubtitleV2TvSettingsState();
}

class _AiSubtitleV2TvSettingsState extends State<AiSubtitleV2TvSettings> {
  late final AiSubtitleV2SettingsController _controller =
      widget.controller ?? AiSubtitleV2SettingsController();
  final GlobalKey<TvFocusRegionState> _region = GlobalKey<TvFocusRegionState>();
  String? _notice;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _controller.load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _region.currentState?.focusInitial();
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    unawaited(_controller.stopPairing());
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  void _onChanged() {
    final message = _controller.message;
    if (message == null) return;
    _controller.clearMessage();
    if (mounted) setState(() => _notice = message);
  }

  Future<void> _chooseProvider() async {
    final choices = AiSubtitleV2SettingsController.cloudChoices;
    final value = await showTvOptionsDialog<String>(
      context,
      title: 'Translation provider',
      options: [for (final choice in choices) (choice.id, choice.label)],
      selected: _controller.providerId,
    );
    if (value != null && mounted) await _controller.selectProvider(value);
  }

  Future<void> _chooseTone() async {
    final value = await showTvOptionsDialog<TranslationTone>(
      context,
      title: 'Sinhala style',
      options: const [
        (TranslationTone.spoken, 'Spoken Sinhala'),
        (TranslationTone.formal, 'Formal'),
      ],
      selected: _controller.settings.tone,
    );
    if (value != null && mounted) await _controller.setTone(value);
  }

  Future<void> _chooseGate() async {
    final value = await showTvOptionsDialog<bool>(
      context,
      title: 'Startup',
      options: const [
        (false, 'Fast (3 s)'),
        (true, 'Always wait for Sinhala'),
      ],
      selected: _controller.settings.hardGate,
    );
    if (value != null && mounted) await _controller.setHardGate(value);
  }

  Future<void> _manageKey() async {
    final action = await showTvOptionsDialog<String>(
      context,
      title: 'API key',
      options: [
        ('sync', 'Sync from Account'),
        ('pair', 'Pair via Phone QR'),
        if (_controller.hasKey) ('remove', 'Remove key'),
      ],
      selected: 'sync',
    );
    if (!mounted) return;
    switch (action) {
      case 'sync':
        await _controller.syncFromAccountNow();
      case 'pair':
        await _controller.startPairing();
      case 'remove':
        await _controller.removeKey();
    }
  }

  String _keyValue() {
    final other = _controller.hasOtherKey;
    if (_controller.keySlot == null) return other ? 'Backup' : 'Not needed';
    return _controller.hasKey || other ? 'Saved' : 'Not set';
  }

  String _testValue() {
    switch (_controller.testState) {
      case AiConnectionTestState.idle:
        return 'Not tested';
      case AiConnectionTestState.running:
        return 'Testing…';
      case AiConnectionTestState.ok:
        return '${_controller.testLatencyMs} ms';
      case AiConnectionTestState.failed:
        return 'Failed';
    }
  }

  String _cacheValue() {
    final bytes = _controller.cacheBytes;
    if (bytes == null) return '—';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Widget _section(String title, List<Widget> tiles) => Padding(
        padding: const EdgeInsets.only(bottom: 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TvSectionHeader(title),
            const SizedBox(height: 12),
            for (final tile in tiles) ...[tile, const SizedBox(height: 10)],
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TvColors.background,
      body: SafeArea(
        child: TvFocusRegion(
          key: _region,
          debugLabel: 'AiSubtitleV2',
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) => ListView(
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
                      children: _rows(),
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

  List<Widget> _rows() {
    final testFailed = _controller.testState == AiConnectionTestState.failed;
    return [
      const TvPageHeader(
        title: 'AI Sinhala V2',
        subtitle: 'Beta engine settings for this TV.',
      ),
      const SizedBox(height: 20),
      _section('Engine', [
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-engine'),
          icon: Icons.subtitles_rounded,
          title: 'AI Sinhala Engine V2',
          badge: 'BETA',
          subtitle: 'Needs AI Sinhala subtitles on as well. Off by default. '
              'Turn it off at any time to go back to the current engine from '
              'the next video.',
          toggle: _controller.engineEnabled,
          enabled: _controller.loaded,
          preferred: true,
          onPressed: () =>
              _controller.setEngineEnabled(!_controller.engineEnabled),
        ),
      ]),
      _section('Provider and key', [
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-provider'),
          icon: Icons.hub_rounded,
          title: 'Provider',
          subtitle: _controller.provider.detail,
          value: _controller.provider.label,
          onPressed: _chooseProvider,
        ),
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-key'),
          icon: Icons.key_rounded,
          title: 'API key',
          subtitle: _controller.otherKeyNote ??
              (_controller.keySlot == null
                  ? 'This provider needs no key.'
                  : 'Kept in this TV\'s secure storage.'),
          value: _keyValue(),
          onPressed: _manageKey,
        ),
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-sync'),
          icon: Icons.sync_rounded,
          title: 'Sync from Account',
          subtitle: _controller.signedIn
              ? 'Get the key you saved on your phone or computer.'
              : 'Sign in to your Orvix account first.',
          enabled: !_controller.busy,
          onPressed: _controller.syncFromAccountNow,
        ),
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-pair'),
          icon: Icons.qr_code_2_rounded,
          title: 'Pair via Phone QR',
          subtitle: 'Scan with your phone on the same Wi-Fi and send the key '
              'from there. No typing on the TV.',
          onPressed: _controller.startPairing,
        ),
        if (_controller.pairingStatus != LanPairingStatus.idle)
          _PairingPanel(controller: _controller),
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-test'),
          icon: Icons.network_check_rounded,
          title: 'Test Connection',
          subtitle: _controller.testMessage ??
              (testFailed
                  ? 'Connection failed.'
                  : 'Checks the provider with the saved settings.'),
          value: _testValue(),
          onPressed: _controller.testConnection,
        ),
        if (_notice != null)
          Text(_notice!,
              key: const ValueKey('ai-v2-tv-notice'), style: TvText.caption),
      ]),
      _section('Subtitles', [
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-tone'),
          icon: Icons.record_voice_over_rounded,
          title: 'Sinhala style',
          value: _controller.settings.tone == TranslationTone.spoken
              ? 'Spoken'
              : 'Formal',
          onPressed: _chooseTone,
        ),
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-gate'),
          icon: Icons.timer_outlined,
          title: 'Startup',
          subtitle: 'Fast starts after at most 3 seconds.',
          value: _controller.settings.hardGate ? 'Always wait' : 'Fast 3 s',
          onPressed: _chooseGate,
        ),
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-pretranslate'),
          icon: Icons.hourglass_bottom_rounded,
          title: 'Translate full subtitle before playing',
          subtitle: 'The video waits until every line is in Sinhala: a few '
              'minutes the first time, no wait after that.',
          toggle: _controller.settings.pretranslateFull,
          onPressed: () => _controller
              .setPretranslateFull(!_controller.settings.pretranslateFull),
        ),
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-dual'),
          icon: Icons.subtitles_rounded,
          title: 'Dual subtitles',
          subtitle: 'A small English line under the Sinhala.',
          toggle: _controller.settings.dualSubtitles,
          onPressed: () =>
              _controller.setDualSubtitles(!_controller.settings.dualSubtitles),
        ),
        TvSettingsTile(
          key: const ValueKey('ai-v2-tv-clear-cache'),
          icon: Icons.cleaning_services_rounded,
          title: 'Clear Cache',
          subtitle: 'Removes saved translations and transcripts.',
          value: _cacheValue(),
          enabled: !_controller.busy,
          onPressed: _controller.clearCache,
        ),
      ]),
    ];
  }
}

/// The LAN QR, the PIN and the time left, while pairing runs.
class _PairingPanel extends StatefulWidget {
  const _PairingPanel({required this.controller});

  final AiSubtitleV2SettingsController controller;

  @override
  State<_PairingPanel> createState() => _PairingPanelState();
}

class _PairingPanelState extends State<_PairingPanel> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final session = controller.pairingSession;
    final status = controller.pairingStatus;
    if (session == null || status != LanPairingStatus.waiting) {
      final String text;
      switch (status) {
        case LanPairingStatus.paired:
          text = 'Paired. The key from your phone is saved on this TV.';
        case LanPairingStatus.expired:
          text = 'Pairing timed out. Start it again to get a new PIN.';
        case LanPairingStatus.locked:
          text = 'Too many wrong PINs. Start pairing again.';
        case LanPairingStatus.failed:
          text = 'This TV has no local network address. Check the Wi-Fi.';
        case LanPairingStatus.stopped:
          text = 'Pairing stopped.';
        case LanPairingStatus.idle:
        case LanPairingStatus.waiting:
          text = 'Starting pairing…';
      }
      return Text(text,
          key: const ValueKey('ai-v2-tv-pair-status'), style: TvText.caption);
    }
    final left = session.expiresAt.difference(DateTime.now()).inSeconds;
    final seconds = left < 0 ? 0 : left;
    return Container(
      key: const ValueKey('ai-v2-tv-pair-panel'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: TvColors.card,
        borderRadius: BorderRadius.circular(TvMetrics.radius),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 168,
            height: 168,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
            ),
            child: QrImageView(
              key: const ValueKey('ai-v2-tv-pair-qr'),
              data: session.url.toString(),
              backgroundColor: Colors.white,
              eyeStyle: const QrEyeStyle(color: Colors.black),
              dataModuleStyle: const QrDataModuleStyle(color: Colors.black),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Scan with your phone', style: TvText.label),
                const SizedBox(height: 4),
                Text(session.url.toString(), style: TvText.caption),
                const SizedBox(height: 12),
                const Text('PIN', style: TvText.caption),
                Text(
                  session.pin,
                  key: const ValueKey('ai-v2-tv-pair-pin'),
                  style: TvText.title
                      .copyWith(color: TvColors.primary, letterSpacing: 6),
                ),
                const SizedBox(height: 6),
                Text(
                    'Ends in ${seconds ~/ 60}:'
                    '${(seconds % 60).toString().padLeft(2, '0')}',
                    key: const ValueKey('ai-v2-tv-pair-countdown'),
                    style: TvText.caption),
                const SizedBox(height: 12),
                TvButton(
                  key: const ValueKey('ai-v2-tv-pair-stop'),
                  label: 'Stop pairing',
                  icon: Icons.close_rounded,
                  onPressed: controller.stopPairing,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
