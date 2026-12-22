// The Windows and macOS interface on the test host, and a check of what a
// rendered frame paints: neutral blacks and greys, one lime accent, low
// corners, hairlines on panels only, and no outline on a control except the
// keyboard focus ring.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/app.dart';
import 'package:orvix/desktop/desktop_style.dart';
import 'package:orvix/services/platform_profile.dart';

/// Runs a test as the Windows app and as the macOS app: with each platform's
/// interface, control density, fonts and scrolling.
class DesktopVariant extends TestVariant<TargetPlatform> {
  const DesktopVariant([
    this.values = const {TargetPlatform.windows, TargetPlatform.macOS},
  ]);

  @override
  final Set<TargetPlatform> values;

  @override
  String describeValue(TargetPlatform value) => value.name;

  @override
  Future<TargetPlatform?> setUp(TargetPlatform value) async {
    final previous = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = value;
    PlatformProfile.debugDesktopOverride = value;
    return previous;
  }

  @override
  Future<void> tearDown(TargetPlatform value, TargetPlatform? memento) async {
    debugDefaultTargetPlatformOverride = memento;
    PlatformProfile.debugDesktopOverride = null;
  }
}

const windowsOnly = DesktopVariant({TargetPlatform.windows});
const macOnly = DesktopVariant({TargetPlatform.macOS});

/// Whether the tests run on Flutter 3.32, which builds only the iOS 12 app.
/// That version drops the theme of icon buttons inside a ListTile and lets
/// hidden pages take the focus. The desktop apps never use it.
final bool legacyFlutter =
    (FlutterVersion.version ?? '').startsWith('3.32.');

bool _fontsLoaded = false;

/// Gives the system fonts of Windows and macOS, which the host lacks, the
/// real glyphs of the SDK's Roboto. Without it every letter is a wide square.
Future<void> loadDesktopFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final fonts = Directory('$root/bin/cache/artifacts/material_fonts');
  if (!fonts.existsSync()) return;
  final files = [
    for (final file in fonts.listSync().whereType<File>())
      if (RegExp(r'Roboto-(Regular|Medium|Bold|Black)\.ttf$')
          .hasMatch(file.path))
        file,
  ];
  for (final family in const [
    'Roboto',
    'Segoe UI',
    '.AppleSystemUIFont',
    'CupertinoSystemDisplay',
    'CupertinoSystemText',
  ]) {
    final loader = FontLoader(family);
    for (final file in files) {
      loader
          .addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await loader.load();
  }
}

/// [home] under the desktop theme, put in place the way the app does it.
Widget desktopApp(Widget home, {double textScale = 1}) => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: Theme(data: orvixDesktopTheme(), child: child!),
      ),
      home: home,
    );

void setWindow(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Settings' switch rows raise Flutter's debug-only ListTile ink notice on
/// develop. Tolerates that notice and nothing else: an overflow or any other
/// error still fails the test.
void tolerateInkNotice() {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (!details.exceptionAsString().contains('ListTile background color')) {
      previous?.call(details);
    }
  };
  addTearDown(() => FlutterError.onError = previous);
}

Future<void> settle(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

/// Removes the page, which stops its timers.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 6));
}

/// Something painted: its fills, corners and outline.
class Surface {
  Surface(
    this.widget,
    this.size, {
    this.fills = const [],
    this.radius = 0,
    this.side = BorderSide.none,
    this.circle = false,
  });

  final Widget widget;
  final Size size;
  final List<Color> fills;
  final double radius;
  final BorderSide side;
  final bool circle;

  bool get outlined =>
      side.style != BorderStyle.none && side.width > 0 && side.color.a > .02;

  bool get focusRing => outlined && side.color == DesktopColors.primary;

  /// Fully rounded ends on something the size of a button.
  bool get pill =>
      !circle &&
      size.height >= 28 &&
      size.width > size.height * 1.2 &&
      radius * 2 >= size.height - 1;

  bool get lime =>
      fills.contains(DesktopColors.primary) ||
      fills.contains(DesktopColors.primaryHover);

  @override
  String toString() => '${widget.runtimeType}(${widget.key ?? ''}) $size '
      'fills $fills radius $radius side $side';
}

double _corner(BorderRadiusGeometry? radius) =>
    radius?.resolve(TextDirection.ltr).topLeft.x ?? 0;

double _shapeRadius(ShapeBorder shape, Size size) => switch (shape) {
      RoundedRectangleBorder(:final borderRadius) => _corner(borderRadius),
      StadiumBorder() => size.height / 2,
      _ => 0,
    };

