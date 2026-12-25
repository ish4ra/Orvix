import 'dart:io';

import 'package:flutter/foundation.dart';

class PlatformProfile {
  PlatformProfile._();

  /// Set by the dedicated Android TV build using:
  /// --dart-define=ORVIX_TV=true
  static const bool tvBuild = bool.fromEnvironment('ORVIX_TV');

  /// Lets widget tests render the Android TV interface on the host platform.
  /// Always null in the app.
  @visibleForTesting
  static bool? debugAndroidTvOverride;

  static bool get isAndroidTv =>
      debugAndroidTvOverride ?? (Platform.isAndroid && tvBuild);
  static bool get isAndroidMobile =>
      debugAndroidTvOverride == true ? false : Platform.isAndroid && !tvBuild;

  /// Lets widget tests render the Windows or macOS interface on the host
  /// platform. Always null in the app.
  @visibleForTesting
  static TargetPlatform? debugDesktopOverride;

  /// The Windows and macOS apps, which share one desktop interface. Tablets
  /// are not desktops, however wide their window is.
  static bool get isDesktop => _desktop != null;
  static bool get isWindowsDesktop => _desktop == TargetPlatform.windows;
  static bool get isMacDesktop => _desktop == TargetPlatform.macOS;

  static TargetPlatform? get _desktop {
    if (debugAndroidTvOverride == true) return null;
    if (debugDesktopOverride != null) return debugDesktopOverride;
    return _hostDesktop;
  }

  static final TargetPlatform? _hostDesktop = () {
    var host = Platform.isWindows
        ? TargetPlatform.windows
        : Platform.isMacOS
            ? TargetPlatform.macOS
            : null;
    assert(() {
      // Tests pick the interface with the override, so they give the same
      // result on a PC, a Mac and the Linux CI runner.
      if (Platform.environment.containsKey('FLUTTER_TEST')) host = null;
      return true;
    }());
    return host;
  }();
}
