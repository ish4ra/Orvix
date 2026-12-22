import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../desktop/desktop_style.dart';
import '../desktop/desktop_widgets.dart';
import '../services/platform_profile.dart';
import '../services/source_provider_service.dart';
import '../tv/tv_focus.dart';
import '../tv/tv_theme.dart';
import '../tv/tv_widgets.dart';

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({super.key, required this.sources});

  final SourceProviderService sources;

  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> {
  final _controller = TextEditingController();
  final _aioStreamsController = TextEditingController();
  final _resultLimitController = TextEditingController();
  final _preferredGroupsController = TextEditingController();
  List<String> _addons = const [];
  List<SourceSortCriterion> _priority = [
    ...SourceProviderService.defaultPriority
  ];
  String? _torrentioUrl;
  String? _aioStreamsUrl;
  bool _busy = true;
  bool _show3D = false;
  bool _showLowQuality = false;
  int _resultLimit = SourceProviderService.defaultResultLimit;
  String? _message;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _controller.dispose();
    _aioStreamsController.dispose();
    _resultLimitController.dispose();
    _preferredGroupsController.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final values = await widget.sources.getAddonUrls();
    final priority = await widget.sources.getPriorityOrder();
    final torrentio = await widget.sources.getIntegratedTorrentioUrl();
    final aioStreams = await widget.sources.getAioStreamsManifestUrl();
    final show3D = await widget.sources.getShow3D();
    final preferredGroups = await widget.sources.getPreferredGroups();
    final showLowQuality = await widget.sources.getShowLowQuality();
    final resultLimit = await widget.sources.getResultLimit();
    if (!mounted) return;
    setState(() {
      _addons =
          values.where((value) => value != aioStreams).toList(growable: false);
      _priority = priority;
      _torrentioUrl = torrentio;
      _aioStreamsUrl = aioStreams;
      _aioStreamsController.text =
          aioStreams == null ? '' : '$aioStreams/manifest.json';
      _show3D = show3D;
      _showLowQuality = showLowQuality;
      _resultLimit = resultLimit;
      _resultLimitController.text = resultLimit == 0 ? '' : '$resultLimit';
      _preferredGroupsController.text = preferredGroups.join(', ');
      _busy = false;
    });
  }

  Future<void> _setPriority(List<SourceSortCriterion> priority) async {
    setState(() => _priority = priority);
    await widget.sources.setPriorityOrder(priority);
  }

  Future<void> _setShow3D(bool value) async {
    setState(() => _show3D = value);
    await widget.sources.setShow3D(value);
  }

  Future<void> _setShowLowQuality(bool value) async {
    setState(() => _showLowQuality = value);
    await widget.sources.setShowLowQuality(value);
  }

  Future<void> _setResultLimit(int value) async {
    setState(() => _resultLimit = value);
    await widget.sources.setResultLimit(value);
  }

  Future<void> _saveResultLimit() async {
    final raw = _resultLimitController.text.trim();
    if (raw.isEmpty) {
      await _setResultLimit(0);
      if (!mounted) return;
      setState(() => _message = 'Source picker will show all ranked results.');
      return;
    }

    final value = int.tryParse(raw);
    if (value == null || value < 1 || value > 500) {
      setState(() => _message =
          'Enter any result count from 1 to 500, or leave the field empty for all results.');
      return;
    }

    await _setResultLimit(value);
    if (!mounted) return;
    setState(() => _message =
        'Source picker will show the top $value ranked result${value == 1 ? '' : 's'}.');
  }

  Future<void> _showAllResults() async {
    _resultLimitController.clear();
    await _setResultLimit(0);
    if (!mounted) return;
    setState(() => _message = 'Source picker will show all ranked results.');
  }

  Future<void> _savePreferredGroups() async {
    final groups = _preferredGroupsController.text
        .split(RegExp(r'[,;\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await widget.sources.setPreferredGroups(groups);
    if (!mounted) return;
    setState(() => _message = groups.isEmpty
        ? 'Preferred release groups cleared.'
        : 'Preferred release groups saved. Matching rows will be highlighted.');
  }

  Future<void> _saveAioStreams() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.sources.setAioStreamsManifestUrl(_aioStreamsController.text);
      await _reload();
      if (mounted) {
        setState(() => _message =
            'AIOStreams connected. Its profile stays local on this device.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = e.toString();
      });
    }
  }

  Future<void> _clearAioStreams() async {
    setState(() => _busy = true);
    await widget.sources.clearAioStreamsManifestUrl();
    _aioStreamsController.clear();
    await _reload();
    if (mounted) {
      setState(() => _message = 'AIOStreams disconnected from Orvix.');
    }
  }

  Future<void> _openMidnightAioStreamsSetup() async {
    final uri = Uri.parse(
      'https://aiostreamsfortheweebsstable.midnightignite.me/stremio/configure',
    );
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      setState(() => _message = 'Could not open the AIOStreams setup page.');
    }
  }

  Future<void> _add() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.sources.addAddonUrl(_controller.text);
      _controller.clear();
      await _reload();
      if (mounted) {
        setState(() =>
            _message = 'Provider saved. It will be reused automatically.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = e.toString();
      });
    }
  }

  Future<void> _remove(String url) async {
    setState(() => _busy = true);
    await widget.sources.removeAddonUrl(url);
    await _reload();
  }

  Future<void> _moveTvCriterion(int index) async {
    final last = _priority.length - 1;
    final action = await showTvOptionsDialog<String>(
      context,
      title: '${index + 1}. ${_priority[index].label}',
      options: [
        if (index > 0) ('top', 'Move to top'),
        if (index > 0) ('up', 'Move up'),
        if (index < last) ('down', 'Move down'),
      ],
    );
    if (action == null || !mounted) return;
    final next = [..._priority];
    final item = next.removeAt(index);
    final target = switch (action) {
      'top' => 0,
      'up' => index - 1,
      _ => index + 1,
    };
    next.insert(target, item);
    await _setPriority(next);
  }

  Future<void> _confirmTvRemove(String url) async {
    final remove = await showTvOptionsDialog<bool>(
      context,
      title: 'Remove ${widget.sources.providerName(url)}?',
      options: const [(false, 'Keep'), (true, 'Remove provider')],
      selected: false,
    );
    if (remove == true && mounted) await _remove(url);
  }

  Widget _tvSection(String title, String? text, List<Widget> children) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TvSectionHeader(title),
            if (text != null) ...[
              const SizedBox(height: 6),
              Text(text, style: TvText.caption.copyWith(fontWeight: FontWeight.w500, height: 1.45)),
            ],
            const SizedBox(height: 14),
            ...children,
          ],
        ),
      );

  Widget _buildTv(BuildContext context) {
    final torrentio = _torrentioUrl;
    final aioActive = _aioStreamsUrl != null;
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
                TvPageHeader(
                  title: 'Source Engine',
                  subtitle:
                      'Orvix resolves Stremio-compatible stream providers in parallel, ranks results, then plays directly, through local P2P, or through your connected cloud/debrid service.',
                  trailing: _busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        )
                      : null,
                ),
                if (_message != null) ...[
                  const SizedBox(height: 14),
                  Text(_message!,
                      key: const ValueKey('tv-sources-message'),
                      style: TvText.body.copyWith(color: TvColors.lime)),
                ],
                const SizedBox(height: 24),
                _tvSection('Engine', null, [
                  TvInfoCard(
                    icon: Icons.hub_rounded,
                    title: torrentio != null
                        ? 'Torrentio-compatible engine • Active'
                        : 'Torrentio-compatible engine • Not configured',
                    text: torrentio != null
                        ? 'Integrated into Orvix (${Uri.tryParse(torrentio)?.host ?? 'Torrentio'}). Limited profiles are supplemented with a broad request, then merged and de-duplicated.'
                        : 'Add an authorized Torrentio-compatible endpoint under Provider pool and Orvix will reuse it automatically.',
                  ),
                ]),
                _tvSection(
                  'AIOStreams ${aioActive ? '• Active' : '• Optional'}',
                  'The manifest can act like a credential, so Orvix stores it only on this device and never cloud-syncs it.',
                  [
                    TvTextField(
                      controller: _aioStreamsController,
                      enabled: !_busy,
                      label: 'AIOStreams manifest URL',
                      hint: 'https://…/stremio/…/manifest.json',
                      icon: Icons.link_rounded,
                      keyboardType: TextInputType.url,
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        TvButton(
                          kind: TvButtonKind.primary,
                          icon: Icons.save_outlined,
                          label: aioActive ? 'Update manifest' : 'Connect manifest',
                          busy: _busy,
                          onPressed: _saveAioStreams,
                        ),
                        TvButton(
                          icon: Icons.open_in_new_rounded,
                          label: 'Open Midnight Stable setup',
                          enabled: !_busy,
                          onPressed: _openMidnightAioStreamsSetup,
                        ),
                        if (aioActive)
                          TvButton(
                            kind: TvButtonKind.quiet,
                            icon: Icons.link_off_rounded,
                            label: 'Disconnect',
                            enabled: !_busy,
                            onPressed: _clearAioStreams,
                          ),
                      ],
                    ),
                  ],
                ),
                _tvSection(
                  'Source priority',
                  'How sources are ranked. Press OK on a rule to move it. Default is cache → quality → resolution → file size → seeders.',
                  [
                    for (var i = 0; i < _priority.length; i++) ...[
                      TvListRow(
                        key: ValueKey('tv-priority-${_priority[i].name}'),
                        icon: Icons.drag_indicator_rounded,
                        leading: CircleAvatar(
                          radius: 19,
                          backgroundColor: TvColors.primary.withValues(alpha: .14),
                          child: Text('${i + 1}',
                              style: const TextStyle(
                                  color: TvColors.lime,
                                  fontWeight: FontWeight.w900)),
                        ),
                        title: _priority[i].label,
                        trailingIcon: Icons.swap_vert_rounded,
                        enabled: !_busy,
                        onPressed: () => _moveTvCriterion(i),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TvButton(
                        kind: TvButtonKind.quiet,
                        icon: Icons.restart_alt_rounded,
                        label: 'Reset best',
                        enabled: !_busy,
                        onPressed: () => _setPriority(
                            [...SourceProviderService.defaultPriority]),
                      ),
                    ),
                  ],
                ),
                _tvSection(
                  'Result preferences',
                  'Results shown in the source picker: any number from 1 to 500, or all results.',
                  [
                    Row(
                      children: [
                        Expanded(
                          child: TvTextField(
                            controller: _resultLimitController,
                            enabled: !_busy,
                            keyboardType: TextInputType.number,
                            label: _resultLimit == 0 ? 'All results' : 'Top $_resultLimit',
                            hint: 'e.g. 3',
                            icon: Icons.numbers_rounded,
                            onSubmitted: (_) => _saveResultLimit(),
                          ),
                        ),
                        const SizedBox(width: 12),
                        TvButton(
                          kind: TvButtonKind.primary,
                          icon: Icons.check_rounded,
                          label: 'Apply',
                          enabled: !_busy,
                          onPressed: _saveResultLimit,
                        ),
                        const SizedBox(width: 12),
                        TvButton(
                          label: 'All results',
                          enabled: !_busy,
                          onPressed: _showAllResults,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TvSettingsTile(
                      icon: Icons.threed_rotation_rounded,
                      title: 'Show 3D / SBS releases',
                      subtitle:
                          'Off by default. Hides SBS/HSBS/3D/top-bottom encodes that appear as a double image on a normal display.',
                      toggle: _show3D,
                      enabled: !_busy,
                      onPressed: () => _setShow3D(!_show3D),
                    ),
                    const SizedBox(height: 10),
                    TvSettingsTile(
                      icon: Icons.low_priority_rounded,
                      title: 'Show legacy / low-quality sources',
                      subtitle:
                          'Off by default when HD sources exist. Hides CAM, DVD and sub-720p clutter unless they are the only results.',
                      toggle: _showLowQuality,
                      enabled: !_busy,
                      onPressed: () => _setShowLowQuality(!_showLowQuality),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: TvTextField(
                            controller: _preferredGroupsController,
                            enabled: !_busy,
                            label: 'Preferred release groups',
                            hint: 'GROUP-A, GROUP-B',
                            icon: Icons.star_outline_rounded,
                            onSubmitted: (_) => _savePreferredGroups(),
                          ),
                        ),
                        const SizedBox(width: 12),
                        TvButton(
                          icon: Icons.save_outlined,
                          label: 'Save',
                          enabled: !_busy,
                          onPressed: _savePreferredGroups,
                        ),
                      ],
                    ),
                  ],
                ),
                _tvSection(
                  'Provider pool',
                  'Add Stremio-compatible providers you are authorized to use. Orvix queries them in parallel, merges the streams, then removes exact duplicates.',
                  [
                    Row(
                      children: [
                        Expanded(
                          child: TvTextField(
                            controller: _controller,
                            enabled: !_busy,
                            label: 'Provider manifest URL',
                            hint: 'https://provider.example/manifest.json',
                            icon: Icons.extension_outlined,
                            keyboardType: TextInputType.url,
                            onSubmitted: (_) => _add(),
                          ),
                        ),
                        const SizedBox(width: 12),
                        TvButton(
                          kind: TvButtonKind.primary,
                          icon: Icons.add_rounded,
                          label: 'Save',
                          busy: _busy,
                          onPressed: _add,
                        ),
                      ],
                    ),
                    for (final url in _addons) ...[
                      const SizedBox(height: 10),
                      TvListRow(
                        icon: url == _torrentioUrl
                            ? Icons.bolt_rounded
                            : Icons.hub_outlined,
                        title: widget.sources.providerName(url),
                        subtitle: url == _torrentioUrl
                            ? 'Integrated • ${Uri.tryParse(url)?.host ?? url}'
                            : url,
                        trailingIcon: Icons.delete_outline_rounded,
                        enabled: !_busy,
                        onPressed: () => _confirmTvRemove(url),
                      ),
                    ],
                  ],
                ),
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
    final color = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(34, 30, 34, 60),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Source Engine',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          fontWeight: headingWeight,
                          letterSpacing: -.5,
                        ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    'Orvix resolves Stremio-compatible stream providers in parallel, ranks results, then uses direct playback, built-in local P2P, or your connected cloud/debrid service as appropriate.',
                    style: TextStyle(
                      color: color.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        _engineCard(context),
        const SizedBox(height: 18),
        _aioStreamsCard(context),
        const SizedBox(height: 18),
        _sortCard(context),
        const SizedBox(height: 18),
        _resultPreferencesCard(context),
        const SizedBox(height: 26),
        Text(
          'Provider pool',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: headingWeight,
              ),
        ),
        const SizedBox(height: 5),
        Text(
          'Add multiple Stremio-compatible providers you are authorized to use. Orvix queries the configured provider pool in parallel, merges the returned streams, then de-duplicates exact rows.',
          style: TextStyle(color: color.onSurfaceVariant, height: 1.45),
        ),
        const SizedBox(height: 13),
        _advancedProviderCard(context),
        if (_message != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
            decoration: BoxDecoration(
              color: color.primaryContainer.withValues(alpha: .35),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(_message!),
          ),
        ],
      ],
    );
  }

  Widget _engineCard(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final active = _torrentioUrl != null;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: desktopOr(
        DesktopStyle.panel,
        BoxDecoration(
          color: const Color(0xFF0D120E),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: active
                ? color.primary.withValues(alpha: .5)
                : const Color(0xFF272D3D),
          ),
          boxShadow: const [
            BoxShadow(
                color: Color(0x33000000), blurRadius: 28, offset: Offset(0, 12)),
          ],
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: desktopOr(
              BoxDecoration(
                color: DesktopColors.control,
                borderRadius: BorderRadius.circular(DesktopMetrics.radius),
              ),
              BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    color.primary.withValues(alpha: .95),
                    color.tertiary.withValues(alpha: .8),
                  ],
                ),
                borderRadius: BorderRadius.circular(17),
              ),
            ),
            child: Icon(
              Icons.hub_rounded,
              size: 30,
              color: desktopOr(DesktopColors.primary, Colors.white),
            ),
          ),
          const SizedBox(width: 17),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Torrentio-compatible engine',
                      style: TextStyle(fontSize: 18, fontWeight: headingWeight),
                    ),
                    _statusBadge(
                      context,
                      active ? 'ACTIVE' : 'NOT CONFIGURED',
                      active: active,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  active
                      ? 'Integrated into Orvix. Limited Lite/limit profiles are automatically supplemented with a broad result request, then merged and de-duplicated.'
                      : 'The resolver is built into Orvix. Add an authorized Torrentio-compatible endpoint once below and Orvix will migrate and reuse it automatically.',
                  style: TextStyle(color: color.onSurfaceVariant, height: 1.4),
                ),
                if (active) ...[
                  const SizedBox(height: 7),
                  Text(
                    Uri.tryParse(_torrentioUrl!)?.host ?? 'Torrentio',
                    style: TextStyle(
                      color: color.primary,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBadge(
    BuildContext context,
    String label, {
    required bool active,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: desktopOr(
        DesktopStyle.badge,
        BoxDecoration(
          color: active ? const Color(0xFF173A2B) : const Color(0xFF34303A),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: headingWeight,
          letterSpacing: .7,
          color: active
              ? desktopOr(DesktopColors.primary, const Color(0xFF83F0B8))
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _aioStreamsCard(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final active = _aioStreamsUrl != null;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: desktopOr(
        DesktopStyle.panel,
        BoxDecoration(
          color: const Color(0xFF0A0E0B),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: active
                ? color.primary.withValues(alpha: .5)
                : const Color(0xFF223125),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.stream_rounded),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'AIOStreams',
                  style: TextStyle(fontSize: 17, fontWeight: headingWeight),
                ),
              ),
              _statusBadge(
                context,
                active ? 'ACTIVE' : 'OPTIONAL',
                active: active,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            active
                ? 'Orvix is querying your configured AIOStreams profile as an additional source aggregator.'
                : 'Configure a public or self-hosted AIOStreams profile, then paste the generated manifest URL here.',
            style: TextStyle(color: color.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: 7),
          Text(
            'Privacy: the manifest can act like a credential, so Orvix stores it only on this device and never cloud-syncs it.',
            style: TextStyle(
              color: color.onSurfaceVariant,
              fontSize: 12.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _aioStreamsController,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'AIOStreams manifest URL',
              hintText: 'https://…/stremio/…/manifest.json',
              prefixIcon: Icon(Icons.link_rounded),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _openMidnightAioStreamsSetup,
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Open Midnight Stable setup'),
              ),
              FilledButton.icon(
                onPressed: _busy ? null : _saveAioStreams,
                icon: const Icon(Icons.save_outlined),
                label: Text(active ? 'Update manifest' : 'Connect manifest'),
              ),
              if (active)
                TextButton.icon(
                  onPressed: _busy ? null : _clearAioStreams,
                  icon: const Icon(Icons.link_off_rounded),
                  label: const Text('Disconnect'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sortCard(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: desktopOr(
        DesktopStyle.panel,
        BoxDecoration(
          color: const Color(0xFF0A0E0B),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0xFF223125)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sort_rounded),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Source priority',
                  style: TextStyle(fontSize: 17, fontWeight: headingWeight),
                ),
              ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => _setPriority(
                        [...SourceProviderService.defaultPriority]),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Reset best'),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            'Drag to choose exactly how sources are ranked. Default is cache → quality → resolution → file size → seeders.',
            style: TextStyle(color: color.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: 14),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: DesktopDragHandle.usesDefault,
            itemCount: _priority.length,
            onReorder: _busy
                ? (_, __) {}
                : (oldIndex, newIndex) {
                    final next = [..._priority];
                    if (newIndex > oldIndex) newIndex--;
                    final item = next.removeAt(oldIndex);
                    next.insert(newIndex, item);
                    _setPriority(next);
                  },
            itemBuilder: (context, index) {
              final criterion = _priority[index];
              return Container(
                key: ValueKey(criterion.name),
                margin: const EdgeInsets.only(bottom: 7),
                decoration: desktopOr(
                  DesktopStyle.row,
                  BoxDecoration(
                    color: const Color(0xFF111912),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: const Color(0xFF253527)),
                  ),
                ),
                child: ListTile(
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: color.primaryContainer,
                    child: Text('${index + 1}',
                        style: TextStyle(fontWeight: headingWeight)),
                  ),
                  title: Text(criterion.label,
                      style: TextStyle(fontWeight: labelWeight)),
                  trailing: DesktopDragHandle(
                    index: index,
                    child: const Icon(Icons.drag_indicator_rounded),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _resultPreferencesCard(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: desktopOr(
        DesktopStyle.panel,
        BoxDecoration(
          color: const Color(0xFF0A0E0B),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0xFF223125)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.filter_alt_outlined),
              const SizedBox(width: 10),
              Text(
                'Result preferences',
                style: TextStyle(fontSize: 17, fontWeight: headingWeight),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Results shown in source picker',
                style: TextStyle(fontWeight: labelWeight),
              ),
              const SizedBox(height: 4),
              Text(
                'Choose any result count you want. Enter 1 for one result, 3 for three results, or leave it empty to show everything.',
                style: TextStyle(
                  color: color.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 190,
                    child: TextField(
                      controller: _resultLimitController,
                      enabled: !_busy,
                      keyboardType: TextInputType.number,
                      onSubmitted: (_) => _busy ? null : _saveResultLimit(),
                      decoration: InputDecoration(
                        labelText: _resultLimit == 0
                            ? 'All results'
                            : 'Top $_resultLimit',
                        hintText: 'e.g. 3',
                        prefixIcon: const Icon(Icons.numbers_rounded),
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _saveResultLimit,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Apply'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _showAllResults,
                    child: const Text('All results'),
                  ),
                ],
              ),
            ],
          ),
          const Divider(height: 26),
          DesktopRow(
            outset: 10,
            hover: false,
            builder: (focusNode) => SwitchListTile.adaptive(
              focusNode: focusNode,
              contentPadding: EdgeInsets.zero,
              value: _show3D,
              onChanged: _busy ? null : _setShow3D,
              title: const Text('Show 3D / SBS releases'),
              subtitle: const Text(
                'Off by default. Hides SBS/HSBS/3D/top-bottom encodes that otherwise appear as a double image on a normal display.',
              ),
            ),
          ),
          const Divider(height: 18),
          DesktopRow(
            outset: 10,
            hover: false,
            builder: (focusNode) => SwitchListTile.adaptive(
              focusNode: focusNode,
              contentPadding: EdgeInsets.zero,
              value: _showLowQuality,
              onChanged: _busy ? null : _setShowLowQuality,
              title: const Text('Show legacy / low-quality sources'),
              subtitle: const Text(
                  'Off by default when HD sources exist. Hides CAM, DVD and sub-720p clutter without removing them when they are the only results.'),
            ),
          ),
          const Divider(height: 26),
          Text(
            'Preferred release groups',
            style: TextStyle(
              color: color.onSurface,
              fontWeight: labelWeight,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'Optional. Enter group names separated by commas. Matching source rows get a ⭐ Preferred badge; this does not invent sources that a provider did not return.',
            style: TextStyle(color: color.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _preferredGroupsController,
                  enabled: !_busy,
                  onSubmitted: (_) => _busy ? null : _savePreferredGroups(),
                  decoration: const InputDecoration(
                    hintText: 'GROUP-A, GROUP-B',
                    prefixIcon: Icon(Icons.star_outline_rounded),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _savePreferredGroups,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _advancedProviderCard(BuildContext context) {
    final custom = _addons.where((url) => url != _torrentioUrl).toList();
    return Container(
      decoration: desktopOr(
        DesktopStyle.panel,
        BoxDecoration(
          color: const Color(0xFF0D120E),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF223125)),
        ),
      ),
      child: ExpansionTile(
        initiallyExpanded: _torrentioUrl == null,
        tilePadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
        childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        leading: const Icon(Icons.tune_rounded),
        title: Text(
          'Provider configuration',
          style: TextStyle(fontWeight: labelWeight),
        ),
        subtitle: Text(
          _torrentioUrl == null
              ? 'Add your provider endpoint once'
              : '${custom.length} additional provider${custom.length == 1 ? '' : 's'}',
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  enabled: !_busy,
                  onSubmitted: (_) => _busy ? null : _add(),
                  decoration: const InputDecoration(
                    hintText: 'https://provider.example/manifest.json',
                    prefixIcon: Icon(Icons.extension_outlined),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _add,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Save'),
              ),
            ],
          ),
          if (_addons.isNotEmpty) ...[
            const SizedBox(height: 18),
            const Divider(),
            const SizedBox(height: 4),
            ..._addons.map(
              (url) {
                final isTorrentio = url == _torrentioUrl;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: desktopOr(
                      DesktopColors.control,
                      isTorrentio
                          ? const Color(0xFF233A31)
                          : const Color(0xFF1D2230),
                    ),
                    child: Icon(
                      isTorrentio ? Icons.bolt_rounded : Icons.hub_outlined,
                    ),
                  ),
                  title: Text(
                    widget.sources.providerName(url),
                    style: TextStyle(fontWeight: labelWeight),
                  ),
                  subtitle: Text(
                    isTorrentio
                        ? 'Integrated • ${Uri.tryParse(url)?.host ?? url}'
                        : url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove',
                    onPressed: _busy ? null : () => _remove(url),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
