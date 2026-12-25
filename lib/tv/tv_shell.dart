import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tv_focus.dart';
import 'tv_theme.dart';

/// Draws live state on a navigation entry. [focused] is true while the
/// remote is on the entry, whose fill is then solid lime.
typedef TvDestinationStatusBuilder = Widget Function(bool focused);

class TvDestination {
  const TvDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.badge,
    this.caption,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;

  /// A small marker on the icon's corner, visible in both widths (for
  /// example the people in an active Watch Party room). It is drawn only,
  /// never focused.
  final TvDestinationStatusBuilder? badge;

  /// A short line under the label while the navigation is expanded.
  final TvDestinationStatusBuilder? caption;
}

/// The Android TV app frame: a side navigation that shows icons while the
/// content has focus and expands with labels when it is focused itself.
///
/// Remote model:
/// * In the navigation, Up/Down move between destinations, OK opens one and
///   moves into it, Right moves into the current destination.
/// * In a destination, the arrows move inside it. Left at its left edge opens
///   the navigation. Moves stop at the other edges.
/// * Back on a destination other than Home returns to Home; on Home it leaves
///   Orvix as usual. Pushed routes and dialogs handle Back themselves first.
///
/// Each destination is a [TvFocusRegion]: it remembers its last focused
/// control. If focus is ever lost (a control disappears or is disabled), the
/// shell puts it back on the current destination.
class TvShell extends StatefulWidget {
  const TvShell({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.screenBuilder,
    this.brand,
    this.secondaryStart,
    this.fitCompactMenu = false,
  });

  final List<TvDestination> destinations;

  /// Index of the first secondary destination (Settings, Account…). A quiet
  /// divider separates the two groups in the navigation.
  final int? secondaryStart;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget Function(BuildContext context, int index) screenBuilder;
  final Widget Function(bool expanded)? brand;

  /// Whether a menu longer than a compact screen (960x540) holds tightens
  /// its rows, never below 36 points, to stay on screen. Off, the rows keep
  /// their 40 points whatever the menu's length.
  final bool fitCompactMenu;

  static const homeIndex = 0;

  @override
  State<TvShell> createState() => TvShellState();
}

class TvShellState extends State<TvShell> {
  late final List<GlobalKey<TvFocusRegionState>> _regions = List.generate(
    widget.destinations.length,
    (i) => GlobalKey<TvFocusRegionState>(debugLabel: 'tv-region-$i'),
  );
  late final List<FocusNode> _navNodes = List.generate(
    widget.destinations.length,
    (i) => FocusNode(debugLabel: 'tv-nav-${widget.destinations[i].label}'),
  );
  final FocusScopeNode _navScope = FocusScopeNode(
    debugLabel: 'tv-navigation',
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.stop,
  );
  final Set<int> _visited = <int>{};
  bool _navExpanded = false;
  bool _guardScheduled = false;

  bool get navigationHasFocus => _navScope.hasFocus;

