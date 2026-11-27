import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../core/power_mode.dart';

import 'avatar_state.dart';
import 'rafael_avatar_painter.dart';

export 'avatar_state.dart';

/// RAPHAEL's circular holographic avatar.
///
/// Drawn with a single [CustomPainter] driven by one [Ticker]. Rotation,
/// colour and effect intensity morph smoothly when [state] changes.
/// The ticker is muted automatically when the widget is off-screen
/// (e.g. inactive tab) via [TickerMode], saving battery. Calm states are
/// painted at 30 fps (audio-driven states at full rate) and everything at
/// 20 fps while the device is in battery saver mode.
class RafaelAvatar extends StatefulWidget {
  const RafaelAvatar({
    super.key,
    this.state = AvatarState.idle,
    this.size,
    this.audioLevel,
    this.animate = true,
  });

  final AvatarState state;

  /// Fixed diameter. When null the avatar fills the largest square that fits.
  final double? size;

  /// Real audio amplitude (0..1) for the speaking/listening visuals.
  /// Null = procedural motion (visual only).
  final double? audioLevel;

  /// Set false for static renders (e.g. small logo).
  final bool animate;

  @override
  State<RafaelAvatar> createState() => _RafaelAvatarState();
}

class _RafaelAvatarState extends State<RafaelAvatar>
    with SingleTickerProviderStateMixin {
  static const _transitionSeconds = 0.7;
  static final _particles = AvatarParticle.generate(64);

  late final AvatarClock _clock = AvatarClock(widget.state.visuals)
    ..audioLevel = widget.audioLevel;
  final _geometry = AvatarGeometry();
  Ticker? _ticker;
  Duration _last = Duration.zero;

  late AvatarVisuals _from = widget.state.visuals;
  late AvatarVisuals _to = widget.state.visuals;
  double _transitionStart = -_transitionSeconds;
  double _timeScale = 1;
  double _sincePaint = 0;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _ticker = createTicker(_onTick)..start();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Respect the OS "reduce motion" accessibility setting.
    _timeScale = MediaQuery.maybeDisableAnimationsOf(context) ?? false ? 0.25 : 1;
  }

  @override
  void didUpdateWidget(RafaelAvatar old) {
    super.didUpdateWidget(old);
    _clock.audioLevel = widget.audioLevel;
    if (old.state != widget.state) {
      _from = _clock.visuals;
      _to = widget.state.visuals;
      _transitionStart = _clock.time;
      if (_ticker == null) {
        _clock
          ..visuals = _to
          ..tick();
      }
    }
    if (widget.animate && _ticker == null) {
      _ticker = createTicker(_onTick)..start();
    } else if (!widget.animate && _ticker != null) {
      _ticker!.dispose();
      _ticker = null;
    }
  }

  void _onTick(Duration elapsed) {
    var dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (dt < 0 || dt > 0.1) dt = 1 / 60; // resume after pause/mute
    _sincePaint += dt;
    dt *= _timeScale;

    final c = _clock;
    c.time += dt;
    final p = ((c.time - _transitionStart) / _transitionSeconds).clamp(0.0, 1.0);
    c.visuals = p >= 1
        ? _to
        : AvatarVisuals.lerp(_from, _to, Curves.easeOutCubic.transform(p));
    c.rotation += dt * c.visuals.rotationSpeed;
    c.particlePhase += dt * c.visuals.particleSpeed;
    // Motion advances every frame; repaints are rationed to save battery.
    if (_sincePaint + 0.002 < _paintInterval) return;
    _sincePaint = 0;
    c.tick();
  }

  double get _paintInterval {
    if (PowerMode.lowPower.value) return 1 / 20;
    return switch (widget.state) {
      AvatarState.speaking || AvatarState.listening => 0,
      _ => 1 / 30,
    };
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final painter = RepaintBoundary(
      child: CustomPaint(
        painter: RafaelAvatarPainter(
          clock: _clock,
          geometry: _geometry,
          particles: _particles,
        ),
      ),
    );

    final Widget sized = widget.size != null
        ? SizedBox.square(dimension: widget.size, child: painter)
        : LayoutBuilder(
            builder: (context, c) {
              final d = c.biggest.shortestSide;
              return Center(
                child: SizedBox.square(
                  dimension: d.isFinite ? d : 300,
                  child: painter,
                ),
              );
            },
          );

    return Semantics(
      label: 'RAPHAEL avatar, ${widget.state.label}',
      image: true,
      child: sized,
    );
  }
}