Surface? surfaceOf(Element element) {
  final render = element.renderObject;
  if (render is! RenderBox || !render.hasSize) return null;
  final widget = element.widget;
  if (widget is ColoredBox) {
    return Surface(widget, render.size, fills: [widget.color]);
  }
  if (widget is DecoratedBox || widget is Ink) {
    final decoration = widget is Ink
        ? widget.decoration
        : (widget as DecoratedBox).decoration;
    if (decoration is ShapeDecoration) {
      final shape = decoration.shape;
      return Surface(
        widget,
        render.size,
        fills: [if (decoration.color != null) decoration.color!],
        radius: _shapeRadius(shape, render.size),
        side: shape is OutlinedBorder ? shape.side : BorderSide.none,
        circle: shape is CircleBorder,
      );
    }
    if (decoration is! BoxDecoration) return null;
    final border = decoration.border;
    return Surface(
      widget,
      render.size,
      fills: [
        if (decoration.color != null) decoration.color!,
        ...?decoration.gradient?.colors,
      ],
      radius: _corner(decoration.borderRadius),
      side: border is Border ? border.top : BorderSide.none,
      circle: decoration.shape == BoxShape.circle,
    );
  }
  if (widget is Material) {
    final shape = widget.shape;
    return Surface(
      widget,
      render.size,
      fills: [
        if (widget.type != MaterialType.transparency)
          widget.color ?? Theme.of(element).canvasColor,
      ],
      radius: shape == null
          ? _corner(widget.borderRadius)
          : _shapeRadius(shape, render.size),
      side: shape is OutlinedBorder ? shape.side : BorderSide.none,
      circle: shape is CircleBorder,
    );
  }
  return null;
}

/// The painted box of a stock control. A button paints its material and a
/// chip the ink on top of that.
Surface controlSurface(Element control) {
  Surface? material, ink;
  void visit(Element element) {
    if (element.widget is Material) material ??= surfaceOf(element);
    if (element.widget is Ink) ink ??= surfaceOf(element);
    if (ink == null) element.visitChildren(visit);
  }

  control.visitChildren(visit);
  return ink ?? material!;
}

/// A dark colour with a hue of its own: what reads as faded grey-green
/// instead of black.
bool isTintedDark(Color color) {
  if (color.a < .05) return false;
  final high = math.max(color.r, math.max(color.g, color.b));
  final low = math.min(color.r, math.min(color.g, color.b));
  return high < .4 && high - low > .012;
}

double contrast(Color text, Color fill) {
  final a = Color.alphaBlend(text, fill).computeLuminance();
  final b = fill.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}

/// The hairlines around panels, fields and dialogs.
const _hairlines = [DesktopColors.border, DesktopColors.controlHover];

/// Checks everything the page has built. [where] names it in failures.
void expectDesktopLook(WidgetTester tester, String where) {
  final surfaces = <Surface>[];
  final rings = <Rect>{};
  final limes = <Element>[];
  final controls = <Element>[];
  for (final element in tester.allElements) {
    final surface = surfaceOf(element);
    if (surface != null) {
      surfaces.add(surface);
      if (surface.focusRing) {
        final box = element.renderObject! as RenderBox;
        rings.add(box.localToGlobal(Offset.zero) & box.size);
      }
      if (surface.lime && surface.size.height >= 20) limes.add(element);
    }
    if (element.widget is ButtonStyleButton || element.widget is RawChip) {
      controls.add(element);
    }
  }
  expect(surfaces, isNotEmpty, reason: where);
  expect(
    surfaces.where((s) => s.fills.any(isTintedDark)),
    isEmpty,
    reason: '$where: dark surfaces must be neutral',
  );
  expect(
    surfaces.where((s) => s.pill && s.fills.any((c) => c.a > .02)),
    isEmpty,
    reason: '$where: no pill-shaped controls',
  );
  expect(
    surfaces.where((s) =>
        s.outlined && !s.focusRing && !_hairlines.contains(s.side.color)),
    isEmpty,
    reason: '$where: outlines are neutral hairlines or the focus ring',
  );
  expect(
    controls
        .map(controlSurface)
        .where((s) => s.outlined && !s.focusRing || s.radius > 10 || s.circle),
    isEmpty,
    reason: '$where: buttons and chips are filled, low-cornered and have '
        'no outline',
  );
  expect(rings.length, lessThanOrEqualTo(1),
      reason: '$where: one control has focus');

  for (final lime in limes) {
    void content(Element element) {
      final widget = element.widget;
      final color = widget is RichText ? widget.text.style?.color : null;
      if (color != null && color.a > .02) {
        expect(contrast(color, DesktopColors.primary), greaterThan(4.5),
            reason: '$where: "${(widget as RichText).text.toPlainText()}" '
                'is hard to read on lime');
      }
      element.visitChildren(content);
    }

    lime.visitChildren(content);
  }
}
