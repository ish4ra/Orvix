import 'package:flutter/material.dart';

/// Android TV design tokens, tuned for OLED and Mini-LED panels.
///
/// The canvas is true black, so local dimming can switch the backlight off.
/// Surfaces above it are neutral greys with no hue of their own, and there is
/// one accent, the Orvix lime, always drawn at full strength.
///
/// Android TV usually reports a 960x540 logical screen (1080p at 2x), so sizes
/// here are logical pixels for that canvas.
abstract final class TvColors {
  static const primary = Color(0xFFADFF00);

  /// Text and icons on a lime fill.
  static const onPrimary = Color(0xFF000000);

  static const background = Color(0xFF000000);
  static const canvas = Color(0xFF000000);

  /// Panels and dialogs.
  static const surface = Color(0xFF0A0A0A);

  /// Controls, tiles and rows at rest.
  static const card = Color(0xFF121212);

  /// Buttons at rest, selected tabs and badges.
  static const cardRaised = Color(0xFF1E1E1E);

  /// A focused tile or card, inside its lime ring.
  static const cardFocused = Color(0xFF1E1E1E);

  /// Hairlines between areas. Controls have no outline at rest.
  static const border = Color(0xFF1F1F1F);
  static const borderStrong = Color(0xFF333333);

  static const text = Color(0xFFF7F7F7);
  static const textMuted = Color(0xFFB3B3B3);
  static const textDim = Color(0xFF808080);
  static const danger = Color(0xFFFF6B5E);
  static const placeholder = Color(0xFF141414);
}

abstract final class TvMetrics {
  /// Focus animations: quick enough to keep up with a held DPAD key.
  static const focusDuration = Duration(milliseconds: 130);
  static const navCollapsedWidth = 80.0;
  static const navExpandedWidth = 216.0;

  /// Content padding. Together with the navigation width this keeps every
  /// control inside the 5% overscan-safe area.
  static const pageHorizontal = 36.0;
  static const pageTop = 28.0;
  static const pageBottom = 32.0;

  /// Corners of cards, tiles and panels.
  static const radius = 10.0;

  /// Corners of buttons, tabs, fields and navigation entries.
  static const controlRadius = 8.0;

  /// Corners of small labels such as badges.
  static const badgeRadius = 4.0;

  /// The focus ring around cards, tiles and fields.
  static const focusBorder = 2.0;

  /// Height of the main buttons, and of everything else that is pressed:
  /// tabs, chips, icon buttons, dialog buttons, player tools.
  ///
  /// Slim on purpose, in the proportions tvOS and Google TV use on this
  /// canvas (33 to 40 points). A remote steps from control to control, so a
  /// control has to stand out, not to be a big target: the lime fill does
  /// that, and the page keeps its room for artwork and content.
  static const buttonHeight = 40.0;
  static const controlHeight = 36.0;

  /// Icons next to a [TvText.button] and a [TvText.control] label.
  static const buttonIcon = 20.0;
  static const controlIcon = 18.0;

  /// Focus growth of buttons and tabs, and of wide tiles and rows.
  static const focusScale = 1.04;
  static const wideFocusScale = 1.008;

  /// Extra space kept around a focused control when it is scrolled into view.
  static const revealMargin = 48.0;
}

abstract final class TvText {
  static const display = TextStyle(
    fontSize: 36,
    height: 1.06,
    fontWeight: FontWeight.w700,
    letterSpacing: -.9,
    color: TvColors.text,
  );
  static const title = TextStyle(
    fontSize: 25,
    height: 1.15,
    fontWeight: FontWeight.w700,
    letterSpacing: -.5,
    color: TvColors.text,
  );
  static const section = TextStyle(
    fontSize: 17,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: -.2,
    color: TvColors.text,
  );
  static const body = TextStyle(
    fontSize: 15,
    height: 1.45,
    color: TvColors.textMuted,
  );
  static const label = TextStyle(
    fontSize: 15,
    height: 1.2,
    fontWeight: FontWeight.w600,
  );

  /// The label of a main button, and of the smaller controls. Semibold: the
  /// heavier weights fill in on a TV panel and look coarse at this size.
  static const button = TextStyle(
    fontSize: 15,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: .1,
  );
  static const control = TextStyle(
    fontSize: 14,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: .1,
  );

  /// The smallest text on a TV.
  static const caption = TextStyle(
    fontSize: 13,
    height: 1.25,
    fontWeight: FontWeight.w500,
    color: TvColors.textMuted,
  );
}

/// Fades that run artwork into the black canvas. The stops are eased, so the
/// fade shows no edge or band on a TV panel.
abstract final class TvScrims {
  /// Left to right: black behind the text, clear over the picture.
  static const side = LinearGradient(
    colors: [
      Color(0xFF000000),
      Color(0xE0000000),
      Color(0x99000000),
      Color(0x3D000000),
      Color(0x00000000),
    ],
    stops: [0, .2, .46, .74, 1],
  );

