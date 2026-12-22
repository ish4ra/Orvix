import 'package:flutter/widgets.dart';

import 'desktop_brand.dart';
import 'desktop_style.dart';

/// One entry of the [DesktopSidebar].
class DesktopDestination {
  const DesktopDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// The Windows and macOS navigation: the brand lockup with the destinations
/// right below it. A wide window shows icons with labels beside them; a
/// narrower one shows a slim column with small labels under the icons.
class DesktopSidebar extends StatelessWidget {
  const DesktopSidebar({
    super.key,
    required this.destinations,
    required this.secondaryStart,
    required this.selectedIndex,
    required this.onSelected,
    required this.extended,
    this.footer,
  });

  final List<DesktopDestination> destinations;

  /// First entry of the second group: settings, account and the app itself.
  final int secondaryStart;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool extended;

  /// Stays at the foot of the sidebar while the entries scroll.
  final Widget? footer;

  static const _inset = 12.0;
  static const _compactInset = 8.0;
  static const _iconInset = 14.0;
  static const _iconSize = 20.0;
  static const _labelGap = 14.0;
  static const _markSize = 28.0;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      explicitChildNodes: true,
      // A group of its own, so Tab goes through the sidebar before the page.
      child: FocusTraversalGroup(
        child: SizedBox(
          width: extended
              ? DesktopMetrics.sidebarWidth
              : DesktopMetrics.sidebarCompactWidth,
          child: ColoredBox(
            color: DesktopColors.background,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _brand(),
                Expanded(child: _entries()),
                if (footer != null) footer!,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _entries() {
    final inset = extended ? _inset : _compactInset;
    return SingleChildScrollView(
      // The page beside the sidebar owns the primary controller.
      primary: false,
      padding: EdgeInsets.fromLTRB(inset, 2, inset, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < destinations.length; i++) ...[
            if (i == secondaryStart) const _GroupDivider(),
            _SidebarItem(
              key: ValueKey('desktop-nav-${destinations[i].label}'),
              destination: destinations[i],
              selected: i == selectedIndex,
              extended: extended,
              onPressed: () => onSelected(i),
            ),
          ],
        ],
      ),
    );
  }

  Widget _brand() {
    if (!extended) {
      return const Padding(
        padding: EdgeInsets.only(top: 18, bottom: 14),
        child: Center(
          child: DesktopOrvixBrand(markSize: 30, showWordmark: false),
        ),
      );
    }
    // The ring is centred over the icons and the wordmark starts where the
    // labels start.
    const ringLeft = _inset + _iconInset + (_iconSize - _markSize) / 2;
    const labelLeft = _inset + _iconInset + _iconSize + _labelGap;
    return const Padding(
      padding: EdgeInsets.fromLTRB(ringLeft, 20, _inset, 16),
      child: Align(
        alignment: Alignment.centerLeft,
        child: DesktopOrvixBrand(
          markSize: _markSize,
          gap: labelLeft - ringLeft - _markSize,
        ),
      ),
    );
  }
}

class _GroupDivider extends StatelessWidget {
  const _GroupDivider();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: SizedBox(
          height: 1,
          child: ColoredBox(color: DesktopColors.border),
        ),
      );
}

class _SidebarItem extends StatefulWidget {
  const _SidebarItem({
    super.key,
    required this.destination,
    required this.selected,
    required this.extended,
    required this.onPressed,
  });

  final DesktopDestination destination;
  final bool selected;
  final bool extended;
  final VoidCallback onPressed;

  @override
  State<_SidebarItem> createState() => _SidebarItemState();
}

class _SidebarItemState extends State<_SidebarItem> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final lit = selected || _hovered || _focused;
    final icon = Icon(
      selected ? widget.destination.selectedIcon : widget.destination.icon,
      size: widget.extended ? DesktopSidebar._iconSize : 22,
      color: selected
          ? DesktopColors.primary
          : lit
              ? DesktopColors.text
              : DesktopColors.textMuted,
    );
    final label = Text(
      widget.destination.label,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      // The slim column is as wide as its labels at the usual text size.
      textScaler: widget.extended
          ? null
          : MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
      style: DesktopText.label.copyWith(
        fontSize: widget.extended ? 14 : 10.5,
        letterSpacing: widget.extended ? -.1 : 0,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: lit ? DesktopColors.text : DesktopColors.textMuted,
      ),
    );
    final radius = BorderRadius.circular(DesktopMetrics.controlRadius);
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (value) => setState(() => _hovered = value),
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onPressed();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: AnimatedContainer(
                duration: DesktopMetrics.hoverDuration,
                height: widget.extended ? 42 : 54,
                decoration: BoxDecoration(
                  color: selected
                      ? DesktopColors.control
                      : _hovered
                          ? DesktopColors.card
                          : DesktopColors.background,
                  borderRadius: radius,
                ),
                foregroundDecoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: _focused
                        ? DesktopColors.primary
                        : const Color(0x00B9FF45),
                    width: DesktopMetrics.focusWidth,
                  ),
                ),
                child: widget.extended
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: DesktopSidebar._iconInset,
                        ),
                        child: Row(
                          children: [
                            icon,
                            const SizedBox(width: DesktopSidebar._labelGap),
                            Expanded(child: label),
                          ],
                        ),
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [icon, const SizedBox(height: 4), label],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
