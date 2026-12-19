import 'package:shared_preferences/shared_preferences.dart';

/// What Play (and Continue Watching and next episode) does once a title's
/// sources are known.
enum SourceStartMode {
  /// Start the best source automatically: a pinned direct or cloud source,
  /// a direct HTTP source, or a Free P2P torrent that a live check confirmed
  /// is delivering video right now. When no torrent is confirmed, the
  /// source list opens with the check results instead of guessing.
  autoPlayBest,

  /// Always open the source list, with the healthiest sources ranked first.
  chooseFromList,
}

/// The product a start mode belongs to. Each keeps its own choice and its
/// own default.
enum SourceStartSurface {
  /// Windows and macOS (and iOS, which shares their source flow).
  desktop,
  androidMobile,
  androidTv,
}

class SourceStartPreferencesService {
  SourceStartPreferencesService._();

  static const desktopKey = 'orvix_source_start_mode_desktop_v1';
  static const androidMobileKey = 'orvix_source_start_mode_android_mobile_v1';
  static const androidTvKey = 'orvix_source_start_mode_android_tv_v1';

  static String keyFor(SourceStartSurface surface) => switch (surface) {
        SourceStartSurface.desktop => desktopKey,
        SourceStartSurface.androidMobile => androidMobileKey,
        SourceStartSurface.androidTv => androidTvKey,
      };

  static SourceStartSurface surfaceFor({
    required bool androidPlayback,
    required bool androidTv,
  }) {
    if (androidTv) return SourceStartSurface.androidTv;
    if (androidPlayback) return SourceStartSurface.androidMobile;
    return SourceStartSurface.desktop;
  }

  /// What each product did before the choice existed, so nobody's Play
  /// changes until they pick: desktop auto-plays a live-confirmed best
  /// source; Android Mobile and Android TV open the source list.
  static SourceStartMode defaultFor(SourceStartSurface surface) =>
      surface == SourceStartSurface.desktop
          ? SourceStartMode.autoPlayBest
          : SourceStartMode.chooseFromList;

  static Future<SourceStartMode> get(SourceStartSurface surface) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(keyFor(surface));
    for (final value in SourceStartMode.values) {
      if (value.name == raw) return value;
    }
    return defaultFor(surface);
  }

  static Future<void> set(
    SourceStartSurface surface,
    SourceStartMode mode,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyFor(surface), mode.name);
  }
}
