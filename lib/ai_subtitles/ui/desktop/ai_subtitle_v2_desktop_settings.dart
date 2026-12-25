import 'package:flutter/material.dart';

import '../../secrets/key_vault.dart';
import '../../translate/contract/prompt_builder.dart';
import '../shared/ai_subtitle_v2_settings_controller.dart';

const Color _lime = Color(0xFFB9FF45);
const Color _card = Color(0xFF0D120E);
const Color _panel = Color(0xFF0B0F0C);
const Color _canvas = Color(0xFF070A08);
const Color _border = Color(0xFF263827);
const Color _muted = Color(0xFF9CA99E);
const Color _moss = Color(0xFF426B2E);
const Color _warn = Color(0xFFFFC27A);

/// The Windows and macOS entry in Settings: the 1-tap V2 switch and a way
/// into the full V2 settings.
class AiSubtitleV2DesktopEntry extends StatefulWidget {
  const AiSubtitleV2DesktopEntry({super.key, this.controller});

  final AiSubtitleV2SettingsController? controller;

  @override
  State<AiSubtitleV2DesktopEntry> createState() =>
      _AiSubtitleV2DesktopEntryState();
}

class _AiSubtitleV2DesktopEntryState extends State<AiSubtitleV2DesktopEntry> {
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
      builder: (_) => const AiSubtitleV2DesktopSettings(),
    ));
    if (mounted) await _controller.load();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => Material(
        color: _card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: _border),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 18, 4),
          child: Row(
            children: [
              Expanded(child: _EngineSwitch(controller: _controller)),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                key: const ValueKey('ai-v2-desktop-open'),
                onPressed: _open,
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: const Text('V2 settings'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EngineSwitch extends StatelessWidget {
  const _EngineSwitch({required this.controller});

  final AiSubtitleV2SettingsController controller;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      key: const ValueKey('ai-v2-engine-switch'),
      value: controller.engineEnabled,
      onChanged: controller.loaded ? controller.setEngineEnabled : null,
      secondary: const Icon(Icons.subtitles_rounded),
      title: const Text('AI Sinhala Engine V2 (Beta)',
          style: TextStyle(fontWeight: FontWeight.w900)),
      subtitle: const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text(
          'Needs AI Sinhala subtitles on as well. Off by default. Switch it '
          'off at any time to return to the current AI Sinhala engine; it '
          'applies from the next video you play.',
          style: TextStyle(height: 1.45, color: _muted),
        ),
      ),
    );
  }
}

/// The full V2 settings page for Windows and macOS.
class AiSubtitleV2DesktopSettings extends StatefulWidget {
  const AiSubtitleV2DesktopSettings({super.key, this.controller});

  final AiSubtitleV2SettingsController? controller;

  @override
  State<AiSubtitleV2DesktopSettings> createState() =>
      _AiSubtitleV2DesktopSettingsState();
}

