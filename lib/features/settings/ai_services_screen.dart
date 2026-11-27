import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/ui.dart';
import '../ai/ai_settings.dart';
import '../ai/online/ai_keys.dart';
import '../ai/online/ai_service.dart';
import '../onboarding/key_guide.dart';
import '../tools/maps/routes.dart';
import '../tools/web/web_search.dart';

/// API keys, models and status of the online AI services, in fallback order.
class AiServicesScreen extends StatelessWidget {
  const AiServicesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppServices.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: RaphaelColors.navy,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'AI SERVICES',
          style: TextStyle(letterSpacing: 4, fontSize: 16),
        ),
      ),
      body: HoloBackground(
        child: ListenableBuilder(
          listenable: Listenable.merge([s.ai, s.keys, s.settings]),
          builder: (context, _) => Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  _firstChoice(s),
                  for (final (i, id) in s.settings.value.order.indexed) ...[
                    SectionLabel('${i + 1}. ${id.label}'),
                    _ProviderPanel(id: id),
                  ],
                  const SectionLabel('Web search (Tavily)'),
                  const _SearchPanel(),
                  if (s.settings.value.personalFeatures) ...[
                    const SectionLabel('Travel times (Google Maps)'),
                    const _MapsPanel(),
                  ],
                  if (s.ai.lastReply case final r?) ...[
                    const SectionLabel('Last reply'),
                    GlassPanel(
                      child: Text(
                        '${r.provider.label} · ${r.model}\n'
                        'First words after ${(r.firstTextMs / 1000).toStringAsFixed(1)} s · '
                        'complete after ${(r.totalMs / 1000).toStringAsFixed(1)} s',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Text(
                    'Privacy: your messages, the memories RAPHAEL uses to answer, and '
                    'open documents are sent to the service that answers. Google may '
                    'use free-tier Gemini conversations to improve its products. '
                    'Chats, memories, notes and reminders are stored only on this '
                    'phone. API keys are stored encrypted on this phone.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      color: RaphaelColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Which service answers first; the other takes over at its limits.
Widget _firstChoice(AppServices s) {
  final first = s.settings.value.first;
  final rest = s.settings.value.order
      .skip(1)
      .map((id) => id.label)
      .join(', then ');
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SectionLabel('Ask first'),
      SegmentedButton<AiProviderId>(
        showSelectedIcon: false,
        segments: [
          for (final id in AiProviderId.values)
            ButtonSegment(value: id, label: Text(id.label)),
        ],
        selected: {first},
        onSelectionChanged: (v) =>
            s.settings.update(s.settings.value.copyWith(first: v.single)),
      ),
      const SizedBox(height: 8),
      Text(
        'RAPHAEL asks ${first.label} first. When its free limit is used up or it is '
        'unavailable, $rest answers. A service that hit its limit is skipped '
        'until the limit resets.',
        style: const TextStyle(fontSize: 13, color: RaphaelColors.textMuted),
      ),
    ],
  );
}

/// The Google Maps (Routes API) key for travel times, a test, today's usage.
class _MapsPanel extends StatefulWidget {
  const _MapsPanel();
  @override
  State<_MapsPanel> createState() => _MapsPanelState();
}

class _MapsPanelState extends State<_MapsPanel> {
  String? _result;
  bool? _ok;
  bool _testing = false;
  (int, int)? _usage;

  RoutesService get _routes => AppServices.of(context).tools.context.routes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshUsage();
  }

  Future<void> _refreshUsage() async {
    final u = await _routes.usage();
    if (mounted) setState(() => _usage = u);
  }

  Future<void> _editKey() async {
    final keys = AppServices.of(context).keys;
    final ctl = TextEditingController();
    final key = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Google Maps API key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'In Google Cloud Console: create a project, add billing, enable '
              '"Routes API", then create an API key (restrict it to Routes API) '
              'and paste it here.',
              style: TextStyle(fontSize: 13, color: RaphaelColors.textMuted),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctl,
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(hintText: 'AIza…'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final clip = await Clipboard.getData(Clipboard.kTextPlain);
              if (clip?.text != null) ctl.text = clip!.text!.trim();
            },
            child: const Text('Paste'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (key == null || key.trim().isEmpty) return;
    await keys.setMapsKey(key);
    setState(() => _result = null);
    await _test();
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    try {
      // Fixed places, so the test needs no location.
      final r = await _routes.estimate(
        fromAddress: 'Cebu IT Park',
        to: 'SM Seaside City Cebu',
      );
      _ok = true;
      _result =
          'Connected. IT Park → SM Seaside: ${formatMinutes(r.seconds)} '
          '${r.motorcycle ? 'by motorcycle' : 'by car'}.';
    } on RoutesException catch (e) {
      _ok = false;
      _result = e.message;
    }
    await _refreshUsage();
    if (mounted) setState(() => _testing = false);
  }

  @override
  Widget build(BuildContext context) {
    final keys = AppServices.of(context).keys;
    final key = keys.mapsKey;
    final usage = _usage;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            key == null
                ? 'Not set up. Add a Google Maps key so RAPHAEL can tell how long a ride '
                      'takes with live traffic. "Take me to…" works without a key.'
                : 'Key ${AiKeys.mask(key)}'
                      '${usage == null ? '' : '  ·  ${usage.$1} of ${usage.$2} checks used today'}',
            style: const TextStyle(
              fontSize: 13,
              color: RaphaelColors.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.tonalIcon(
                onPressed: _editKey,
                icon: const Icon(Icons.key_rounded, size: 18),
                label: Text(key == null ? 'Add key' : 'Change key'),
              ),
              if (key != null) ...[
                OutlinedButton(
                  onPressed: _testing ? null : _test,
                  child: Text(_testing ? 'Testing…' : 'Test'),
                ),
                TextButton(
                  onPressed: () async {
                    await keys.setMapsKey(null);
                    setState(() => _result = null);
                  },
                  child: const Text('Remove key'),
                ),
              ],
            ],
          ),
          if (_result != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _result!,
                style: TextStyle(
                  fontSize: 12,
                  color: _ok == true ? RaphaelColors.cyan : RaphaelColors.error,
                ),
              ),
            ),
          const SizedBox(height: 8),
          const Text(
            'Only your starting point and destination go to Google. RAPHAEL stops at '
            '60 checks a day so personal use stays inside Google\'s free monthly allowance.',
            style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
          ),
        ],
      ),
    );
  }
}