  /// Top to bottom: clear, then black where the content below starts.
  static const bottom = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x00000000),
      Color(0x24000000),
      Color(0x8C000000),
      Color(0xE0000000),
      Color(0xFF000000),
    ],
    stops: [0, .4, .7, .87, 1],
  );
}

/// The soft shadow under a focused button. Always black, so it lifts the
/// button off artwork and disappears on the black canvas; never a glow.
const tvLift = <BoxShadow>[
  BoxShadow(color: Color(0x80000000), blurRadius: 14, offset: Offset(0, 5)),
];

/// The lime ring drawn over a focused card. It is painted on top of the card,
/// never added to its size, so nothing around it moves.
BoxDecoration tvFocusRing(bool focused, {double radius = TvMetrics.radius}) =>
    BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: focused ? TvColors.primary : Colors.transparent,
        width: TvMetrics.focusBorder,
        strokeAlign: BorderSide.strokeAlignInside,
      ),
    );

/// A rounded field edge whose label sits inside the field, above the text,
/// instead of cutting a notch into the outline.
class TvFieldBorder extends OutlineInputBorder {
  const TvFieldBorder({
    super.borderSide = BorderSide.none,
    super.borderRadius = const BorderRadius.all(
      Radius.circular(TvMetrics.controlRadius),
    ),
  });

  @override
  bool get isOutline => false;

  @override
  TvFieldBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) =>
      TvFieldBorder(
        borderSide: borderSide ?? this.borderSide,
        borderRadius: borderRadius ?? this.borderRadius,
      );

  @override
  TvFieldBorder scale(double t) => TvFieldBorder(
        borderSide: borderSide.scale(t),
        borderRadius: borderRadius * t,
      );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is TvFieldBorder
      ? TvFieldBorder(
          borderSide: BorderSide.lerp(a.borderSide, borderSide, t),
          borderRadius: BorderRadius.lerp(a.borderRadius, borderRadius, t)!,
        )
      : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b is TvFieldBorder
      ? TvFieldBorder(
          borderSide: BorderSide.lerp(borderSide, b.borderSide, t),
          borderRadius: BorderRadius.lerp(borderRadius, b.borderRadius, t)!,
        )
      : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) =>
      super.paint(canvas, rect, textDirection: textDirection);
}

