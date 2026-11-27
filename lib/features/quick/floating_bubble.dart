import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bubble_frames.dart';

/// Optional floating RAPHAEL orb over other apps (Android only).
///
/// The orb itself is native (`BubbleService.kt`). It is shown only while
/// RAPHAEL is in the background, and tapping it brings RAPHAEL back in
/// voice mode, listening. Off by default; enabling it needs the "Display
/// over other apps" permission and shows a permanent notification.
class FloatingBubble with WidgetsBindingObserver {
  FloatingBubble({
    MethodChannel? channel,
    bool? supported,
    Future<Map<String, Object>?> Function()? frames,
  })  : _channel = channel ?? const MethodChannel('raphael/bubble'),
        _makeFrames = frames ?? BubbleFrames.ensure,
        isSupported = supported ??
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  static const _kEnabled = 'bubble.enabled';
  static const _kWander = 'bubble.wander';

  final MethodChannel _channel;

  /// Renders the living avatar frames the orb plays (once, then cached).
  final Future<Map<String, Object>?> Function() _makeFrames;
  Map<String, Object>? _frames;
  bool _background = false;
  Future<void>? _framing;

  Future<void> _prepareFrames() => _framing ??= () async {
        _frames = await _makeFrames();
        // Already in the background: switch the orb to the avatar now.
        if (_frames != null && enabled.value && _background) await _send('show');
      }();
  final bool isSupported;

  /// User setting (persisted).
  final ValueNotifier<bool> enabled = ValueNotifier(false);

  /// The orb drifts slowly to random spots instead of resting at an edge.
  final ValueNotifier<bool> wander = ValueNotifier(true);

  Future<void> setWander(bool on) async {
    wander.value = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kWander, on);
  }

  /// True while waiting for the user to grant the overlay permission.
  bool _awaitingPermission = false;

  final _openVoice = StreamController<void>.broadcast();
  final _pressStart = StreamController<void>.broadcast();
  final _pressEnd = StreamController<void>.broadcast();

  /// The orb is held (talk) / let go (done talking).
  Stream<void> get pressStarts => _pressStart.stream;
  Stream<void> get pressEnds => _pressEnd.stream;

  /// Shows a bubble turn on the orb: [phase] is listening, thinking,
  /// speaking, idle, error, done (then [linger] before the caption hides)
  /// or open (bring RAPHAEL forward).
  Future<void> sendState(String phase, String text, {Duration? linger}) async {
    try {
      await _channel.invokeMethod<Object?>('bubbleState', {
        'phase': phase,
        'text': text,
        if (linger != null) 'linger': linger.inMilliseconds,
      });
    } catch (_) {}
  }

  /// Fires when the bubble asks to open voice mode.
  Stream<void> get openVoiceRequests => _openVoice.stream;

  Future<void> init() async {
    if (!isSupported) return;
    final prefs = await SharedPreferences.getInstance();
    enabled.value = prefs.getBool(_kEnabled) ?? false;
    wander.value = prefs.getBool(_kWander) ?? true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'openVoice':
          _openVoice.add(null);
        case 'press':
          _pressStart.add(null);
        case 'release':
          _pressEnd.add(null);
      }
    });
    WidgetsBinding.instance.addObserver(this);
    try {
      if (await _channel.invokeMethod<bool>('takePendingOpenVoice') ?? false) {
        _openVoice.add(null);
      }
      // A permission revoked in system settings turns the setting off.
      if (enabled.value && !await _canDraw()) await _save(false);
      if (enabled.value) {
        await _send('hide'); // app is on screen
        unawaited(_prepareFrames());
      }
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }

  /// Turns the bubble on or off. Returns false when the overlay permission
  /// is missing: the system settings page is opened, and the bubble turns
  /// on automatically if the user grants it and returns.
  Future<bool> setEnabled(bool on) async {
    if (!isSupported) return false;
    if (!on) {
      _awaitingPermission = false;
      await _save(false);
      await _send('stop');
      return true;
    }
    if (!await _canDraw()) {
      _awaitingPermission = true;
      await _send('requestPermission');
      return false;
    }
    await _save(true);
    await _send('hide');
    unawaited(_prepareFrames());
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _background = false;
        unawaited(_onResume());
      case AppLifecycleState.paused:
        _background = true;
        if (enabled.value) unawaited(_send('show'));
      default:
        break;
    }
  }

  Future<void> _onResume() async {
    try {
      if (await _channel.invokeMethod<bool>('takePendingOpenVoice') ?? false) {
        _openVoice.add(null);
      }
    } catch (_) {}
    if (_awaitingPermission) {
      _awaitingPermission = false;
      if (await _canDraw()) await _save(true);
    }
    if (enabled.value) {
      if (await _canDraw()) {
        await _send('hide');
      } else {
        await _save(false);
      }
    }
  }

  Future<bool> _canDraw() async {
    try {
      return await _channel.invokeMethod<bool>('canDraw') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _send(String method) async {
    try {
      await _channel.invokeMethod<Object?>(
        method,
        method == 'show' || method == 'hide' ? {'wander': wander.value, ...?_frames} : null,
      );
    } catch (_) {
      // Native side unavailable (tests): nothing to show.
    }
  }

  Future<void> _save(bool on) async {
    enabled.value = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, on);
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_openVoice.close());
    unawaited(_pressStart.close());
    unawaited(_pressEnd.close());
    enabled.dispose();
    wander.dispose();
  }
}
