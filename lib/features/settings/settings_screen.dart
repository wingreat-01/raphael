import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../app/theme.dart';
import '../../core/app_links.dart';
import '../../core/ui.dart';
import '../tools/ui/source_chips.dart' show openLink;
import '../ai/ai_settings.dart';
import '../ai/online/ai_service.dart';
import '../avatar/rafael_avatar.dart';
import '../voice/speech/speech_catalog.dart';
import '../voice/voice_setup_screen.dart';
import 'ai_services_screen.dart';

/// Settings. Everything here is saved on this device.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _haptics = true;
  AvatarState _preview = AvatarState.idle;

  @override
  Widget build(BuildContext context) {
    final services = AppServices.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([services.settings, services.ai, services.keys]),
      builder: (context, _) => _build(context, services.settings, services.ai),
    );
  }

  Widget _build(
    BuildContext context,
    AiSettingsController settings,
    AiService ai,
  ) {
    final s = settings.value;
    void save(AiSettings v) => settings.update(v);
    final next = ai.nextProvider;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            const SectionLabel('Assistant'),
            _Group(children: [
              const _InfoTile(
                icon: Icons.blur_circular_rounded,
                title: 'Name',
                value: 'RAPHAEL',
              ),
              _SwitchTile(
                icon: Icons.workspace_premium_outlined,
                title: 'Address me as "Master"',
                subtitle: 'Occasionally, in a natural way',
                value: s.addressAsMaster,
                onChanged: (v) => save(s.copyWith(addressAsMaster: v)),
              ),
              const _InfoTile(
                icon: Icons.psychology_outlined,
                title: 'Personality',
                value: 'Calm · Analytical',
              ),
            ]),
            const SectionLabel('AI'),
            _Group(children: [
              ListTile(
                leading: const Icon(Icons.cloud_outlined, color: RaphaelColors.cyan),
                title: const Text('AI services'),
                subtitle: Text(
                  !ai.isReady
                      ? 'Add a Gemini or OpenRouter API key'
                      : next == null
                          ? 'All services are resting after their limits'
                          : 'Next reply from ${next.label}',
                  style: TextStyle(
                    fontSize: 12,
                    color: ai.isReady && next != null ? RaphaelColors.textMuted : Colors.amber,
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const AiServicesScreen()),
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.verified_user_outlined, color: RaphaelColors.cyan),
                title: const Text('Ask before acting'),
                subtitle: Text(
                  s.askBeforeActing
                      ? 'Reminders, events, tasks and notes wait for you to tap Confirm.'
                      : 'Reminders, events, tasks and notes are done at once. Replies to '
                          'messages always ask first.',
                  style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                ),
                value: s.askBeforeActing,
                onChanged: (v) => save(s.copyWith(askBeforeActing: v)),
              ),
              _SliderTile(
                icon: Icons.thermostat_rounded,
                title: 'Temperature',
                subtitle: 'Lower is focused, higher is creative',
                value: s.temperature,
                min: 0,
                max: 1.5,
                divisions: 15,
                label: s.temperature.toStringAsFixed(1),
                onChanged: (v) => save(s.copyWith(temperature: v)),
              ),
              _SliderTile(
                icon: Icons.short_text_rounded,
                title: 'Max response length',
                subtitle: 'Tokens per reply',
                value: s.maxTokens.toDouble().clamp(128, 4096),
                min: 128,
                max: 4096,
                divisions: 31,
                label: '${s.maxTokens}',
                onChanged: (v) => save(s.copyWith(maxTokens: v.round())),
              ),
            ]),
            const SectionLabel('Voice'),
            _Group(children: [
              ValueListenableBuilder(
                valueListenable: AppServices.of(context).voiceSettings,
                builder: (context, v, _) => ListTile(
                  leading: const Icon(Icons.record_voice_over_outlined,
                      color: RaphaelColors.cyan),
                  title: const Text('Speech & voice'),
                  subtitle: Text(
                    'Google speech recognition  ·  '
                    'Voice: ${v.voiceId == SpeechCatalog.phoneVoiceId ? 'Phone voice' : SpeechCatalog.byId(v.voiceId)?.name ?? '—'}',
                    style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const VoiceSetupScreen()),
                  ),
                ),
              ),
            ]),
            if (AppServices.of(context).tools.context.phone.isSupported) ...[
              const SectionLabel('Phone access'),
              const _Group(children: [_PhoneAccessTile()]),
            ],
            if (AppServices.of(context).bubble.isSupported) ...[
              const SectionLabel('Quick access'),
              _Group(children: [
                ValueListenableBuilder<bool>(
                  valueListenable: AppServices.of(context).bubble.enabled,
                  builder: (context, on, _) => SwitchListTile(
                    secondary: const Icon(Icons.bubble_chart_outlined, color: RaphaelColors.cyan),
                    title: const Text('Floating bubble'),
                    subtitle: const Text(
                      'A RAPHAEL orb over other apps; tap it to talk. Needs '
                      '"Display over other apps" and shows a notification while on.',
                      style: TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                    ),
                    value: on,
                    onChanged: (v) async {
                      final ok = await AppServices.of(context).bubble.setEnabled(v);
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Allow "Display over other apps" for RAPHAEL, '
                              'then come back. The bubble turns on automatically.'),
                        ));
                      }
                    },
                  ),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: AppServices.of(context).bubble.enabled,
                  builder: (context, on, _) => !on
                      ? const SizedBox.shrink()
                      : ValueListenableBuilder<bool>(
                          valueListenable: AppServices.of(context).bubble.wander,
                          builder: (context, w, _) => SwitchListTile(
                            secondary: const Icon(Icons.moving_rounded, color: RaphaelColors.cyan),
                            title: const Text('Wander around the screen'),
                            subtitle: const Text(
                              'The orb drifts slowly to random spots and rests between moves. '
                              'Touching it stops it; it stays where you drop it for a while. '
                              'Off: it rests at the screen edge.',
                              style: TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
                            ),
                            value: w,
                            onChanged: (v) => AppServices.of(context).bubble.setWander(v),
                          ),
                        ),
                ),
              ]),
            ],
            const SectionLabel('Interface'),
            _Group(children: [
              _SwitchTile(
                icon: Icons.vibration_rounded,
                title: 'Haptic feedback',
                value: _haptics,
                onChanged: (v) => setState(() => _haptics = v),
              ),
              _AvatarPreview(
                state: _preview,
                onChanged: (s) => setState(() => _preview = s),
              ),
            ]),
            const SectionLabel('Privacy & storage'),
            _Group(children: [
              const _InfoTile(
                icon: Icons.cloud_outlined,
                title: 'AI replies',
                value: 'Gemini · OpenRouter',
              ),
              const _InfoTile(
                icon: Icons.storage_rounded,
                title: 'Chats & memories',
                value: 'Saved on this device',
              ),
            ]),
            const SectionLabel('About'),
            _Group(children: [
              const _VersionTile(),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined, color: RaphaelColors.cyan),
                title: const Text('Privacy policy'),
                trailing: const Icon(Icons.open_in_new_rounded, size: 18, color: RaphaelColors.textMuted),
                onTap: () => openLink(context, AppLinks.privacyPolicy),
              ),
              ListTile(
                leading: const Icon(Icons.mail_outline_rounded, color: RaphaelColors.cyan),
                title: const Text('Contact support'),
                subtitle: const Text(AppLinks.supportEmail,
                    style: TextStyle(fontSize: 12, color: RaphaelColors.textMuted)),
                onTap: () => openLink(context, AppLinks.email(subject: 'RAPHAEL support').toString()),
              ),
            ]),
            const SizedBox(height: 16),
            const Text(
              'Settings and API keys are saved on this device. '
              'Interface toggles are not saved yet.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: RaphaelColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _SliderTile extends StatelessWidget {
  const _SliderTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.label,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String label;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: RaphaelColors.cyan),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: RaphaelColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Text(label, style: const TextStyle(color: RaphaelColors.cyan)),
              const SizedBox(width: 8),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            label: label,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(indent: 56),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({
    required this.icon,
    required this.title,
    required this.value,
  });

  final IconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: RaphaelColors.cyan),
      title: Text(title),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 170),
        child: Text(
          value,
          textAlign: TextAlign.end,
          style: const TextStyle(color: RaphaelColors.textMuted, fontSize: 13),
        ),
      ),
    );
  }
}