class _AiSubtitleV2DesktopSettingsState
    extends State<AiSubtitleV2DesktopSettings> {
  late final AiSubtitleV2SettingsController _controller =
      widget.controller ?? AiSubtitleV2SettingsController();
  final TextEditingController _key = TextEditingController();
  final TextEditingController _endpoint = TextEditingController();
  final TextEditingController _model = TextEditingController();

  /// What the fields were last filled with.
  ({String provider, String? endpoint, String? model})? _shown;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _controller.load();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    if (widget.controller == null) _controller.dispose();
    _key.dispose();
    _endpoint.dispose();
    _model.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (!_controller.loaded) return;
    final settings = _controller.settings;
    final stored = (
      provider: settings.providerId,
      endpoint: settings.endpoint,
      model: settings.model,
    );
    if (_shown != stored) {
      if (_shown?.provider != stored.provider) _key.clear();
      _shown = stored;
      _endpoint.text = stored.endpoint ?? '';
      _model.text = stored.model ?? '';
    }
    final message = _controller.message;
    if (message != null && mounted) {
      _controller.clearMessage();
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _saveKey() async {
    final value = _key.text;
    _key.clear();
    await _controller.saveKey(value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _canvas,
      appBar: AppBar(title: const Text('AI Sinhala Engine V2')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          if (!_controller.loaded) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(28),
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Panel(children: [
                        _EngineSwitch(controller: _controller),
                      ]),
                      const SizedBox(height: 18),
                      _providers(),
                      const SizedBox(height: 18),
                      _providerDetails(),
                      const SizedBox(height: 18),
                      _preferences(),
                      const SizedBox(height: 18),
                      _cache(),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _providerTile(AiProviderChoice choice) {
    final selected = choice.id == _controller.providerId;
    return ListTile(
      key: ValueKey('ai-v2-provider-${choice.id}'),
      dense: true,
      selected: selected,
      selectedColor: _lime,
      title: Text(choice.label,
          style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(choice.detail, style: const TextStyle(color: _muted)),
      trailing: Icon(
        selected
            ? Icons.radio_button_checked_rounded
            : Icons.radio_button_off_rounded,
        color: selected ? _lime : _muted,
      ),
      onTap: () => _controller.selectProvider(choice.id),
    );
  }

  Widget _providers() {
    return _Panel(
      title: 'Translation provider',
      children: [
        for (final choice in AiSubtitleV2SettingsController.cloudChoices)
          _providerTile(choice),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 2),
          child: Text('Local LLM on this computer',
              style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text(
            'Experimental: Sinhala quality on small local models is often '
            'poor. Start the server first and type the model you installed.',
            key: ValueKey('ai-v2-local-experimental'),
            style: TextStyle(color: _warn, fontSize: 12.5, height: 1.45),
          ),
        ),
        for (final choice in AiSubtitleV2SettingsController.localChoices)
          _providerTile(choice),
      ],
    );
  }

  Widget _providerDetails() {
    final choice = _controller.provider;
    final children = <Widget>[];
    if (choice.id == 'orvix') {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Text(
          [
            _controller.signedIn
                ? 'Uses your Orvix account. No key needed; a daily limit applies.'
                : 'Sign in to your Orvix account to use Orvix Managed.',
            if (_controller.otherKeyNote != null) _controller.otherKeyNote!,
          ].join(' '),
          style: const TextStyle(color: _muted, height: 1.45),
        ),
      ));
    }
    if (choice.needsEndpoint || choice.needsModel) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (choice.needsEndpoint) ...[
              Expanded(
                flex: 3,
                child: TextField(
                  key: const ValueKey('ai-v2-endpoint'),
                  controller: _endpoint,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Endpoint',
                    hintText: 'https://… or http://localhost:11434/v1',
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              flex: 2,
              child: TextField(
                key: const ValueKey('ai-v2-model'),
                controller: _model,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Model'),
              ),
            ),
            const SizedBox(width: 12),
            TextButton(
              key: const ValueKey('ai-v2-save-endpoint'),
              onPressed: () => _controller.setEndpointAndModel(
                  endpoint: _endpoint.text, model: _model.text),
              child: const Text('Save'),
            ),
          ],
        ),
      ));
    }
    if (_controller.keySlot != null) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _controller.hasKey
                      ? 'Key saved'
                      : _controller.otherKeyNote ?? 'No key saved',
                  key: const ValueKey('ai-v2-key-status'),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: _controller.hasKey || _controller.hasOtherKey
                        ? _lime
                        : _muted,
                  ),
                ),
                if (_controller.keyBackend != null)
                  _StorageBadge(backend: _controller.keyBackend!),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('ai-v2-key-field'),
                    controller: _key,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText:
                          _controller.hasKey ? 'Replace API key' : 'API key',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  key: const ValueKey('ai-v2-save-key'),
                  onPressed: _controller.busy ? null : _saveKey,
                  child: const Text('Save key'),
                ),
                if (_controller.hasKey) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    key: const ValueKey('ai-v2-remove-key'),
                    onPressed: _controller.busy ? null : _controller.removeKey,
                    child: const Text('Remove'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ));
    }
    children.add(_TestRow(controller: _controller));
    return _Panel(title: choice.label, children: children);
  }

  Widget _preferences() {
    return _Panel(
      title: 'Translation and display',
      children: [
        _ChoiceRow<TranslationTone>(
          label: 'Sinhala style',
          keyPrefix: 'ai-v2-tone',
          value: _controller.settings.tone,
          options: const [
            (TranslationTone.spoken, 'Spoken Sinhala'),
            (TranslationTone.formal, 'Formal'),
          ],
          onSelected: _controller.setTone,
        ),
        _ChoiceRow<bool>(
          label: 'Startup',
          keyPrefix: 'ai-v2-gate',
          value: _controller.settings.hardGate,
          options: const [
            (false, 'Fast (3 s)'),
            (true, 'Always wait for Sinhala'),
          ],
          onSelected: _controller.setHardGate,
        ),
        SwitchListTile.adaptive(
          key: const ValueKey('ai-v2-pretranslate'),
          value: _controller.settings.pretranslateFull,
          onChanged: _controller.setPretranslateFull,
          title: const Text('Translate full subtitle before playing'),
          subtitle: const Text(
              'The video waits until every line is in Sinhala: a few '
              'minutes the first time, no wait after that.',
              style: TextStyle(color: _muted)),
        ),
        SwitchListTile.adaptive(
          key: const ValueKey('ai-v2-dual'),
          value: _controller.settings.dualSubtitles,
          onChanged: _controller.setDualSubtitles,
          title: const Text('Dual subtitles'),
          subtitle: const Text('A small English line under the Sinhala.',
              style: TextStyle(color: _muted)),
        ),
        SwitchListTile.adaptive(
          key: const ValueKey('ai-v2-signs'),
          value: _controller.translateSigns,
          onChanged: _controller.setTranslateSigns,
          title: const Text('Translate on-screen signs'),
        ),
        SwitchListTile.adaptive(
          key: const ValueKey('ai-v2-lyrics'),
          value: _controller.translateLyrics,
          onChanged: _controller.setTranslateLyrics,
          title: const Text('Translate song lyrics'),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(
            'Signs and lyrics: saved, but not applied yet. This build '
            'translates them like dialogue.',
            style: TextStyle(color: _muted, fontSize: 12.5),
          ),
        ),
      ],
    );
  }

  Widget _cache() {
    final bytes = _controller.cacheBytes;
    final label = bytes == null
        ? 'Cache size unknown'
        : bytes < 1024 * 1024
            ? 'Cache: ${(bytes / 1024).ceil()} KB'
            : 'Cache: ${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return _Panel(
      title: 'Cache',
      children: [
        ListTile(
          title: Text(label),
          subtitle: Text(
            'Up to ${_controller.settings.cacheBudgetMb} MB of translations '
            'and transcripts on this computer.',
            style: const TextStyle(color: _muted),
          ),
          trailing: OutlinedButton(
            key: const ValueKey('ai-v2-clear-cache'),
            onPressed: _controller.busy ? null : _controller.clearCache,
            child: const Text('Clear Cache'),
          ),
        ),
      ],
    );
  }
}

