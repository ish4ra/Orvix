import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'desktop_style.dart';

/// The Orvix lockup on desktop: the ring mark and the official wordmark,
/// centred on each other.
class DesktopOrvixBrand extends StatelessWidget {
  const DesktopOrvixBrand({
    super.key,
    required this.markSize,
    this.gap,
    this.showWordmark = true,
  });

  /// Diameter of the ring. The wordmark scales with it.
  final double markSize;

  /// Space between ring and wordmark; follows [markSize] when null.
  final double? gap;
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Orvix',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _OrvixMark(size: markSize),
          if (showWordmark) ...[
            SizedBox(width: gap ?? markSize * .28),
            _OrvixWordmark(xHeight: markSize * .42),
          ],
        ],
      ),
    );
  }
}

/// The ring from the app icon, without the icon's plate around it, so it sits
/// directly on black.
class _OrvixMark extends StatelessWidget {
  const _OrvixMark({required this.size});

  final double size;

  // Where the ring is inside assets/branding/orvix_logo.webp, in pixels.
  static const _asset = 1254.0;
  static const _ring = Rect.fromLTRB(277, 262, 940, 915);

  @override
  Widget build(BuildContext context) {
    final width = size * _asset / _ring.width;
    final height = size * _asset / _ring.height;
    return ClipOval(
      child: SizedBox.square(
        dimension: size,
        child: OverflowBox(
          alignment: Alignment(
            2 * _ring.left / (_asset - _ring.width) - 1,
            2 * _ring.top / (_asset - _ring.height) - 1,
          ),
          minWidth: width,
          maxWidth: width,
          minHeight: height,
          maxHeight: height,
          child: Image.asset(
            'assets/branding/orvix_logo.webp',
            fit: BoxFit.fill,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

/// The official "orvix" lettering, drawn as an outline so it stays sharp at
/// any size. No font the app ships has these letterforms.
class _OrvixWordmark extends StatelessWidget {
  const _OrvixWordmark({required this.xHeight});

  /// Height of the letters without the dot of the i.
  final double xHeight;

  @override
  Widget build(BuildContext context) {
    final scale = xHeight / _WordmarkPainter.xHeight;
    return CustomPaint(
      size: Size(
        _WordmarkPainter.bounds.width * scale,
        _WordmarkPainter.bounds.height * scale,
      ),
      painter: const _WordmarkPainter(),
    );
  }
}

class _WordmarkPainter extends CustomPainter {
  const _WordmarkPainter();

  // The outline's own units, traced from assets/branding/tv_banner.png. The
  // box reaches as far below the letters as the dot rises above them, so the
  // letters are its vertical centre.
  static const bounds = Rect.fromLTRB(60, 72, 1319, 522);
  static const xHeight = 266.0;

  static final Path _letters = _buildLetters();

  static Path _buildLetters() {
    final o = Path()
      ..addOval(const Rect.fromLTRB(60, 164, 343, 430))
      ..addOval(const Rect.fromLTRB(124, 224, 280, 370));
    final r = Path()
      ..moveTo(382, 419)
      ..lineTo(382, 297)
      ..arcTo(const Rect.fromLTRB(382, 170, 636, 424), math.pi, math.pi / 2,
          false)
      ..lineTo(547, 170)
      ..arcToPoint(const Offset(555, 178), radius: const Radius.circular(8))
      ..lineTo(555, 222)
      ..arcToPoint(const Offset(547, 230), radius: const Radius.circular(8))
      ..lineTo(509, 230)
      ..arcTo(const Rect.fromLTRB(446, 230, 572, 356), -math.pi / 2,
          -math.pi / 2, false)
      ..lineTo(446, 419)
      ..arcToPoint(const Offset(438, 427), radius: const Radius.circular(8))
      ..lineTo(390, 427)
      ..arcToPoint(const Offset(382, 419), radius: const Radius.circular(8))
      ..close();
    final v = _roundedPolygon(const [
      (572, 170, 8),
      (649, 170, 16),
      (729, 340, 4),
      (808, 170, 16),
      (888, 170, 8),
      (729, 461, 27.5),
    ]);
    final i = Path()
      ..addRRect(RRect.fromLTRBR(907, 170, 972, 427, const Radius.circular(8)))
      ..addOval(Rect.fromCircle(center: const Offset(941, 109), radius: 36));
    final x = _roundedPolygon(const [
      (991, 170, 8),
      (1081, 170, 16),
      (1159, 255, 5),
      (1236, 170, 16),
      (1326, 170, 8),
      (1201, 298, 5),
      (1326, 427, 8),
      (1236, 427, 16),
      (1159, 341, 5),
      (1081, 427, 16),
      (991, 427, 8),
      (1116, 298, 5),
    ]);
    // Even-odd keeps the counter of the o open.
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addPath(o, Offset.zero)
      ..addPath(r, Offset.zero)
      ..addPath(v, Offset.zero)
      ..addPath(i, Offset.zero)
      ..addPath(x, Offset.zero);
  }

  /// A closed polygon of (x, y, corner radius) points.
  static Path _roundedPolygon(List<(double, double, double)> points) {
    final path = Path();
    for (var index = 0; index < points.length; index++) {
      final (x, y, radius) = points[index];
      final (px, py, _) = points[(index - 1 + points.length) % points.length];
      final (nx, ny, _) = points[(index + 1) % points.length];
      final corner = Offset(x, y);
      final before = Offset(px, py) - corner;
      final after = Offset(nx, ny) - corner;
      final turn = before.dx * after.dy - before.dy * after.dx;
      final dot = before.dx * after.dx + before.dy * after.dy;
      final angle = math.atan2(turn.abs(), dot);
      final reach = radius / math.tan(angle / 2);
      final start = corner + before / before.distance * reach;
      final end = corner + after / after.distance * reach;
      if (index == 0) {
        path.moveTo(start.dx, start.dy);
      } else {
        path.lineTo(start.dx, start.dy);
      }
      path.arcToPoint(
        end,
        radius: Radius.circular(radius),
        clockwise: turn < 0,
      );
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / bounds.width, size.height / bounds.height)
      ..translate(-bounds.left, -bounds.top)
      ..drawPath(
        _letters,
        Paint()
          ..color = DesktopColors.text
          ..isAntiAlias = true,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_WordmarkPainter oldDelegate) => false;
}
