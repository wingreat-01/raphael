import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/ui.dart';
import '../ai/ai_settings.dart';
import '../avatar/rafael_avatar.dart';
import 'key_guide.dart';

/// First launch: welcome, a free AI key (guided), and a few first things to
/// say. Shown once; it can be skipped.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  static const _kDone = 'app.onboarded';

  /// Has the user finished or skipped setup?
  static Future<bool> isDone() async => (await SharedPreferences.getInstance()).getBool(_kDone) ?? false;

  static Future<void> markDone() async => (await SharedPreferences.getInstance()).setBool(_kDone, true);

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;
  bool _connected = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int page) {
    _pages.animateToPage(page, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  Future<void> _finish() async {
    await OnboardingScreen.markDone();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  for (var i = 0; i < 3; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      margin: const EdgeInsets.only(right: 6),
                      width: i == _page ? 22 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        color: i == _page ? RaphaelColors.gold : RaphaelColors.stroke,
                      ),
                    ),
                  const Spacer(),
                  if (_page < 2) TextButton(onPressed: _finish, child: const Text('Skip')),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                onPageChanged: (p) => setState(() => _page = p),
                children: [
                  _Welcome(onNext: () => _go(1)),
                  _KeyPage(
                    connected: _connected,
                    onConnected: () => setState(() => _connected = true),
                    onNext: () => _go(2),
                  ),
                  _Ready(connected: _connected, onStart: _finish),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _pageBody(List<Widget> children) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 32), children: children),
      ),
    );

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onNext});
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => _pageBody([
        const SizedBox(height: 8),
        const Center(child: RafaelAvatar(size: 180)),
        const SizedBox(height: 20),
        const Text('Hi, I\'m RAPHAEL',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        const Text('Your voice-first assistant. Just say it — I\'ll take care of the rest.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: RaphaelColors.textMuted)),
        const SizedBox(height: 24),
        for (final (icon, text) in const [
          (Icons.mic_none_rounded, 'Talk naturally, and hear answers out loud'),
          (Icons.alarm_rounded, 'Reminders that speak, alarms, calendar and notes'),
          (Icons.payments_outlined, 'Track spending, income and money goals'),
          (Icons.lock_outline_rounded, 'Your chats and records stay on this phone'),
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Icon(icon, color: RaphaelColors.gold),
                const SizedBox(width: 14),
                Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
              ],
            ),
          ),
        const SizedBox(height: 28),
        FilledButton(onPressed: onNext, child: const Text('Get started')),
      ]);
}

class _KeyPage extends StatelessWidget {
  const _KeyPage({required this.connected, required this.onConnected, required this.onNext});
  final bool connected;
  final VoidCallback onConnected;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final keys = AppServices.of(context).keys;
    return ListenableBuilder(
      listenable: keys,
      builder: (context, _) => _pageBody([
        const Text('Connect a free AI',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        const Text(
          'RAPHAEL thinks with an AI service of your choice, using your own free key. '
          'It takes about two minutes, needs no credit card, and your key is stored '
          'encrypted on this phone only.',
          style: TextStyle(fontSize: 14, color: RaphaelColors.textMuted),
        ),
        const SizedBox(height: 16),
        GlassPanel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text('Groq', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: RaphaelColors.gold.withValues(alpha: 0.15),
                    ),
                    child: const Text('Recommended', style: TextStyle(fontSize: 11, color: RaphaelColors.gold)),
                  ),
                ],
              ),
              Text(ProviderGuide.of[AiProviderId.groq]!.blurb,
                  style: const TextStyle(fontSize: 13, color: RaphaelColors.textMuted)),
              const SizedBox(height: 12),
              KeySetupCard(AiProviderId.groq, onConnected: onConnected),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Add a backup (optional)'),
            subtitle: const Text(
              'When one service reaches its free daily limit, RAPHAEL switches to the next.',
              style: TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
            ),
            children: [
              for (final id in const [AiProviderId.gemini, AiProviderId.openRouter])
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: GlassPanel(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(id.label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                        Text(ProviderGuide.of[id]!.blurb,
                            style: const TextStyle(fontSize: 13, color: RaphaelColors.textMuted)),
                        const SizedBox(height: 12),
                        KeySetupCard(id, onConnected: onConnected),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: onNext,
          child: Text(connected || keys.any ? 'Continue' : 'Continue without a key'),
        ),
      ]),
    );
  }
}

class _Ready extends StatelessWidget {
  const _Ready({required this.connected, required this.onStart});
  final bool connected;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final hasKey = AppServices.of(context).keys.any;
    return _pageBody([
      const SizedBox(height: 8),
      const Center(child: RafaelAvatar(size: 120, state: AvatarState.speaking)),
      const SizedBox(height: 16),
      Text(hasKey ? 'You\'re ready' : 'Almost ready',
          textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      Text(
        hasKey
            ? 'Type or tap the microphone and try one of these:'
            : 'Add a free key any time in Settings → AI services. Then try one of these:',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14, color: RaphaelColors.textMuted),
      ),
      const SizedBox(height: 16),
      for (final s in const [
        'Remind me to drink water in 30 minutes',
        'What\'s on my calendar tomorrow?',
        'I spent 250 pesos on gasoline',
        'What\'s the latest news?',
      ])
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: GlassPanel(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text('“$s”', style: const TextStyle(color: RaphaelColors.gold)),
          ),
        ),
      const SizedBox(height: 12),
      const Text(
        'Tip: in Settings you can turn on the floating orb (hold it to talk over any app) '
        'and choose RAPHAEL\'s voice.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: RaphaelColors.textMuted),
      ),
      const SizedBox(height: 24),
      FilledButton(onPressed: onStart, child: const Text('Start')),
    ]);
  }
}
