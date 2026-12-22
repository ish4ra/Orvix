import 'package:flutter/widgets.dart';

import '../services/platform_profile.dart';
import 'desktop_style.dart';

/// Short facts about a title on one line, such as "Movie · 2023 · 118 min".
class DesktopMetaLine extends StatelessWidget {
  const DesktopMetaLine(this.facts, {super.key, this.maxLines = 1});

  final List<String> facts;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < facts.length; i++) ...[
            if (i > 0)
              const TextSpan(
                text: '   ·   ',
                style: TextStyle(color: DesktopColors.textDim),
              ),
            TextSpan(text: facts[i]),
          ],
        ],
      ),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: DesktopText.label.copyWith(
        color: const Color(0xFFD9D9D9),
        height: 1.5,
      ),
    );
  }
}

/// The heading of a shelf or page section.
class DesktopSectionTitle extends StatelessWidget {
  const DesktopSectionTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: Text(title, style: DesktopText.section),
      );
}

/// Draws the lime focus ring around [child] while it has keyboard focus.
class DesktopFocusRing extends StatelessWidget {
  const DesktopFocusRing({
    super.key,
    required this.focused,
    required this.child,
    this.radius = DesktopMetrics.radius,
  });

  final bool focused;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: DesktopMetrics.hoverDuration,
        foregroundDecoration:
            DesktopStyle.focusRing(focused, radius: radius),
        child: child,
      );
}

/// Lights a row up under the pointer and rings it in lime while it has
/// keyboard focus.
///
/// Stock rows paint both on the material behind them, where the panel they sit
/// in covers them up. [builder] is given the focus node for the row, so a
/// button inside it does not ring the whole row. Other devices get the row as
/// it is.
class DesktopRow extends StatefulWidget {
  const DesktopRow({
    super.key,
    required this.builder,
    this.radius = DesktopMetrics.controlRadius,
    this.outset = 0,
    this.hover = true,
  });

  final Widget Function(FocusNode? focusNode) builder;
  final double radius;

  /// How far outside the row the ring runs, for rows without padding.
  final double outset;

  /// Whether the pointer lights the row up. Off for rows that cannot be
  /// pressed or whose text has no padding around it.
  final bool hover;

  @override
  State<DesktopRow> createState() => _DesktopRowState();
}

class _DesktopRowState extends State<DesktopRow> {
  final _focusNode = FocusNode();
  bool _hovered = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!PlatformProfile.isDesktop) return widget.builder(null);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: ListenableBuilder(
        listenable: _focusNode,
        builder: (context, row) => AnimatedContainer(
          duration: DesktopMetrics.hoverDuration,
          foregroundDecoration: DesktopStyle.focusRing(
            _focusNode.hasPrimaryFocus,
            radius: widget.radius,
            gap: widget.outset - DesktopMetrics.focusWidth,
          ).copyWith(
            color: _hovered && widget.hover
                ? const Color(0x0FFFFFFF)
                : const Color(0x00FFFFFF),
          ),
          child: row,
        ),
        child: widget.builder(_focusNode),
      ),
    );
  }
}

/// The top of Home and Details: artwork that fades into the black canvas, with
/// the title and its actions over its lower left.
class DesktopHero extends StatelessWidget {
  const DesktopHero({
    super.key,
    required this.height,
    required this.artwork,
    required this.padding,
    required this.child,
  });

  /// The usual height. A long title in large text makes the header taller
  /// instead of running out of room.
  final double height;
  final Widget artwork;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          Positioned.fill(child: _picture()),
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Padding(
              padding: padding,
              child: Align(alignment: Alignment.bottomLeft, child: child),
            ),
          ),
        ],
      );

  /// On very wide windows the artwork stops growing with the page, so it is
  /// never cut down to a strip.
  Widget _picture() => LayoutBuilder(
        builder: (context, constraints) {
          final widest = constraints.maxHeight * 2.4;
          return Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width:
                  constraints.maxWidth < widest ? constraints.maxWidth : widest,
              height: constraints.maxHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  artwork,
                  const DecoratedBox(
                    decoration: BoxDecoration(gradient: DesktopScrims.side),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(gradient: DesktopScrims.bottom),
                  ),
                ],
              ),
            ),
          );
        },
      );
}

/// Clips a scrolling poster grid above and below only, so the outer columns
/// can grow past the page margin under the pointer.
class DesktopGridClip extends StatelessWidget {
  const DesktopGridClip({super.key, required this.child});

  /// A grid with [Clip.none] and [padding].
  final Widget child;

  /// Room above and below the grid for a raised poster and its focus ring.
  static const padding = EdgeInsets.symmetric(vertical: 12);

  @override
  Widget build(BuildContext context) =>
      ClipRect(clipper: const _SideBleed(), child: child);
}

class _SideBleed extends CustomClipper<Rect> {
  const _SideBleed();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(-16, 0, size.width + 16, size.height);

  @override
  bool shouldReclip(_SideBleed oldClipper) => false;
}

/// The icon that drags a row of a reorderable list.
///
/// On desktop Flutter lays a handle of its own over the end of every row, on
/// top of whatever the row shows there. Lists that already draw a drag icon
/// turn that one off and make the icon the handle.
class DesktopDragHandle extends StatelessWidget {
  const DesktopDragHandle({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  /// For the list's `buildDefaultDragHandles`.
  static bool get usesDefault => !PlatformProfile.isDesktop;

  @override
  Widget build(BuildContext context) => usesDefault
      ? child
      : ReorderableDragStartListener(
          index: index,
          child: MouseRegion(cursor: SystemMouseCursors.grab, child: child),
        );
}