/// Notification access for reading and replying to messages. Re-checks
/// when the user returns from the system settings page.
class _PhoneAccessTile extends StatefulWidget {
  const _PhoneAccessTile();

  @override
  State<_PhoneAccessTile> createState() => _PhoneAccessTileState();
}

class _PhoneAccessTileState extends State<_PhoneAccessTile> with WidgetsBindingObserver {
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final ok = await AppServices.of(context).tools.context.phone.hasNotificationAccess();
    if (mounted) setState(() => _allowed = ok);
  }

  @override
  Widget build(BuildContext context) {
    final allowed = _allowed;
    return ListTile(
      leading: const Icon(Icons.mark_chat_unread_outlined, color: RaphaelColors.cyan),
      title: const Text('Message notifications'),
      subtitle: Text(
        allowed == true
            ? 'Allowed: RAPHAEL can read and reply to Messenger, Gmail, SMS and other '
                'message notifications when you ask'
            : 'Not allowed: tap to let RAPHAEL read your message notifications',
        style: TextStyle(
          fontSize: 12,
          color: allowed == true ? RaphaelColors.textMuted : Colors.amber,
        ),
      ),
      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
      onTap: () => AppServices.of(context).tools.context.phone.openNotificationSettings(),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: Icon(icon, color: RaphaelColors.cyan),
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: const TextStyle(fontSize: 12, color: RaphaelColors.textMuted),
            ),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// Lets you inspect every avatar state (visual testing).
class _AvatarPreview extends StatelessWidget {
  const _AvatarPreview({required this.state, required this.onChanged});
  final AvatarState state;
  final ValueChanged<AvatarState> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.animation_rounded, color: RaphaelColors.cyan),
              SizedBox(width: 16),
              Text('Avatar state preview'),
            ],
          ),
          const SizedBox(height: 12),
          Center(child: RafaelAvatar(state: state, size: 180)),
          const SizedBox(height: 8),
          Center(child: AvatarStatusText(state: state)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final s in AvatarState.values)
                ChoiceChip(
                  label: Text(s.name.toUpperCase()),
                  labelStyle: TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.5,
                    color: s == state ? RaphaelColors.void_ : RaphaelColors.ice,
                  ),
                  selected: s == state,
                  selectedColor: s == AvatarState.error
                      ? RaphaelColors.error
                      : RaphaelColors.cyan,
                  backgroundColor: RaphaelColors.surfaceHigh,
                  side: const BorderSide(color: RaphaelColors.stroke),
                  showCheckmark: false,
                  onSelected: (_) => onChanged(s),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The version; tapping it 7 times turns personal features on or off.
class _VersionTile extends StatefulWidget {
  const _VersionTile();
  @override
  State<_VersionTile> createState() => _VersionTileState();
}

class _VersionTileState extends State<_VersionTile> {
  int _taps = 0;
  DateTime _last = DateTime(0);

  void _tap() {
    final now = DateTime.now();
    _taps = now.difference(_last) > const Duration(seconds: 2) ? 1 : _taps + 1;
    _last = now;
    if (_taps < 7) return;
    _taps = 0;
    final c = AppServices.of(context).settings;
    final on = !c.value.personalFeatures;
    c.update(c.value.copyWith(personalFeatures: on));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(on ? 'Personal features on.' : 'Personal features off.')));
  }

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: _tap,
        child: const _InfoTile(
          icon: Icons.info_outline_rounded,
          title: 'Version',
          value: '1.1.0 · Online AI',
        ),
      );
}
