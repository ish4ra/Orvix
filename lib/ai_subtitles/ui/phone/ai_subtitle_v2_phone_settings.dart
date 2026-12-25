import 'package:flutter/material.dart';

import '../../translate/contract/prompt_builder.dart';
import '../shared/ai_subtitle_v2_settings_controller.dart';

const Color _lime = Color(0xFFB9FF45);
const Color _card = Color(0xFF0D120E);
const Color _cardDeep = Color(0xFF0B0F0C);
const Color _border = Color(0xFF263827);
const Color _muted = Color(0xFF9CA99E);
const Color _moss = Color(0xFF426B2E);

/// The phone (Android mobile and iOS) entry in Settings: the 1-tap V2
/// switch and a way into the full V2 settings.
class AiSubtitleV2PhoneEntry extends StatefulWidget {
  const AiSubtitleV2PhoneEntry({super.key, this.controller});

  /// For tests; the entry makes its own otherwise.
  final AiSubtitleV2SettingsController? controller;

  @override
  State<AiSubtitleV2PhoneEntry> createState() => _AiSubtitleV2PhoneEntryState();
}

class _AiSubtitleV2PhoneEntryState extends State<AiSubtitleV2PhoneEntry> {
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
      builder: (_) => const AiSubtitleV2PhoneSettings(),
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
        child: Column(
          children: [
            _EngineSwitch(controller: _controller),
            const Divider(height: 1, color: _border),
            ListTile(
              key: const ValueKey('ai-v2-phone-open'),
              leading: const Icon(Icons.tune_rounded),
              title: const Text('V2 engine settings',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: const Text('Provider, key, tone, startup and cache.',
                  style: TextStyle(color: _muted)),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _open,
            ),
          ],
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
          'Needs AI Sinhala subtitles on as well. Off by default. Turn it '
          'off at any time to go straight back to the current AI Sinhala '
          'engine; the change applies from the next video you play.',
          style: TextStyle(height: 1.45, color: _muted),
        ),
      ),
    );
  }
}

/// The full V2 settings page for phones.
class AiSubtitleV2PhoneSettings extends StatefulWidget {
  const AiSubtitleV2PhoneSettings({super.key, this.controller});

  final AiSubtitleV2SettingsController? controller;

  @override
  State<AiSubtitleV2PhoneSettings> createState() =>
      _AiSubtitleV2PhoneSettingsState();
}