/// The Tavily key for web search, a test, and today's usage.
class _SearchPanel extends StatefulWidget {
  const _SearchPanel();
  @override
  State<_SearchPanel> createState() => _SearchPanelState();
}

class _SearchPanelState extends State<_SearchPanel> {
  String? _result;
  bool? _ok;
  bool _testing = false;
  (int, int)? _usage;

  WebSearch get _web => AppServices.of(context).tools.context.web;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshUsage();
  }

  Future<void> _refreshUsage() async {
    final u = await _web.usage();
    if (mounted) setState(() => _usage = u);
  }

  Future<void> _editKey() async {
    final keys = AppServices.of(context).keys;
    final ctl = TextEditingController();
    final key = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tavily API key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Create a free key at app.tavily.com and paste it here.',
              style: TextStyle(fontSize: 13, color: RaphaelColors.textMuted),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctl,
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(hintText: 'tvly-…'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final clip = await Clipboard.getData(Clipboard.kTextPlain);
              if (clip?.text != null) ctl.text = clip!.text!.trim();
            },
            child: const Text('Paste'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (key == null || key.trim().isEmpty) return;
    await keys.setSearchKey(key);
    setState(() => _result = null);
    await _test();
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    try {
      final r = await _web.search('Philippines news today');
      _ok = r.isNotEmpty;
      _result = r.isEmpty
          ? 'Connected, but the test search found nothing.'
          : 'Connected. Found ${r.length} results.';
    } on WebSearchException catch (e) {
      _ok = false;
      _result = e.message;
    }
    await _refreshUsage();
    if (mounted) setState(() => _testing = false);
  }

  @override
  Widget build(BuildContext context) {
    final keys = AppServices.of(context).keys;
    final key = keys.searchKey;
    final usage = _usage;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            key == null
                ? 'Not set up. RAPHAEL can search the internet for current news, prices '
                      'and weather once you add a free Tavily key.'
                : 'Key ${AiKeys.mask(key)}'
                      '${usage == null ? '' : '  ·  ${usage.$1} of ${usage.$2} searches used today'}',
            style: const TextStyle(
              fontSize: 13,
              color: RaphaelColors.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.tonalIcon(
                onPressed: _editKey,
                icon: const Icon(Icons.key_rounded, size: 18),
                label: Text(key == null ? 'Add key' : 'Change key'),
              ),
              if (key != null) ...[
                OutlinedButton(
                  onPressed: _testing ? null : _test,
                  child: Text(_testing ? 'Testing…' : 'Test'),
                ),
                TextButton(
                  onPressed: () async {
                    await keys.setSearchKey(null);
                    setState(() => _result = null);
                  },
                  child: const Text('Remove key'),
                ),
              ],
            ],
          ),
          if (_result != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _result!,
                style: TextStyle(
                  fontSize: 12,
                  color: _ok == true ? RaphaelColors.cyan : RaphaelColors.error,
                ),
              ),
            ),
          const SizedBox(height: 8),
          const Text(
            'RAPHAEL searches only for current information (news, prices, weather, scores) '
            'or when you ask it to, uses 3–5 results, and stops at 40 searches a day to '
            'protect your free allowance. Your question goes to Tavily.',
            style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _ProviderPanel extends StatefulWidget {
  const _ProviderPanel({required this.id});
  final AiProviderId id;

  @override
  State<_ProviderPanel> createState() => _ProviderPanelState();
}

class _ProviderPanelState extends State<_ProviderPanel> {
  List<String>? _models;
  bool _loadingModels = false;
  bool _testing = false;
  String? _testResult;
  bool? _testOk;

  AiProviderId get id => widget.id;

  Future<void> _editKey() async {
    final services = AppServices.of(context);
    final ctl = TextEditingController();
    final key = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${id.label} API key'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KeySteps(id),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                autofocus: true,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(hintText: 'Paste key'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final clip = await Clipboard.getData(Clipboard.kTextPlain);
              if (clip?.text != null) ctl.text = clip!.text!.trim();
            },
            child: const Text('Paste'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (key == null || key.trim().isEmpty) return;
    await services.keys.set(id, key);
    services.ai.clearCooldown(id);
    setState(() {
      _models = null;
      _testResult = null;
    });
    await _test();
  }

  Future<void> _removeKey() async {
    final services = AppServices.of(context);
    await services.keys.set(id, null);
    setState(() {
      _models = null;
      _testResult = null;
    });
  }

  Future<void> _loadModels() async {
    setState(() => _loadingModels = true);
    try {
      final list = await AppServices.of(context).ai.models(id);
      if (mounted) setState(() => _models = list);
    } on AiException catch (e) {
      if (mounted) {
        setState(() {
          _testResult = e.message;
          _testOk = false;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final problem = await AppServices.of(context).ai.test(id);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = problem == null;
      _testResult = problem ?? 'Connected. ${id.label} answered.';
    });
  }

  Future<void> _setModel(String model) async {
    final services = AppServices.of(context);
    final st = services.settings.value;
    await services.settings.update(
      st.withProvider(id, st.provider(id).copyWith(model: model)),
    );
    services.ai.clearCooldown(id);
  }

  @override
  Widget build(BuildContext context) {
    final services = AppServices.of(context);
    final p = services.settings.value.provider(id);
    final key = services.keys.keyFor(id);
    final note = services.ai.noteFor(id);
    final models = _models;

    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: const EdgeInsets.only(left: 12),
            title: Text('Use ${id.label}'),
            subtitle: Text(
              key == null
                  ? 'No API key'
                  : note != null
                  ? '$note (skipped for now)'
                  : 'Key ${AiKeys.mask(key)}',
              style: TextStyle(
                fontSize: 12,
                color: note != null ? Colors.amber : RaphaelColors.textMuted,
              ),
            ),
            value: p.enabled,
            onChanged: (v) => services.settings.update(
              services.settings.value.withProvider(id, p.copyWith(enabled: v)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _editKey,
                  icon: const Icon(Icons.key_rounded, size: 18),
                  label: Text(key == null ? 'Add key' : 'Change key'),
                ),
                if (key != null) ...[
                  OutlinedButton(
                    onPressed: _testing ? null : _test,
                    child: Text(_testing ? 'Testing…' : 'Test'),
                  ),
                  TextButton(
                    onPressed: _removeKey,
                    child: const Text('Remove key'),
                  ),
                ],
              ],
            ),
          ),
          if (_testResult != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 0, 0),
              child: Text(
                _testResult!,
                style: TextStyle(
                  fontSize: 12,
                  color: _testOk == true
                      ? RaphaelColors.cyan
                      : RaphaelColors.error,
                ),
              ),
            ),
          if (key != null) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Row(
                children: [
                  const Text('Model', style: TextStyle(fontSize: 13)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: models == null
                        ? Text(
                            p.model.isEmpty ? 'Automatic' : p.model,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: RaphaelColors.textMuted,
                            ),
                          )
                        : DropdownButton<String>(
                            isExpanded: true,
                            value: models.contains(p.model) ? p.model : '',
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('Automatic'),
                              ),
                              for (final m in models)
                                DropdownMenuItem(
                                  value: m,
                                  child: Text(
                                    m,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (m) => _setModel(m ?? ''),
                          ),
                  ),
                  if (models == null)
                    TextButton(
                      onPressed: _loadingModels ? null : _loadModels,
                      child: Text(_loadingModels ? 'Loading…' : 'Choose'),
                    ),
                ],
              ),
            ),
            if (id == AiProviderId.openRouter)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 4, 0, 0),
                child: Text(
                  'Only free models (ending in ":free") are listed.',
                  style: TextStyle(
                    fontSize: 11,
                    color: RaphaelColors.textMuted,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
