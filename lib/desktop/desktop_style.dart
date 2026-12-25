import 'package:flutter/widgets.dart';

import '../services/platform_profile.dart';

/// Desktop design tokens, shared by the Windows and macOS apps.
///
/// The canvas is true black. Surfaces above it are neutral greys with no hue
/// of their own, and there is one accent, the Orvix lime.
abstract final class DesktopColors {
  static const primary = Color(0xFFB9FF45);

  /// A lime button under the pointer.
  static const primaryHover = Color(0xFFCBFF75);

  /// Text and icons on a lime fill.
  static const onPrimary = Color(0xFF000000);

  static const background = Color(0xFF000000);

  /// Panels on a page.
  static const surface = Color(0xFF0A0A0A);

  /// Rows and fields inside a panel, dialogs and menus.
  static const card = Color(0xFF121212);

  /// Buttons, chips and selected entries.
  static const control = Color(0xFF1C1C1C);
  static const controlHover = Color(0xFF2A2A2A);

  /// The hairline around a panel. Buttons and chips have no outline.
  static const border = Color(0xFF1F1F1F);

  static const text = Color(0xFFF7F7F7);
  static const textMuted = Color(0xFFB3B3B3);
  static const textDim = Color(0xFF808080);
  static const danger = Color(0xFFFF6B5E);
  static const placeholder = Color(0xFF141414);
}

abstract final class DesktopMetrics {
  /// Hover and focus animations.
  static const hoverDuration = Duration(milliseconds: 130);

  static const sidebarWidth = 216.0;
  static const sidebarCompactWidth = 84.0;

  /// Side padding of Home, whose artwork runs to the edge.
  static const pageHorizontal = 48.0;

  /// Side padding of Details. The page has no sidebar, so its content starts
  /// to the right of the Back button, which stays put while the page scrolls.
  static const detailsHorizontal = 88.0;

  static const panelRadius = 14.0;

  /// Corners of posters and episode cards.
  static const radius = 12.0;

  /// Corners of buttons, tabs, fields and sidebar entries.
  static const controlRadius = 10.0;

  /// Corners of small labels such as badges.
  static const badgeRadius = 5.0;

  /// Height of the buttons under a title in a page header.
  static const heroButtonHeight = 46.0;

  /// The keyboard focus ring and the black gap inside it.
  static const focusWidth = 2.0;
  static const focusGap = 2.0;
}

abstract final class DesktopText {
  static const display = TextStyle(
    fontSize: 48,
    height: 1.04,
    fontWeight: FontWeight.w700,
    letterSpacing: -1.4,
    color: DesktopColors.text,
  );
  static const section = TextStyle(
    fontSize: 20,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: -.3,
    color: DesktopColors.text,
  );
  static const body = TextStyle(
    fontSize: 15,
    height: 1.5,
    color: Color(0xFFD2D2D2),
  );
  static const label = TextStyle(
    fontSize: 14,
    height: 1.2,
    fontWeight: FontWeight.w600,
    color: DesktopColors.text,
  );
  static const caption = TextStyle(
    fontSize: 12.5,
    height: 1.25,
    fontWeight: FontWeight.w500,
    color: DesktopColors.textMuted,
  );
}

/// Fades that run artwork into the black canvas, eased so they show no edge.
abstract final class DesktopScrims {
  /// Left to right: black behind the text, clear over the picture.
  static const side = LinearGradient(
    colors: [
      Color(0xFF000000),
      Color(0xE6000000),
      Color(0xA3000000),
      Color(0x42000000),
      Color(0x00000000),
    ],
    stops: [0, .18, .4, .62, .86],
  );

  /// Top to bottom: clear, then black where the content below starts.
  static const bottom = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x00000000),
      Color(0x1F000000),
      Color(0x85000000),
      Color(0xE0000000),
      Color(0xFF000000),
    ],
    stops: [0, .42, .72, .89, 1],
  );

  /// Behind a caption at the foot of a card.
  static const caption = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x00000000),
      Color(0x0F000000),
      Color(0x8F000000),
      Color(0xEB000000),
    ],
    stops: [0, .38, .7, 1],
  );
}

abstract final class DesktopStyle {
  /// A panel on a page.
  static final panel = BoxDecoration(
    color: DesktopColors.surface,
    borderRadius: BorderRadius.circular(DesktopMetrics.panelRadius),
    border: Border.all(color: DesktopColors.border),
  );

  /// A row or tile inside a panel or on the page.
  static final row = BoxDecoration(
    color: DesktopColors.card,
    borderRadius: BorderRadius.circular(DesktopMetrics.controlRadius),
  );

  /// A small label such as BETA or a quality.
  static final badge = BoxDecoration(
    color: DesktopColors.control,
    borderRadius: BorderRadius.circular(DesktopMetrics.badgeRadius),
  );

  /// The lime ring around a control with keyboard focus. It is drawn around
  /// the control, never added to its size, so nothing moves.
  static BoxDecoration focusRing(
    bool focused, {
    double radius = DesktopMetrics.radius,
    double gap = DesktopMetrics.focusGap,
  }) =>
      BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.fromBorderSide(
          focusSide.copyWith(
            color: focused ? DesktopColors.primary : const Color(0x00B9FF45),
            strokeAlign: _alignFor(gap),
          ),
        ),
      );

  /// The same ring as a button border.
  static final focusSide = BorderSide(
    color: DesktopColors.primary,
    width: DesktopMetrics.focusWidth,
    strokeAlign: _alignFor(DesktopMetrics.focusGap),
  );

  /// Places a stroke outside its box with [gap] between the two.
  static double _alignFor(double gap) =>
      1 + 2 * gap / DesktopMetrics.focusWidth;
}

/// Picks [desktop] on Windows and macOS, and [other] on the phones, tablets
/// and iPads that share the same page.
T desktopOr<T>(T desktop, T other) =>
    PlatformProfile.isDesktop ? desktop : other;

/// Weights of headings and labels on the shared pages. Segoe UI has nothing
/// between bold and black, so on desktop they step down to bold and semibold.
FontWeight get headingWeight => desktopOr(FontWeight.w700, FontWeight.w900);
FontWeight get labelWeight => desktopOr(FontWeight.w600, FontWeight.w800);

/// Icon colour of a filter chip. A chosen desktop chip is lime, so its icon
/// turns black; elsewhere the chip's own colours apply.
Color? chipIconColor({required bool selected}) => PlatformProfile.isDesktop
    ? (selected ? DesktopColors.onPrimary : DesktopColors.textMuted)
    : null;
