import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../services/platform_profile.dart';

/// Which of the three separate V2 settings screens this device uses. Each
/// surface has its own widget, so a change to one never moves another.
enum AiSubtitleV2Surface {
  /// Android phones and tablets, and iOS.
  phone,

  /// Windows, macOS and Linux.
  desktop,

  /// The Android TV build.
  tv;

  /// Lets widget tests pick a surface on the host. Always null in the app.
  @visibleForTesting
  static AiSubtitleV2Surface? debugOverride;

  static AiSubtitleV2Surface get current {
    final override = debugOverride;
    if (override != null) return override;
    if (PlatformProfile.isAndroidTv) return AiSubtitleV2Surface.tv;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      return AiSubtitleV2Surface.phone;
    }
    return AiSubtitleV2Surface.desktop;
  }
}