class _AiSubtitleV2PhoneSettingsState extends State<AiSubtitleV2PhoneSettings> {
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
      appBar: AppBar(title: const Text('AI Sinhala V2')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          if (!_controller.loaded) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              _Section(children: [_EngineSwitch(controller: _controller)]),
              const SizedBox(height: 16),
              _Section(
                title: 'Translation provider',
                children: [
                  for (final choice
                      in AiSubtitleV2SettingsController.cloudChoices)
                    ListTile(
                      key: ValueKey('ai-v2-provider-${choice.id}'),
                      title: Text(choice.label,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(choice.detail,
                          style: const TextStyle(color: _muted)),
                      trailing: Icon(
                        choice.id == _controller.providerId
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        color: choice.id == _controller.providerId
                            ? _lime
                            : _muted,
                      ),
                      onTap: () => _controller.selectProvider(choice.id),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              _providerDetails(),
              const SizedBox(height: 16),
              _Section(
                title: 'Sinhala style',
                children: [
                  _Choices<TranslationTone>(
                    keyPrefix: 'ai-v2-tone',
                    value: _controller.settings.tone,
                    options: const [
                      (TranslationTone.spoken, 'Spoken Sinhala'),
                      (TranslationTone.formal, 'Formal'),
                    ],
                    onSelected: _controller.setTone,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _Section(
                title: 'Startup',
                children: [
                  _Choices<bool>(
                    keyPrefix: 'ai-v2-gate',
                    value: _controller.settings.hardGate,
                    options: const [
                      (false, 'Fast (3 s)'),
                      (true, 'Always wait for Sinhala'),
                    ],
                    onSelected: _controller.setHardGate,
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Text(
                      'Fast starts playback after at most 3 seconds and fills '
                      'in Sinhala as it arrives.',
                      style: TextStyle(color: _muted, fontSize: 12.5),
                    ),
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
                ],
              ),
              const SizedBox(height: 16),
              _Section(
                title: 'Display',
                children: [
                  SwitchListTile.adaptive(
                    key: const ValueKey('ai-v2-dual'),
                    value: _controller.settings.dualSubtitles,
                    onChanged: _controller.setDualSubtitles,
                    title: const Text('Dual subtitles'),
                    subtitle: const Text(
                        'A small English line under the '
                        'Sinhala.',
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
                      'Signs and lyrics: saved, but not applied yet. This '
                      'build translates them like dialogue.',
                      style: TextStyle(color: _muted, fontSize: 12.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _Section(
                title: 'Cache',
                children: [
                  ListTile(
                    title: Text(_cacheLabel(_controller.cacheBytes)),
                    subtitle: const Text(
                        'Translations and transcripts kept on this device.',
                        style: TextStyle(color: _muted)),
                    trailing: OutlinedButton(
                      key: const ValueKey('ai-v2-clear-cache'),
                      onPressed:
                          _controller.busy ? null : _controller.clearCache,
                      child: const Text('Clear Cache'),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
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
        child: Column(
          children: [
            if (choice.needsEndpoint)
              TextField(
                key: const ValueKey('ai-v2-endpoint'),
                controller: _endpoint,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Endpoint',
                  hintText: 'https://… or http://192.168.x.x:11434/v1',
                ),
              ),
            TextField(
              key: const ValueKey('ai-v2-model'),
              controller: _model,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Model'),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const ValueKey('ai-v2-save-endpoint'),
                onPressed: () => _controller.setEndpointAndModel(
                    endpoint: _endpoint.text, model: _model.text),
                child: const Text('Save endpoint'),
              ),
            ),
          ],
        ),
      ));
    }
    if (_controller.keySlot != null) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _controller.hasKey
                  ? 'Key saved on this device'
                  : _controller.otherKeyNote ??
                      (choice.requiresKey
                          ? 'No key saved'
                          : 'No key saved (optional for this endpoint)'),
              key: const ValueKey('ai-v2-key-status'),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: _controller.hasKey || _controller.hasOtherKey
                    ? _lime
                    : _muted,
              ),
            ),
            TextField(
              key: const ValueKey('ai-v2-key-field'),
              controller: _key,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: _controller.hasKey ? 'Replace API key' : 'API key',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  key: const ValueKey('ai-v2-save-key'),
                  onPressed: _controller.busy ? null : _saveKey,
                  child: const Text('Save key'),
                ),
                if (_controller.hasKey)
                  TextButton(
                    key: const ValueKey('ai-v2-remove-key'),
                    onPressed: _controller.busy ? null : _controller.removeKey,
                    child: const Text('Remove'),
                  ),
              ],
            ),
          ],
        ),
      ));
    }
    children.add(_TestRow(controller: _controller));
    return _Section(title: choice.label, children: children);
  }
}

String _cacheLabel(int? bytes) {
  if (bytes == null) return 'Cache size unknown';
  if (bytes < 1024 * 1024) return 'Cache: ${(bytes / 1024).ceil()} KB';
  return 'Cache: ${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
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
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: [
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
          const SizedBox(width: 8),
          OutlinedButton(
            key: const ValueKey('ai-v2-test'),
            onPressed: state == AiConnectionTestState.running
                ? null
                : controller.testConnection,
            child: const Text('Test Connection'),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _cardDeep,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: _border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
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

class _Choices<T> extends StatelessWidget {
  const _Choices({
    required this.keyPrefix,
    required this.value,
    required this.options,
    required this.onSelected,
  });

  final String keyPrefix;
  final T value;
  final List<(T, String)> options;
  final Future<void> Function(T value) onSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (option, label) in options)
            ChoiceChip(
              key: ValueKey('$keyPrefix-$option'),
              label: Text(label),
              selected: option == value,
              selectedColor: _moss,
              onSelected: (_) => onSelected(option),
            ),
        ],
      ),
    );
  }
}