  @override
  void initState() {
    super.initState();
    _visited.add(widget.selectedIndex);
    _navScope.addListener(_handleNavFocus);
    FocusManager.instance.addListener(_scheduleGuard);
    TvTopTarget.returnFocus = _returnFromTopTarget;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!focusContent()) focusNavigation();
    });
  }

  @override
  void didUpdateWidget(covariant TvShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visited.add(widget.selectedIndex);
  }

  @override
  void dispose() {
    if (TvTopTarget.returnFocus == _returnFromTopTarget) {
      TvTopTarget.returnFocus = null;
    }
    FocusManager.instance.removeListener(_scheduleGuard);
    _navScope.removeListener(_handleNavFocus);
    _navScope.dispose();
    for (final node in _navNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _handleNavFocus() {
    final expanded = _navScope.hasFocus;
    if (expanded != _navExpanded && mounted) {
      setState(() => _navExpanded = expanded);
    }
  }

  /// Moves focus into the current destination. False when it has nothing
  /// focusable yet (for example while it is loading).
  bool focusContent() {
    final region = _regions[widget.selectedIndex].currentState;
    return region != null && region.focusInitial();
  }

  void focusNavigation() {
    final node = _navNodes[widget.selectedIndex];
    if (tvCanFocus(node)) tvRequestFocus(node);
  }

  /// Opens destination [index] and moves focus into it, as OK on its menu
  /// entry does. For controls that lead to another destination.
  void select(int index) => _select(index, enterContent: true);

  void _select(int index, {required bool enterContent}) {
    if (index != widget.selectedIndex) {
      setState(() => _visited.add(index));
      widget.onSelected(index);
    }
    // The destination becomes focusable after the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!enterContent || !focusContent()) focusNavigation();
    });
  }

  void _returnFromTopTarget() {
    if (!mounted) return;
    if (!focusContent()) focusNavigation();
  }

  KeyEventResult _handleNavigationKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      focusContent();
      return KeyEventResult.handled;
    }
    // Up from the first destination reaches a control above the shell (the
    // update banner) when one is shown. Held keys never jump out of the menu.
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.arrowUp &&
        TvTopTarget.available &&
        _navNodes.first.hasPrimaryFocus) {
      TvTopTarget.focus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleContentKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.arrowUp &&
        TvTopTarget.available) {
      return _handleContentUp();
    }
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return KeyEventResult.ignored;
    // Left inside a field being typed in moves the caret.
    final field = primary.context?.findAncestorStateOfType<TvTextFieldState>();
    if (field != null && field.editing) return KeyEventResult.ignored;
    if (!primary.focusInDirection(TraversalDirection.left)) focusNavigation();
    return KeyEventResult.handled;
  }

  /// Up at the top edge of a destination moves to the control above the
  /// shell. Only consulted while such a control is shown; otherwise Up keeps
  /// its normal behaviour.
  KeyEventResult _handleContentUp() {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return KeyEventResult.ignored;
    if (primary.context?.widget is EditableText) return KeyEventResult.ignored;
    final field = primary.context?.findAncestorStateOfType<TvTextFieldState>();
    if (field != null && field.editing) return KeyEventResult.ignored;
    if (!primary.focusInDirection(TraversalDirection.up)) TvTopTarget.focus();
    return KeyEventResult.handled;
  }

  void _scheduleGuard() {
    if (_guardScheduled) return;
    _guardScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _guardScheduled = false;
      _restoreLostFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Puts focus back when nothing visible holds it, e.g. after the focused
  /// control was removed, so the remote never ends up controlling nothing.
  void _restoreLostFocus() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary is! FocusScopeNode) return;
    if (primary == _navScope || !focusContent()) focusNavigation();
  }

  void _handleBack(bool didPop, Object? result) {
    if (didPop) return;
    _select(TvShell.homeIndex, enterContent: !_navScope.hasFocus);
  }

  @override
  Widget build(BuildContext context) {
    final destinations = widget.destinations;
    return PopScope(
      // Home with nothing pushed: Back leaves Orvix normally.
      canPop: widget.selectedIndex == TvShell.homeIndex,
      onPopInvokedWithResult: _handleBack,
      child: Scaffold(
        backgroundColor: TvColors.background,
        body: Stack(
          children: [
            Positioned.fill(
              left: TvMetrics.navCollapsedWidth,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _handleContentKey,
                child: ClipRect(
                  child: IndexedStack(
                    index: widget.selectedIndex,
                    sizing: StackFit.expand,
                    children: [
                      for (var i = 0; i < destinations.length; i++)
                        _visited.contains(i)
                            ? TvFocusRegion(
                                key: _regions[i],
                                debugLabel: 'tv-${destinations[i].label}',
                                child: widget.screenBuilder(context, i),
                              )
                            : const SizedBox.shrink(),
                    ],
                  ),
                ),
              ),
            ),
            // Dims the content while the expanded navigation covers it.
            Positioned.fill(
              left: TvMetrics.navCollapsedWidth,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _navExpanded ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: const DecoratedBox(
                    // Black up to the edge of the open menu, then fading:
                    // the menu has no visible border against the content.
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0xFF000000),
                          Color(0xF2000000),
                          Color(0x99000000),
                        ],
                        stops: [.16, .26, .8],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: _TvNavigation(
                scope: _navScope,
                nodes: _navNodes,
                destinations: destinations,
                selectedIndex: widget.selectedIndex,
                expanded: _navExpanded,
                brand: widget.brand,
                secondaryStart: widget.secondaryStart,
                fitCompact: widget.fitCompactMenu,
                onKeyEvent: _handleNavigationKey,
                onSelected: (index) => _select(index, enterContent: true),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TvNavigation extends StatelessWidget {
  const _TvNavigation({
    required this.scope,
    required this.nodes,
    required this.destinations,
    required this.selectedIndex,
    required this.expanded,
    required this.brand,
    required this.secondaryStart,
    required this.fitCompact,
    required this.onKeyEvent,
    required this.onSelected,
  });

  final FocusScopeNode scope;
  final List<FocusNode> nodes;
  final List<TvDestination> destinations;
  final int selectedIndex;
  final bool expanded;
  final Widget Function(bool expanded)? brand;
  final int? secondaryStart;
  final bool fitCompact;
  final FocusOnKeyEventCallback onKeyEvent;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width:
          expanded ? TvMetrics.navExpandedWidth : TvMetrics.navCollapsedWidth,
      color: TvColors.canvas,
      child: ClipRect(
        // Laid out at full width and clipped while collapsed, so labels never
        // wrap or overflow during the animation.
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: TvMetrics.navExpandedWidth,
          maxWidth: TvMetrics.navExpandedWidth,
          child: FocusScope(
            node: scope,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: onKeyEvent,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxHeight < 560;
                  final vertical = compact ? 18.0 : 26.0;
                  final brandGap = compact ? 14.0 : 24.0;
                  final itemHeight = compact
                      ? _compactItemHeight(
                          constraints.maxHeight - 2 * vertical - 40 - brandGap)
                      : _itemHeight;
                  return Padding(
                    padding: EdgeInsets.symmetric(vertical: vertical),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: 40,
                          child: brand?.call(expanded) ?? const SizedBox(),
                        ),
                        SizedBox(height: brandGap),
                        Expanded(
                          child: SingleChildScrollView(
                            physics: const NeverScrollableScrollPhysics(),
                            child: Column(
                              children: [
                                for (var i = 0; i < destinations.length; i++) ...[
                                  if (i == secondaryStart)
                                    _TvNavDivider(
                                        compact: compact, expanded: expanded),
                                  _TvNavItem(
                                    key: ValueKey(
                                        'tv-nav-${destinations[i].label}'),
                                    node: nodes[i],
                                    destination: destinations[i],
                                    selected: i == selectedIndex,
                                    expanded: expanded,
                                    height: itemHeight,
                                    onPressed: () => onSelected(i),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Row height of an entry: a main control.
  static const _itemHeight = TvMetrics.buttonHeight;

  /// Row height on a compact screen (960x540), where nine entries fit at
  /// their own height. With [fitCompact], a menu longer than [available]
  /// tightens its rows just enough to stay on screen, never below 36,
  /// instead of running off the bottom.
  double _compactItemHeight(double available) {
    const natural = _itemHeight;
    final rows = destinations.length;
    final dividers = secondaryStart == null ? 0.0 : _TvNavDivider.compactHeight;
    if (!fitCompact ||
        rows == 0 ||
        rows * (natural + 4) + dividers <= available) {
      return natural;
    }
    return math.max(36.0, (available - dividers) / rows - 4);
  }
}

class _TvNavDivider extends StatelessWidget {
  const _TvNavDivider({required this.compact, required this.expanded});

  /// Height on a compact screen: the line and its padding.
  static const compactHeight = 13.0;

  final bool compact;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    // Collapsed, the line spans the icon column only.
    final right = expanded
        ? 22.0
        : TvMetrics.navExpandedWidth - TvMetrics.navCollapsedWidth + 24;
    return Padding(
      padding:
          EdgeInsets.fromLTRB(24, compact ? 6 : 10, right, compact ? 6 : 10),
      child: Container(height: 1, color: TvColors.border),
    );
  }
}

/// One navigation entry.
///
/// Focus and selection are drawn differently so they never compete:
/// * focused (the remote is on it): a solid lime fill with black content;
/// * selected (the destination on screen): a lime marker and lime icon,
///   with no fill or outline;
/// * otherwise: muted icon and label.
class _TvNavItem extends StatelessWidget {
  const _TvNavItem({
    super.key,
    required this.node,
    required this.destination,
    required this.selected,
    required this.expanded,
    required this.height,
    required this.onPressed,
  });

  final FocusNode node;
  final TvDestination destination;
  final bool selected;
  final bool expanded;
  final double height;
  final VoidCallback onPressed;

  /// The icon with the destination's badge on its top-right corner.
  Widget _withBadge(bool focused, Widget icon) {
    final badge = destination.badge;
    if (badge == null) return icon;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        icon,
        Positioned(
          left: TvMetrics.navCollapsedWidth / 2 + 4,
          bottom: 9,
          child: badge(focused),
        ),
      ],
    );
  }

  /// The label with the destination's caption under it. With very large
  /// text the caption is cut at the row's edge; the label keeps its size.
  Widget _withCaption(bool focused, Widget label) {
    final caption = destination.caption;
    if (caption == null) return label;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [label, Flexible(child: caption(focused))],
    );
  }

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: node,
      onPressed: onPressed,
      revealMargin: 8,
      semanticLabel: destination.label,
      builder: (context, focused) {
        final foreground = focused
            ? TvColors.onPrimary
            : selected
                ? TvColors.primary
                : TvColors.textMuted;
        return SizedBox(
          height: height + 4,
          child: Stack(
            children: [
              // The focus fill spans the expanded width; collapsed it is a
              // rounded square around the icon.
              Positioned(
                left: 14,
                right: 14,
                top: 2,
                bottom: 2,
                child: AnimatedContainer(
                  duration: TvMetrics.focusDuration,
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    color: focused ? TvColors.primary : Colors.transparent,
                    borderRadius:
                        BorderRadius.circular(TvMetrics.controlRadius),
                  ),
                ),
              ),
              // Selected marker, visible in both widths.
              Positioned(
                left: 4,
                top: (height + 4) / 2 - 9,
                child: AnimatedContainer(
                  duration: TvMetrics.focusDuration,
                  width: 3,
                  height: 18,
                  decoration: BoxDecoration(
                    color: selected && !focused
                        ? TvColors.primary
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              Positioned.fill(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: TvMetrics.navCollapsedWidth,
                      child: _withBadge(
                        focused,
                        Icon(
                          selected
                              ? destination.selectedIcon
                              : destination.icon,
                          size: 22,
                          color: foreground,
                          semanticLabel: null,
                        ),
                      ),
                    ),
                    Expanded(
                      child: AnimatedOpacity(
                        opacity: expanded ? 1 : 0,
                        duration: const Duration(milliseconds: 140),
                        child: _withCaption(
                          focused,
                          Text(
                            destination.label,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: focused
                                  ? TvColors.onPrimary
                                  : selected
                                      ? TvColors.text
                                      : TvColors.textMuted,
                              fontSize: 15,
                              height: 1.1,
                              fontWeight: focused || selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 26),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
