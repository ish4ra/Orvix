import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the display on while the user watches something that is not a
/// playing video yet. A playing one does this by itself.
///
/// Android only (OrvixExoPlayer.kt); elsewhere it does nothing.
class ScreenAwakeService {
  ScreenAwakeService._();

  static const _channel = MethodChannel('orvix/exo_player');

  static Future<void> hold(bool on) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('holdScreenOn', {'on': on});
    } catch (_) {
      // The screen may turn off; nothing else depends on it.
    }
  }
}
