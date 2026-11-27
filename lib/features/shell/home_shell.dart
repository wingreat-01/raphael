import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/services.dart';

import '../../app/theme.dart';
import '../../core/responsive.dart';
import '../../core/ui.dart';
import '../ai/ai_indicator.dart';
import '../avatar/rafael_avatar.dart';
import '../chat/chat_screen.dart';
import '../chat/widgets/conversation_list.dart';
import '../memory/memory_screen.dart';
import '../settings/settings_screen.dart';
import '../tools/tools_screen.dart';
import '../voice/voice_controller.dart';
import '../voice/voice_mode_screen.dart';

/// Adaptive app shell.
/// - compact (<600): bottom navigation bar + history drawer
/// - medium (600–1100): navigation rail + history drawer
/// - expanded (≥1100): navigation rail + persistent history sidebar
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const _settingsIndex = 3;
  int _index = 0;

  static const _destinations = [
    (Icons.forum_outlined, Icons.forum_rounded, 'Chat'),
    (Icons.auto_awesome_motion_outlined, Icons.auto_awesome_motion, 'Memory'),
    (Icons.handyman_outlined, Icons.handyman_rounded, 'Tools'),
    (Icons.tune_outlined, Icons.tune_rounded, 'Settings'),
  ];

  static const _pages = <Widget>[
    ChatScreen(),
    MemoryScreen(),
    ToolsScreen(),
    SettingsScreen(),
  ];

  void _go(int i) => setState(() => _index = i);

  StreamSubscription<(int, String)>? _dueSub;
  StreamSubscription<void>? _bubbleSub;

  @override
  void initState() {
    super.initState();
    // In-app reminders (web): announce them while RAPHAEL is open.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tools = AppServices.of(context).tools;
      _bubbleSub = AppServices.of(context)
          .bubble
          .openVoiceRequests
          .listen((_) => _openVoiceFromBubble());
      _dueSub = tools.inApp.due.listen((r) {
        final (id, text) = r;
        unawaited(tools.reminders.markDone(id));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Reminder: $text'),
          duration: const Duration(seconds: 30),
          action: SnackBarAction(label: 'OK', onPressed: () {}),
        ));
      });
    });
  }

  /// The floating bubble was tapped: show voice mode, listening.
  void _openVoiceFromBubble() {
    if (!mounted) return;
    final voice = AppServices.of(context).voice;
    if (voice.isActive) {
      if (voice.phase == VoicePhase.idle) unawaited(voice.startListening());
      return;
    }
    setState(() => _index = 0);
    final nav = Navigator.of(context)..popUntil((r) => r.isFirst);
    unawaited(nav.push(VoiceModeScreen.route(autoListen: true)));
  }

  @override
  void dispose() {
    _dueSub?.cancel();
    _bubbleSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = WindowSize.of(context);
    final onChat = _index == 0;
    final showSidebar = ws.isExpanded && onChat;

    return Scaffold(
      drawer: onChat && !ws.isExpanded
          ? Drawer(
              child: SafeArea(
                child: Builder(
                  builder: (ctx) =>
                      ConversationList(onSelected: () => Navigator.pop(ctx)),
                ),
              ),
            )
          : null,
      bottomNavigationBar: ws.isCompact
          ? NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _go,
              destinations: [
                for (final (icon, sel, label) in _destinations)
                  NavigationDestination(
                    icon: Icon(icon),
                    selectedIcon: Icon(sel),
                    label: label,
                  ),
              ],
            )
          : null,
      body: HoloBackground(
        child: SafeArea(
          bottom: !ws.isCompact,
          child: Row(
            children: [
              if (!ws.isCompact) ...[
                NavigationRail(
                  selectedIndex: _index,
                  onDestinationSelected: _go,
                  labelType: NavigationRailLabelType.all,
                  groupAlignment: -0.6,
                  destinations: [
                    for (final (icon, sel, label) in _destinations)
                      NavigationRailDestination(
                        icon: Icon(icon),
                        selectedIcon: Icon(sel),
                        label: Text(label),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
              ],
              AnimatedSize(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                child: showSidebar
                    ? Container(
                        width: 290,
                        decoration: BoxDecoration(
                          color: RaphaelColors.navy.withValues(alpha: 0.6),
                          border: const Border(
                            right: BorderSide(color: RaphaelColors.stroke),
                          ),
                        ),
                        child: const Material(
                          type: MaterialType.transparency,
                          child: ConversationList(),
                        ),
                      )
                    : const SizedBox(width: 0),
              ),
              Expanded(
                child: Column(
                  children: [
                    _TopBar(
                      showMenu: onChat && !ws.isExpanded,
                      compact: ws.isCompact,
                      onSettings: () => _go(_settingsIndex),
                    ),
                    Expanded(
                      child: IndexedStack(
                        index: _index,
                        children: [
                          for (var i = 0; i < _pages.length; i++)
                            // Mute tickers (avatar animation) on hidden tabs.
                            TickerMode(enabled: i == _index, child: _pages[i]),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.showMenu,
    required this.compact,
    required this.onSettings,
  });

  final bool showMenu;
  final bool compact;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 60,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            if (showMenu)
              IconButton(
                tooltip: 'Conversations',
                icon: const Icon(Icons.menu_rounded),
                onPressed: () => Scaffold.of(context).openDrawer(),
              )
            else
              const SizedBox(width: 8),
            const RafaelAvatar(size: 32, animate: false),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'RAPHAEL',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontSize: compact ? 17 : 19,
                  letterSpacing: compact ? 5 : 7,
                  shadows: [
                    Shadow(
                      color: RaphaelColors.cyan.withValues(alpha: 0.6),
                      blurRadius: 14,
                    ),
                  ],
                ),
              ),
            ),
            // Dot-only indicator on very narrow phones.
            AiIndicator(compact: MediaQuery.sizeOf(context).width < 400),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: onSettings,
            ),
          ],
        ),
      ),
    );
  }
}