/// The Material theme of the Android TV app.
///
/// Every surface role is set by hand. Roles derived from a lime seed colour
/// are green-tinted greys, and Material 3 mixes a surface tint into raised
/// surfaces; both lift black to a faded grey-green on a TV panel. Stock
/// Material controls (dialog buttons, player controls, menus) follow the same
/// rule as the TV controls: a dark fill at rest, solid lime with black content
/// under focus, low corners and no outline.
ThemeData orvixTvTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: TvColors.primary,
    onPrimary: TvColors.onPrimary,
    primaryContainer: TvColors.cardRaised,
    onPrimaryContainer: TvColors.primary,
    secondary: TvColors.primary,
    onSecondary: TvColors.onPrimary,
    secondaryContainer: TvColors.cardRaised,
    onSecondaryContainer: TvColors.text,
    tertiary: TvColors.text,
    onTertiary: TvColors.onPrimary,
    tertiaryContainer: TvColors.cardRaised,
    onTertiaryContainer: TvColors.text,
    error: TvColors.danger,
    onError: TvColors.onPrimary,
    errorContainer: TvColors.cardRaised,
    onErrorContainer: TvColors.danger,
    surface: TvColors.background,
    onSurface: TvColors.text,
    onSurfaceVariant: TvColors.textMuted,
    surfaceDim: TvColors.background,
    surfaceBright: TvColors.cardRaised,
    surfaceContainerLowest: TvColors.background,
    surfaceContainerLow: TvColors.surface,
    surfaceContainer: TvColors.surface,
    surfaceContainerHigh: TvColors.card,
    surfaceContainerHighest: TvColors.cardRaised,
    surfaceTint: Colors.transparent,
    outline: TvColors.borderStrong,
    outlineVariant: TvColors.border,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: TvColors.text,
    onInverseSurface: TvColors.onPrimary,
    inversePrimary: TvColors.onPrimary,
  );
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
  );
  final panelShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(TvMetrics.radius + 4),
  );

  // Material swaps in a component's text style whole instead of merging it, so
  // each one starts from the theme's own style to keep the app font.
  final face = ThemeData(colorScheme: scheme).textTheme.bodyMedium!;

  bool focused(Set<WidgetState> states) =>
      states.contains(WidgetState.focused) ||
      states.contains(WidgetState.pressed);

  /// [rest] at rest, [disabled] when disabled, [onFocus] under focus.
  WidgetStateProperty<Color?> byFocus(
    Color? rest, {
    required Color onFocus,
    Color? disabled,
  }) =>
      WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return disabled;
        return focused(states) ? onFocus : rest;
      });

  ButtonStyle buttonStyle({Color? fill, Color? content}) => ButtonStyle(
        backgroundColor: byFocus(
          fill,
          onFocus: TvColors.primary,
          disabled: fill == null || fill == Colors.transparent
              ? fill
              : TvColors.card,
        ),
        foregroundColor: byFocus(
          content,
          onFocus: TvColors.onPrimary,
          disabled: TvColors.textDim,
        ),
        iconColor: byFocus(
          content,
          onFocus: TvColors.onPrimary,
          disabled: TvColors.textDim,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        side: const WidgetStatePropertyAll(BorderSide.none),
        shape: WidgetStatePropertyAll(controlShape),
        minimumSize: const WidgetStatePropertyAll(
          Size(64, TvMetrics.controlHeight),
        ),
        iconSize: const WidgetStatePropertyAll(TvMetrics.controlIcon),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        ),
        // Material adds invisible height around a button for touch.
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: WidgetStatePropertyAll(face.merge(TvText.control)),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: TvColors.background,
    canvasColor: TvColors.background,
    dividerColor: TvColors.border,
    // Neutral, for stock rows: a lime tint over black turns muddy.
    focusColor: const Color(0xFF2E2E2E),
    hoverColor: Colors.transparent,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    cardTheme: CardThemeData(
      color: TvColors.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(TvMetrics.radius),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: TvColors.card,
      surfaceTintColor: Colors.transparent,
      barrierColor: const Color(0xCC000000),
      elevation: 0,
      shape: panelShape,
      titleTextStyle: face.merge(TvText.section).copyWith(fontSize: 19),
      contentTextStyle: face.merge(TvText.body),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: TvColors.card,
      modalBackgroundColor: TvColors.card,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Color(0xCC000000),
      elevation: 0,
      modalElevation: 0,
      dragHandleColor: TvColors.borderStrong,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(TvMetrics.radius + 4)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: TvColors.cardRaised,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(TvMetrics.radius),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: TvColors.cardRaised,
      contentTextStyle: face.merge(TvText.body).copyWith(color: TvColors.text),
      actionTextColor: TvColors.primary,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: controlShape,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: TvColors.cardRaised,
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: face.merge(TvText.caption).copyWith(color: TvColors.text),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: buttonStyle(
        fill: TvColors.cardRaised,
        content: TvColors.primary,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle(fill: TvColors.cardRaised, content: TvColors.text),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: buttonStyle(fill: TvColors.cardRaised, content: TvColors.text),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonStyle(
        fill: Colors.transparent,
        content: TvColors.textMuted,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        // Null at rest: each icon button kind keeps its own resting look.
        backgroundColor: byFocus(null, onFocus: TvColors.primary),
        foregroundColor: byFocus(null, onFocus: TvColors.onPrimary),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        side: const WidgetStatePropertyAll(BorderSide.none),
        shape: WidgetStatePropertyAll(controlShape),
        minimumSize: const WidgetStatePropertyAll(
          Size.square(TvMetrics.controlHeight),
        ),
        iconSize: const WidgetStatePropertyAll(TvMetrics.buttonIcon),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: TvColors.cardRaised,
      selectedColor: TvColors.primary,
      disabledColor: TvColors.card,
      surfaceTintColor: Colors.transparent,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
      ),
      labelStyle: face.merge(TvText.caption).copyWith(color: TvColors.text),
      secondaryLabelStyle:
          face.merge(TvText.caption).copyWith(color: TvColors.onPrimary),
      checkmarkColor: TvColors.onPrimary,
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: TvColors.textMuted,
      textColor: TvColors.text,
      selectedColor: TvColors.primary,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? TvColors.onPrimary
              : TvColors.textMuted),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? TvColors.primary
              : const Color(0xFF2A2A2A)),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: TvColors.primary,
      inactiveTrackColor: Color(0xFF333333),
      thumbColor: TvColors.primary,
      overlayColor: Colors.transparent,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: TvColors.primary,
      linearTrackColor: Color(0xFF333333),
      circularTrackColor: Colors.transparent,
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: TvColors.primary,
      selectionColor: Color(0xFF3A3A3A),
      selectionHandleColor: TvColors.primary,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: TvColors.cardRaised,
      hintStyle: TextStyle(color: TvColors.textDim),
      labelStyle: TextStyle(color: TvColors.textMuted),
      floatingLabelStyle: TextStyle(color: TvColors.textMuted),
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: TvFieldBorder(),
      enabledBorder: TvFieldBorder(),
      focusedBorder: TvFieldBorder(
        borderSide: BorderSide(
          color: TvColors.primary,
          width: TvMetrics.focusBorder,
        ),
      ),
    ),
  );
}
