import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../desktop/desktop_style.dart';
import '../services/platform_profile.dart';

/// Lets a plain horizontal list be dragged with a mouse on Windows.
///
/// Flutter's default scroll behavior only drags with touch, stylus and
/// trackpad. The wide Windows Home uses [HorizontalScrollRail], which already
/// enables mouse drag; the narrow-window Home layout uses ordinary horizontal
/// ListViews, which lost mouse drag below the wide breakpoint. Other platforms
/// keep their existing scroll behavior untouched.
class MouseDraggableScroll extends StatelessWidget {
  const MouseDraggableScroll({super.key, required this.child});

  final Widget child;

  static bool get enabled => defaultTargetPlatform == TargetPlatform.windows;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final behavior = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: behavior.copyWith(
        dragDevices: <PointerDeviceKind>{
          ...behavior.dragDevices,
          PointerDeviceKind.mouse,
        },
      ),
      child: child,
    );
  }
}

class HorizontalScrollRail extends StatefulWidget {
  const HorizontalScrollRail({
    super.key,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = EdgeInsets.zero,
    this.separatorWidth = 14,
    this.scrollStep = 620,
    this.showArrows = true,
    this.artworkHeight,
    this.trackpad = false,
  });

  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsets padding;
  final double separatorWidth;
  final double scrollStep;
  final bool showArrows;

  /// Height of the artwork at the top of every item. The arrows are centred on
  /// it when it is given, and on the whole rail otherwise.
  final double? artworkHeight;

  /// Lets a two-finger swipe scroll the rail. Always on for macOS.
  final bool trackpad;

  @override
  State<HorizontalScrollRail> createState() => _HorizontalScrollRailState();
}

class _HorizontalScrollRailState extends State<HorizontalScrollRail> {
  final ScrollController _controller = ScrollController();
  bool _canGoBack = false;
  bool _canGoForward = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncButtons);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncButtons());
  }

  @override
  void didUpdateWidget(covariant HorizontalScrollRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncButtons());
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_syncButtons)
      ..dispose();
    super.dispose();
  }

  void _syncButtons() {
    if (!mounted || !_controller.hasClients) return;
    final position = _controller.position;
    final back = position.pixels > position.minScrollExtent + 2;
    final forward = position.pixels < position.maxScrollExtent - 2;
    if (back == _canGoBack && forward == _canGoForward) return;
    setState(() {
      _canGoBack = back;
      _canGoForward = forward;
    });
  }

  Future<void> _move(double delta) async {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    final target = (_controller.offset + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    await _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount <= 0) return const SizedBox.shrink();

    final rail = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        scrollbars: false,
        dragDevices: <PointerDeviceKind>{
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          if (widget.trackpad || PlatformProfile.isMacDesktop)
            PointerDeviceKind.trackpad,
        },
      ),
      child: ListView.separated(
        controller: _controller,
        primary: false,
        scrollDirection: Axis.horizontal,
        // Mouse-wheel/trackpad scrolling is intentionally disabled for media
        // rails unless [trackpad] is set. Users move horizontally by dragging
        // or with the two arrows.
        physics: const ClampingScrollPhysics(),
        // Desktop pages clip their shelves themselves, so a raised or focused
        // card is never cut at the shelf's own edge.
        clipBehavior: desktopOr(Clip.none, Clip.hardEdge),
        padding: widget.padding,
        itemCount: widget.itemCount,
        separatorBuilder: (_, __) => SizedBox(width: widget.separatorWidth),
        itemBuilder: widget.itemBuilder,
      ),
    );

    if (!widget.showArrows) {
      return SizedBox(height: widget.height, child: rail);
    }

    final artwork = widget.artworkHeight;
    final arrowTop = artwork == null ? 0.0 : widget.padding.top;
    final arrowBottom =
        artwork == null ? 0.0 : widget.height - arrowTop - artwork;
    return SizedBox(
      height: widget.height,
      child: Stack(
        children: [
          Positioned.fill(child: rail),
          Positioned(
            left: 8,
            top: arrowTop,
            bottom: arrowBottom,
            child: Center(
              child: _RailArrow(
                icon: Icons.chevron_left_rounded,
                enabled: _canGoBack,
                onPressed: () => _move(-widget.scrollStep),
              ),
            ),
          ),
          Positioned(
            right: 8,
            top: arrowTop,
            bottom: arrowBottom,
            child: Center(
              child: _RailArrow(
                icon: Icons.chevron_right_rounded,
                enabled: _canGoForward,
                onPressed: () => _move(widget.scrollStep),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RailArrow extends StatelessWidget {
  const _RailArrow({
    required this.icon,
    required this.enabled,
    required this.onPressed,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ShapeBorder shape = desktopOr(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DesktopMetrics.controlRadius),
      ),
      const CircleBorder(),
    );
    final double size = desktopOr(38, 42);
    return IgnorePointer(
      ignoring: !enabled,
      child: AnimatedOpacity(
        opacity: enabled ? 1 : 0,
        duration: const Duration(milliseconds: 130),
        child: Material(
          color: desktopOr(const Color(0xF21C1C1C), const Color(0xE6171C18)),
          elevation: desktopOr(0, 7),
          shape: shape,
          child: InkWell(
            customBorder: shape,
            // Keyboard focus moves from card to card and scrolls the shelf
            // along, so on desktop it skips the arrows, hidden ones included.
            canRequestFocus: !PlatformProfile.isDesktop,
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(
                icon,
                color: Colors.white,
                size: desktopOr(24, 28),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
