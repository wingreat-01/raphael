import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether the device asks apps to save power (Android battery saver).
/// Checked at start-up and whenever the app returns to the foreground.
/// Always false where the platform does not report it (web, desktop).
abstract final class PowerMode {
  static const _channel = MethodChannel('raphael/device');

  static final ValueNotifier<bool> lowPower = ValueNotifier(false);

  static Future<void> refresh() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      lowPower.value = await _channel.invokeMethod<bool>('powerSave') ?? false;
    } catch (_) {
      // Not available (tests, older builds): keep full animation.
    }
  }
}
