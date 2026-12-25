// Reads what a rendered Android TV frame paints as surfaces (fills, corners
// and outlines) and checks it against the TV look: neutral blacks and greys,
// one lime accent, low corners, and no outline except the focus ring.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orvix/tv/tv_theme.dart';

class TvSurface {
  TvSurface({
    required this.widget,
    required this.size,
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

  /// Fully rounded ends on something the size of a button.
  bool get pill =>
      !circle &&
      size.height >= 30 &&
      size.width > size.height * 1.2 &&
      radius * 2 >= size.height - 1;

  bool get lime => fills.contains(TvColors.primary);

  @override
  String toString() => '${widget.runtimeType}(${widget.key ?? ''}) $size '
      'fills $fills radius $radius side $side';
}

double _cornerOf(BorderRadiusGeometry? radius) =>
    radius?.resolve(TextDirection.ltr).topLeft.x ?? 0;

TvSurface? _surfaceOf(Element element) {
  final render = element.renderObject;
  if (render is! RenderBox || !render.hasSize) return null;
  final widget = element.widget;
  if (widget is ColoredBox) {
    return TvSurface(widget: widget, size: render.size, fills: [widget.color]);
  }
  if (widget is DecoratedBox) {
    final decoration = widget.decoration;
    if (decoration is! BoxDecoration) return null;
    final border = decoration.border;
    return TvSurface(
      widget: widget,
      size: render.size,
      fills: [
        if (decoration.color != null) decoration.color!,
        ...?decoration.gradient?.colors,
      ],
      radius: _cornerOf(decoration.borderRadius),
      side: border is Border ? border.top : BorderSide.none,
      circle: decoration.shape == BoxShape.circle,
    );
  }
  if (widget is Material) {
    final shape = widget.shape;
    return TvSurface(
      widget: widget,
      size: render.size,
      fills: [
        if (widget.type != MaterialType.transparency)
          widget.color ?? Theme.of(element).canvasColor,
      ],
      radius: shape is RoundedRectangleBorder
          ? _cornerOf(shape.borderRadius)
          : shape is StadiumBorder
              ? render.size.height / 2
              : _cornerOf(widget.borderRadius),
      side: shape is OutlinedBorder ? shape.side : BorderSide.none,
      circle: shape is CircleBorder,
    );
  }
  return null;
}

/// Every surface on screen, in tree order.
List<TvSurface> tvSurfaces(WidgetTester tester) => [
      for (final element in tester.allElements)
        if (_surfaceOf(element) case final surface?) surface,
    ];

/// A dark colour with a hue of its own: what reads as faded grey-green
/// instead of black on a TV panel.
bool isTintedDark(Color color) {
  if (color.a < .05) return false;
  final high = math.max(color.r, math.max(color.g, color.b));
  final low = math.min(color.r, math.min(color.g, color.b));
  return high < .4 && high - low > .012;
}

/// Checks the whole frame. [where] names the screen in failures.
void expectTvLook(WidgetTester tester, String where) {
  final surfaces = tvSurfaces(tester);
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
    surfaces.where((s) => s.outlined && !s.circle).where(
        (s) => s.side.color != TvColors.primary || s.pill),
    isEmpty,
    reason: '$where: the only outline is the lime focus ring',
  );
  expect(
    surfaces.where((s) => s.outlined && !s.circle).length,
    lessThanOrEqualTo(1),
    reason: '$where: never two outlines at once',
  );
  expect(tvSmallText(tester), isEmpty,
      reason: '$where: no text under 13 on a TV');
}

/// Text on screen drawn smaller than 13, before accessibility scaling.
List<String> tvSmallText(WidgetTester tester) {
  final small = <String>[];
  for (final widget in tester.widgetList<RichText>(find.byType(RichText))) {
    void visit(InlineSpan span, double inherited) {
      final size = span.style?.fontSize ?? inherited;
      if (span is TextSpan) {
        final text = span.text?.trim() ?? '';
        if (text.isNotEmpty && size < 13) small.add('$text ($size)');
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, size);
        }
      }
    }

    visit(widget.text, 14);
  }
  return small;
}

double _contrastWithLime(Color text) {
  final shown = Color.alphaBlend(text, TvColors.primary);
  final a = shown.computeLuminance(), b = TvColors.primary.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}

/// The focused control must stand out in full-strength lime: a lime fill with
/// dark content, the lime ring, or (on a timeline) the lime knob.
void expectTvFocusIsLime(WidgetTester tester, String where) {
  final context = FocusManager.instance.primaryFocus?.context;
  expect(context, isNotNull, reason: '$where: something has focus');
  final focused = context! as Element;

  Element? fill;
  Element? mark;
  void check(Element element) {
    final widget = element.widget;
    if (widget is InputDecorator && widget.isFocused) {
      final border = widget.decoration.focusedBorder ??
          Theme.of(element).inputDecorationTheme.focusedBorder;
      if (border?.borderSide.color == TvColors.primary) mark ??= element;
      return;
    }
    final surface = _surfaceOf(element);
    if (surface == null) return;
    if (surface.outlined && surface.side.color == TvColors.primary) {
      mark ??= element;
    } else if (surface.lime && surface.size.height >= 30) {
      fill ??= element;
    } else if (surface.lime && surface.circle && surface.size.height >= 20) {
      mark ??= element;
    }
  }

  void below(Element element) {
    check(element);
    element.visitChildren(below);
  }

  below(focused);
  // The node of a stock control belongs to its ink, inside the painted box.
  var levels = 0;
  focused.visitAncestorElements((ancestor) {
    if (fill != null || mark != null || ++levels > 48) return false;
    check(ancestor);
    return true;
  });
  expect(fill ?? mark, isNotNull,
      reason: '$where: no lime focus on ${focused.widget}');
  if (fill == null) return;

  void content(Element element) {
    final widget = element.widget;
    final color = widget is RichText ? widget.text.style?.color : null;
    if (color != null && color.a > .02) {
      expect(_contrastWithLime(color), greaterThan(4.5),
          reason: '$where: "${(widget as RichText).text.toPlainText()}" '
              'is hard to read on lime');
    }
    element.visitChildren(content);
  }

  fill!.visitChildren(content);
}