/// Where the key is kept, said plainly (D7).
class _StorageBadge extends StatelessWidget {
  const _StorageBadge({required this.backend});

  final KeyStorageBackend backend;

  @override
  Widget build(BuildContext context) {
    final privateFile = backend == KeyStorageBackend.privateAppFile;
    return Container(
      key: const ValueKey('ai-v2-storage-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: privateFile ? const Color(0xFF2A1F0E) : const Color(0xFF14200F),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: privateFile ? _warn : _moss),
      ),
      child: Text(
        privateFile
            ? 'Stored in Orvix\'s private app data — Keychain unavailable on '
                'this build'
            : 'Stored in the system keychain',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: privateFile ? _warn : _lime,
        ),
      ),
    );
  }
}

class _TestRow extends StatelessWidget {
  const _TestRow({required this.controller});

  final AiSubtitleV2SettingsController controller;

  @override
  Widget build(BuildContext context) {
    final state = controller.testState;
    final String text;
    switch (state) {
      case AiConnectionTestState.idle:
        text = 'Not tested yet';
      case AiConnectionTestState.running:
        text = 'Testing…';
      case AiConnectionTestState.ok:
        text = [
          'Connected · ${controller.testLatencyMs} ms',
          if (controller.testMessage != null) controller.testMessage!,
        ].join('\n');
      case AiConnectionTestState.failed:
        text = controller.testMessage ?? 'Connection failed';
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Row(
        children: [
          OutlinedButton.icon(
            key: const ValueKey('ai-v2-test'),
            onPressed: state == AiConnectionTestState.running
                ? null
                : controller.testConnection,
            icon: const Icon(Icons.network_check_rounded, size: 18),
            label: const Text('Test Connection'),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              text,
              key: const ValueKey('ai-v2-test-result'),
              style: TextStyle(
                color: state == AiConnectionTestState.ok
                    ? _lime
                    : state == AiConnectionTestState.failed
                        ? const Color(0xFFFF9C8F)
                        : _muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: _border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                child: Text(title!,
                    style: const TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 16)),
              ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    required this.keyPrefix,
    required this.value,
    required this.options,
    required this.onSelected,
  });

  final String label;
  final String keyPrefix;
  final T value;
  final List<(T, String)> options;
  final Future<void> Function(T value) onSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 120,
            child: Text(label,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          for (final (option, text) in options)
            ChoiceChip(
              key: ValueKey('$keyPrefix-$option'),
              label: Text(text),
              selected: option == value,
              selectedColor: _moss,
              onSelected: (_) => onSelected(option),
            ),
        ],
      ),
    );
  }
}
