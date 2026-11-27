import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/ui.dart';
import '../../core/transfer.dart';
import 'speech/phone_voice.dart';
import 'speech/speech_catalog.dart';
import 'speech/speech_pack_store.dart';
import 'voice_controller.dart';
import 'voice_settings.dart';

/// Speech recognition language, the voice for spoken replies, and voice
/// behaviour.
class VoiceSetupScreen extends StatefulWidget {
  const VoiceSetupScreen({super.key});

  @override
  State<VoiceSetupScreen> createState() => _VoiceSetupScreenState();
}

class _VoiceSetupScreenState extends State<VoiceSetupScreen> with WidgetsBindingObserver {
  late final AppServices _services = AppServices.of(context);
  VoiceController get _voice => _services.voice;
  SpeechPackStore get _packs => _voice.packs;
  VoiceSettingsController get _settings => _services.voiceSettings;

  final Map<String, bool> _installed = {};
  final Map<String, (TransferCancelToken, TransferProgress?)> _downloads = {};
  bool _previewing = false;

  /// (id, name) from the phone's recognizer; null while loading.
  List<(String, String)>? _locales;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    unawaited(_loadLocales());
    unawaited(_checkFilipino());
    WidgetsBinding.instance.addObserver(this);
  }

  /// The phone's Filipino voice is installed (null while checking).
  bool? _filipino;

  Future<void> _checkFilipino() async {
    final ok = await _voice.phoneVoice.hasLanguage(SpeechLang.filipino);
    if (mounted) setState(() => _filipino = ok);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Android's voice settings: the Filipino voice may be there now.
    if (state == AppLifecycleState.resumed) unawaited(_checkFilipino());
  }

  Future<void> _loadLocales() async {
    final list = await _voice.recognizer.locales();
    list.sort((a, b) => a.$2.compareTo(b.$2));
    if (mounted) setState(() => _locales = list);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final d in _downloads.values) {
      d.$1.cancel();
    }
    super.dispose();
  }

  Future<void> _refresh() async {
    for (final p in SpeechCatalog.all) {
      _installed[p.id] = await _packs.isInstalled(p);
    }
    if (mounted) setState(() {});
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  /// Downloads [pack] and anything it requires.
  Future<void> _download(SpeechPack pack) async {
    for (final p in SpeechCatalog.withRequirements(pack)) {
      if (_installed[p.id] ?? false) continue;
      final token = TransferCancelToken();
      setState(() => _downloads[p.id] = (token, null));
      try {
        await for (final ev in _packs.download(p, token)) {
          if (!mounted) return;
          setState(() => _downloads[p.id] = (token, ev));
        }
      } catch (e) {
        if (mounted && !token.isCancelled) _toast(e.toString());
        if (mounted) setState(() => _downloads.remove(p.id));
        await _refresh();
        return;
      }
      if (mounted) setState(() => _downloads.remove(p.id));
    }
    await _refresh();
    await _voice.prepare();
  }

  Future<void> _delete(SpeechPack pack) async {
    await _packs.delete(pack);
    await _refresh();
    await _voice.prepare();
  }

  Future<void> _select(VoiceSettings s) async {
    await _settings.update(s);
    await _voice.prepare();
  }

  Future<void> _preview() async {
    setState(() => _previewing = true);
    try {
      await _voice.prepare();
      await _voice.preview(
        'Good evening, Master. I am RAPHAEL. All systems are operating normally.',
      );
    } catch (e) {
      _toast('Preview failed: $e');
    }
    if (mounted) setState(() => _previewing = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: RaphaelColors.navy,
        surfaceTintColor: Colors.transparent,
        title: const Text('VOICE', style: TextStyle(letterSpacing: 4, fontSize: 16)),
      ),
      body: HoloBackground(
        child: ValueListenableBuilder<VoiceSettings>(
                valueListenable: _settings,
                builder: (context, s, _) => Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        const SectionLabel('Speech recognition'),
                        _languagePicker(s),
                        const SectionLabel('Voice for replies'),
                        if (!_packs.isSupported)
                          const Text(
                            'This browser cannot store voices, so replies are shown as text.',
                            style: TextStyle(fontSize: 13, color: RaphaelColors.textMuted),
                          )
                        else ...[
                          for (final p in SpeechCatalog.voices)
                            _packTile(p,
                                selected: s.voiceId == p.id,
                                onSelect: () => _select(s.copyWith(voiceId: p.id))),
                          if (_voice.phoneVoice.isSupported) _phoneVoiceTile(s),
                          _sliders(s),
                        ],
                        if (_voice.phoneVoice.isSupported) ...[
                          const SectionLabel('Tagalog'),
                          _filipinoPanel(s),
                        ],
                        const SectionLabel('Conversation'),
                        _toggles(s),
                        const SizedBox(height: 16),
                        const Text(
                          "Speech is recognized by the phone's Google speech service, "
                          'which may send audio to Google unless an offline speech pack '
                          'for your language is installed. Voices run on this device; '
                          'they read English through a pronunciation dictionary, so '
                          'unusual words may be mispronounced.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _packTile(SpeechPack p, {required bool selected, required VoidCallback onSelect}) {
    final installed = SpeechCatalog.withRequirements(p)
        .every((x) => _installed[x.id] ?? false);
    final active = SpeechCatalog.withRequirements(p)
        .map((x) => _downloads[x.id])
        .whereType<(TransferCancelToken, TransferProgress?)>()
        .firstOrNull;
    final progress = active?.$2;
    final extra = p.requires
        .map(SpeechCatalog.byId)
        .whereType<SpeechPack>()
        .where((x) => !(_installed[x.id] ?? false))
        .fold<int>(0, (a, x) => a + x.transferBytes);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassPanel(
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: installed ? 'Use ${p.name}' : 'Download first',
                  onPressed: installed ? onSelect : null,
                  icon: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? RaphaelColors.cyan : RaphaelColors.textMuted,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.name),
                      Text(
                        '${p.description}  ·  ${formatBytes(p.transferBytes + extra)}',
                        style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                      ),
                    ],
                  ),
                ),
                if (active != null)
                  TextButton(onPressed: active.$1.cancel, child: const Text('Cancel'))
                else if (installed)
                  IconButton(
                    tooltip: 'Delete ${p.name}',
                    icon: const Icon(Icons.delete_outline_rounded),
                    color: RaphaelColors.textMuted,
                    onPressed: () => _delete(p),
                  )
                else
                  TextButton.icon(
                    onPressed: () => _download(p),
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Get'),
                  ),
              ],
            ),
            if (active != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: progress?.stage == TransferStage.transferring ||
                              progress?.stage == TransferStage.preparing
                          ? progress?.fraction
                          : null,
                      minHeight: 3,
                      color: RaphaelColors.cyan,
                      backgroundColor: RaphaelColors.surfaceHigh,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      switch (progress?.stage) {
                        TransferStage.verifying => 'Verifying…',
                        TransferStage.extracting => 'Unpacking (this can take a minute)…',
                        _ when progress?.total != null =>
                          '${formatBytes(progress!.done)} of ${formatBytes(progress.total)}',
                        _ => 'Starting…',
                      },
                      style: const TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _languagePicker(VoiceSettings s) {
    final locales = _locales;
    final known = locales?.any((l) => l.$1 == s.language) ?? false;
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.translate_rounded, color: RaphaelColors.cyan),
          const SizedBox(width: 16),
          const Expanded(child: Text('Spoken language')),
          if (locales == null)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else
            Flexible(
              child: DropdownButton<String>(
                isExpanded: true,
                value: known ? s.language : '',
                underline: const SizedBox.shrink(),
                dropdownColor: RaphaelColors.surfaceHigh,
                items: [
                  const DropdownMenuItem(value: '', child: Text('Phone language')),
                  for (final (id, name) in locales)
                    DropdownMenuItem(value: id, child: Text(name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => _select(s.copyWith(language: v ?? '')),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sliders(VoiceSettings s) => GlassPanel(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _slider('Speaking speed', s.speed, 0.7, 1.4, '${s.speed.toStringAsFixed(2)}×',
                (v) => _settings.update(s.copyWith(speed: v))),
            _slider('Pitch', s.pitch, 0.85, 1.15, '${s.pitch.toStringAsFixed(2)}×',
                (v) => _settings.update(s.copyWith(pitch: v))),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _previewing ? null : _preview,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(_previewing ? 'Speaking…' : 'Preview voice'),
              ),
            ),
          ],
        ),
      );

  Widget _slider(String label, double v, double min, double max, String text,
          ValueChanged<double> onChanged) =>
      Row(
        children: [
          SizedBox(width: 120, child: Text(label)),
          Expanded(
            child: Slider(
              value: v.clamp(min, max),
              min: min,
              max: max,
              divisions: ((max - min) / 0.05).round(),
              label: text,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(text, style: const TextStyle(color: RaphaelColors.cyan)),
          ),
        ],
      );

  /// The phone's own voice for everything (English and Filipino).
  Widget _phoneVoiceTile(VoiceSettings s) {
    final selected = s.voiceId == SpeechCatalog.phoneVoiceId;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassPanel(
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Use the phone voice',
              onPressed: () => _select(s.copyWith(voiceId: SpeechCatalog.phoneVoiceId)),
              icon: Icon(
                selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                color: selected ? RaphaelColors.cyan : RaphaelColors.textMuted,
              ),
            ),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Phone voice (Google)'),
                  Text(
                    "Your phone's own voice. Speaks English and Filipino; no download.",
                    style: TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Tagalog sentences use the phone's Filipino voice.
  Widget _filipinoPanel(VoiceSettings s) {
    final installed = _filipino;
    return GlassPanel(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          SwitchListTile(
            title: const Text('Filipino voice for Tagalog'),
            subtitle: const Text(
              'Tagalog and Taglish replies and reminders are spoken by the phone\'s '
              'Filipino voice; English stays with your chosen voice.',
              style: TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
            ),
            value: s.filipinoVoice,
            onChanged: (v) => _settings.update(s.copyWith(filipinoVoice: v)),
          ),
          ListTile(
            leading: Icon(
              installed == true ? Icons.check_circle_rounded : Icons.download_rounded,
              color: installed == true ? RaphaelColors.cyan : Colors.amber,
            ),
            title: Text(installed == null
                ? 'Checking the Filipino voice…'
                : installed
                    ? 'Filipino voice installed'
                    : 'Filipino voice not installed'),
            subtitle: Text(
              installed == true
                  ? 'Works offline.'
                  : 'Tap, then open Google (Speech Services) → Install voice data → '
                      'Filipino. Until then Tagalog is read by the English voice.',
              style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 18),
            onTap: _voice.phoneVoice.openSettings,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _previewing ? null : _previewTagalog,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Preview Tagalog'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _previewTagalog() async {
    setState(() => _previewing = true);
    try {
      await _voice.prepare();
      await _voice.preview('Magandang gabi po, Master. Ako si RAPHAEL. Handa na po ako.');
    } catch (e) {
      _toast('Preview failed: $e');
    }
    if (mounted) setState(() => _previewing = false);
  }

  Widget _toggles(VoiceSettings s) => GlassPanel(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            SwitchListTile(
              title: const Text('Speak replies'),
              value: s.speakReplies,
              onChanged: (v) => _settings.update(s.copyWith(speakReplies: v)),
            ),
            SwitchListTile(
              title: const Text('Send automatically'),
              subtitle: const Text('After showing what you said for 2 seconds'),
              value: s.autoSend,
              onChanged: (v) => _settings.update(s.copyWith(autoSend: v)),
            ),
            SwitchListTile(
              title: const Text('Hands-free conversation'),
              subtitle: const Text('Listens again after RAPHAEL speaks and stops when you finish'),
              value: s.handsFree,
              onChanged: (v) => _select(_settings.value.copyWith(handsFree: v)),
            ),
          ],
        ),
      );
}
