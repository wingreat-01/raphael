import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../ai/ai_settings.dart';
import '../tools/ui/source_chips.dart' show openLink;

/// How to get a free key at each AI service, step by step.
class ProviderGuide {
  const ProviderGuide({
    required this.url,
    required this.site,
    required this.steps,
    required this.prefix,
    required this.blurb,
  });

  final String url;
  final String site;
  final List<String> steps;

  /// How the key starts, so people know they copied the right thing.
  final String prefix;
  final String blurb;

  static const of = <AiProviderId, ProviderGuide>{
    AiProviderId.groq: ProviderGuide(
      url: 'https://console.groq.com/keys',
      site: 'console.groq.com',
      blurb: 'Fastest replies. Free, no credit card.',
      prefix: 'gsk_',
      steps: [
        'Tap "Open Groq" and sign in (your Google account works).',
        'Tap "Create API Key", type any name (e.g. RAPHAEL) and confirm.',
        'Copy the key. It starts with gsk_ and is shown only once.',
      ],
    ),
    AiProviderId.gemini: ProviderGuide(
      url: 'https://aistudio.google.com/apikey',
      site: 'aistudio.google.com',
      blurb: 'Google\'s AI. Free daily allowance, no credit card.',
      prefix: 'AIza',
      steps: [
        'Tap "Open Google AI Studio" and sign in with your Google account.',
        'Tap "Create API key" (accept the terms if asked).',
        'Copy the key. It starts with AIza.',
      ],
    ),
    AiProviderId.openRouter: ProviderGuide(
      url: 'https://openrouter.ai/keys',
      site: 'openrouter.ai',
      blurb: 'Many free models in one place. No credit card.',
      prefix: 'sk-or-',
      steps: [
        'Tap "Open OpenRouter" and sign in (Google works).',
        'Tap "Create API Key", give it any name and create it.',
        'Copy the key. It starts with sk-or- and is shown only once.',
      ],
    ),
  };
}

/// Numbered steps and an "Open …" button for one service.
class KeySteps extends StatelessWidget {
  const KeySteps(this.id, {super.key});
  final AiProviderId id;

  @override
  Widget build(BuildContext context) {
    final g = ProviderGuide.of[id]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, s) in g.steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 22,
                  height: 22,
                  margin: const EdgeInsets.only(right: 10, top: 1),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: RaphaelColors.gold.withValues(alpha: 0.15),
                  ),
                  child: Text('${i + 1}', style: const TextStyle(fontSize: 12, color: RaphaelColors.gold)),
                ),
                Expanded(child: Text(s, style: const TextStyle(fontSize: 14, height: 1.4))),
              ],
            ),
          ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () => openLink(context, g.url),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: Text('Open ${id == AiProviderId.gemini ? 'Google AI Studio' : id.label}'),
        ),
      ],
    );
  }
}

/// Steps, a paste field and Connect: saves the key, then really tests it.
class KeySetupCard extends StatefulWidget {
  const KeySetupCard(this.id, {super.key, this.onConnected});
  final AiProviderId id;
  final VoidCallback? onConnected;

  @override
  State<KeySetupCard> createState() => _KeySetupCardState();
}

class _KeySetupCardState extends State<KeySetupCard> {
  final _ctl = TextEditingController();
  bool _busy = false;
  String? _result;
  bool _ok = false;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (clip?.text != null) setState(() => _ctl.text = clip!.text!.trim());
  }

  Future<void> _connect() async {
    final key = _ctl.text.trim();
    if (key.isEmpty) return;
    final s = AppServices.of(context);
    setState(() {
      _busy = true;
      _result = null;
    });
    await s.keys.set(widget.id, key);
    s.ai.clearCooldown(widget.id);
    final problem = await s.ai.test(widget.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = problem == null;
      _result = problem ?? 'Connected. ${widget.id.label} answered.';
    });
    if (problem == null) widget.onConnected?.call();
  }

  @override
  Widget build(BuildContext context) {
    final g = ProviderGuide.of[widget.id]!;
    final has = AppServices.of(context).keys.has(widget.id);
    final typed = _ctl.text.trim();
    final looksWrong = typed.isNotEmpty && !typed.startsWith(g.prefix);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        KeySteps(widget.id),
        const SizedBox(height: 12),
        TextField(
          controller: _ctl,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: has ? 'Key saved. Paste a new one to replace it.' : 'Paste your key (${g.prefix}…)',
            suffixIcon: IconButton(tooltip: 'Paste', icon: const Icon(Icons.content_paste_rounded), onPressed: _paste),
          ),
        ),
        if (looksWrong)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${widget.id.label} keys start with ${g.prefix}. Check that you copied the key.',
                style: const TextStyle(fontSize: 12, color: Colors.amber)),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            FilledButton(
              onPressed: _busy || typed.isEmpty ? null : _connect,
              child: Text(_busy ? 'Connecting…' : 'Connect'),
            ),
            const SizedBox(width: 12),
            if (_result != null)
              Expanded(
                child: Text(_result!,
                    style: TextStyle(fontSize: 13, color: _ok ? RaphaelColors.success : RaphaelColors.error)),
              ),
          ],
        ),
      ],
    );
  }
}
