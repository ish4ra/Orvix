import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/media_item.dart';
import '../utils/tv_keys.dart';
import 'tv_focus.dart';
import 'tv_theme.dart';

/// Decoded size for an image shown [logicalWidth] wide, so TV never decodes
/// full-resolution artwork for a small card.
int tvCacheWidth(BuildContext context, double logicalWidth,
    {int min = 160, int max = 1280}) {
  final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
  return (logicalWidth * ratio).round().clamp(min, max).toInt();
}

/// Network artwork with a designed placeholder instead of an empty or broken
/// box while loading, when missing, and when it fails.
class TvNetworkImage extends StatelessWidget {
  const TvNetworkImage({
    super.key,
    required this.url,
    required this.cacheWidth,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.placeholder,
  });

  final String? url;
  final int cacheWidth;
  final BoxFit fit;
  final Alignment alignment;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final fallback =
        placeholder ?? const ColoredBox(color: TvColors.placeholder);
    final value = url?.trim() ?? '';
    if (value.isEmpty) return fallback;
    return CachedNetworkImage(
      imageUrl: value,
      fit: fit,
      alignment: alignment,
      memCacheWidth: cacheWidth,
      fadeInDuration: const Duration(milliseconds: 120),
      fadeOutDuration: Duration.zero,
      useOldImageOnUrlChange: true,
      placeholder: (_, __) => fallback,
      errorWidget: (_, __, ___) => fallback,
    );
  }
}

/// Shown instead of a missing poster: the title on a quiet neutral surface.
class TvPosterPlaceholder extends StatelessWidget {
  const TvPosterPlaceholder({super.key, required this.title, this.icon});

  final String title;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: TvColors.placeholder,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon ?? Icons.movie_rounded,
                color: TvColors.textDim, size: 30),
            const SizedBox(height: 10),
            Text(
              title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: TvColors.textMuted,
                fontSize: 13,
                height: 1.25,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum TvButtonKind { primary, secondary, quiet }

/// A remote button: a dark fill at rest and solid lime with black content
/// under focus, so the lit button is always the one the remote is on.
/// [TvButtonKind.primary] is marked at rest by its lime label.
///
/// It stays focusable while [busy] or disabled, showing a spinner or dimmed
/// look instead of dropping focus.
class TvButton extends StatelessWidget {
  const TvButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.kind = TvButtonKind.secondary,
    this.busy = false,
    this.enabled = true,
    this.selected = false,
    this.focusNode,
    this.autofocus = false,
    this.preferred = false,
    this.expanded = false,
    this.onFocusChange,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final TvButtonKind kind;

  /// Fills the available width (form buttons), keeping DPAD Up/Down in a
  /// form a straight line.
  final bool expanded;
  final bool busy;
  final bool enabled;

  /// For toggles such as "In Library": the icon is drawn in lime.
  final bool selected;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool preferred;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final active = enabled && !busy && onPressed != null;
    return TvFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      preferred: preferred,
      enabled: active,
      onPressed: onPressed,
      onFocusChange: onFocusChange,
      semanticLabel: label,
      builder: (context, focused) {
        // A disabled button that holds focus shows the ring, not the fill,
        // so it never looks ready to press.
        final lit = focused && (active || busy);
        final background = lit
            ? TvColors.primary
            : kind == TvButtonKind.quiet
                ? Colors.transparent
                : TvColors.cardRaised;
        final foreground = lit
            ? TvColors.onPrimary
            : switch (kind) {
                TvButtonKind.primary => TvColors.primary,
                TvButtonKind.secondary => TvColors.text,
                TvButtonKind.quiet => TvColors.textMuted,
              };
        return AnimatedScale(
          scale: focused ? TvMetrics.focusScale : 1,
          duration: TvMetrics.focusDuration,
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: active || busy ? 1 : .5,
            duration: TvMetrics.focusDuration,
            child: AnimatedContainer(
              duration: TvMetrics.focusDuration,
              curve: Curves.easeOutCubic,
              constraints:
                  const BoxConstraints(minHeight: TvMetrics.buttonHeight),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(TvMetrics.radius),
              ),
              foregroundDecoration: tvFocusRing(
                focused && !lit,
                radius: TvMetrics.radius,
              ),
              child: Row(
                mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy)
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.6,
                        color: foreground,
                      ),
                    )
                  else if (icon != null)
                    Icon(
                      icon,
                      size: 26,
                      color: selected && !lit ? TvColors.primary : foreground,
                    ),
                  if (busy || icon != null) const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TvText.button.copyWith(color: foreground),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A tab or chip: provider tabs, filters, seasons. Selected (a raised fill
/// with lime text and a dot) and focused (solid lime) are shown separately,
/// so both stay obvious; the dot stays visible under focus.
class TvTab extends StatelessWidget {
  const TvTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.icon,
    this.focusNode,
    this.autofocus = false,
    this.preferred = false,
    this.width,
    this.onFocusChange,
  });

  static const height = TvMetrics.controlHeight;

  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool preferred;

  /// A fixed width (for grids of tabs); otherwise the label decides.
  final double? width;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      preferred: preferred,
      groupSelected: selected,
      onPressed: onPressed,
      onFocusChange: onFocusChange,
      semanticLabel: label,
      builder: (context, focused) {
        final color = focused
            ? TvColors.onPrimary
            : selected
                ? TvColors.primary
                : TvColors.textMuted;
        return AnimatedScale(
          scale: focused ? TvMetrics.focusScale : 1,
          duration: TvMetrics.focusDuration,
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: TvMetrics.focusDuration,
            curve: Curves.easeOutCubic,
            width: width,
            height: TvTab.height,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: focused
                  ? TvColors.primary
                  : selected
                      ? TvColors.cardRaised
                      : TvColors.card,
              borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
            ),
            child: Row(
              mainAxisSize: width == null ? MainAxisSize.min : MainAxisSize.max,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 24, color: color),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TvText.control.copyWith(color: color),
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 9),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Section title inside a TV page.
class TvSectionHeader extends StatelessWidget {
  const TvSectionHeader(this.title, {super.key, this.trailing, this.padding});

  final String title;
  final String? trailing;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? EdgeInsets.zero,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TvText.section,
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            Text(trailing!, style: TvText.caption),
          ],
        ],
      ),
    );
  }
}

/// Page title block used at the top of TV screens.
class TvPageHeader extends StatelessWidget {
  const TvPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TvText.title),
              if (subtitle != null) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TvText.body,
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 20),
          trailing!,
        ],
      ],
    );
  }
}

/// A poster card. The poster grows a little and gets a sharp lime ring when
/// focused; the ring is drawn over the card so nothing shifts.
class TvPosterCard extends StatelessWidget {
  const TvPosterCard({
    super.key,
    required this.item,
    required this.width,
    required this.onPressed,
    this.onLongPress,
    this.onFocusChange,
    this.focusNode,
    this.autofocus = false,
    this.preferred = false,
  });

  final MediaItem item;
  final double width;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool preferred;

  /// The total height of a card [width] wide: the poster plus its two text
  /// lines at the current text scale.
  static double heightFor(double width,
          [TextScaler textScaler = TextScaler.noScaling]) =>
      width * 1.5 +
      14 +
      textScaler.scale(14) * 1.2 +
      textScaler.scale(13) * 1.2;

  @override
  Widget build(BuildContext context) {
    final cacheWidth = tvCacheWidth(context, width, max: 520);
    final meta = [
      item.typeLabel,
      if (item.year != null) item.year!,
      if (item.isUpcoming) 'Upcoming',
    ].join(' • ');
    return TvFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      preferred: preferred,
      onPressed: onPressed,
      onLongPress: onLongPress,
      onFocusChange: onFocusChange,
      semanticLabel: item.title,
      builder: (context, focused) => SizedBox(
        width: width,
        height: heightFor(width, MediaQuery.textScalerOf(context)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedScale(
              scale: focused ? 1.06 : 1,
              duration: TvMetrics.focusDuration,
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: TvMetrics.focusDuration,
                width: width,
                height: width * 1.5,
                foregroundDecoration: tvFocusRing(focused),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(TvMetrics.radius),
                  child: TvNetworkImage(
                    url: item.poster,
                    cacheWidth: cacheWidth,
                    alignment: Alignment.topCenter,
                    placeholder: TvPosterPlaceholder(title: item.title),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: focused ? TvColors.text : TvColors.textMuted,
                fontSize: 14,
                height: 1.2,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              meta,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: TvColors.textDim,
                fontSize: 13,
                height: 1.2,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A 16:9 card for Continue Watching and episodes.
class TvLandscapeCard extends StatelessWidget {
  const TvLandscapeCard({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.width,
    required this.onPressed,
    this.subtitle,
    this.badge,
    this.progress,
    this.placeholderIcon,
    this.focusNode,
    this.autofocus = false,
    this.preferred = false,
    this.enabled = true,
    this.onFocusChange,
    this.onLongPress,
  });

  final String? imageUrl;
  final String title;
  final String? subtitle;
  final String? badge;

  /// 0..1; shown as a progress bar when set.
  final double? progress;
  final IconData? placeholderIcon;
  final double width;
  final VoidCallback onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool preferred;
  final bool enabled;
  final ValueChanged<bool>? onFocusChange;

  /// Called when OK is held (or on a pointer long press).
  final VoidCallback? onLongPress;

  static double heightFor(double width) => width * 9 / 16;

  @override
  Widget build(BuildContext context) {
    final height = heightFor(width);
    final cacheWidth = tvCacheWidth(context, width, max: 900);
    final value = progress;
    return TvFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      preferred: preferred,
      enabled: enabled,
      onPressed: onPressed,
      onLongPress: onLongPress,
      onFocusChange: onFocusChange,
      semanticLabel: title,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.05 : 1,
        duration: TvMetrics.focusDuration,
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: TvMetrics.focusDuration,
          width: width,
          height: height,
          foregroundDecoration: tvFocusRing(focused),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(TvMetrics.radius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                TvNetworkImage(
                  url: imageUrl,
                  cacheWidth: cacheWidth,
                  placeholder: ColoredBox(
                    color: TvColors.placeholder,
                    child: Align(
                      alignment: const Alignment(0, -.35),
                      child: Icon(placeholderIcon ?? Icons.movie_rounded,
                          color: TvColors.textDim, size: 30),
                    ),
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x00000000),
                        Color(0x33000000),
                        Color(0xF2000000),
                      ],
                      stops: [0, .45, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: value == null ? 12 : 18,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (badge != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xCC000000),
                            borderRadius:
                                BorderRadius.circular(TvMetrics.badgeRadius),
                          ),
                          child: Text(
                            badge!,
                            maxLines: 1,
                            style: const TextStyle(
                              color: TvColors.primary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              letterSpacing: .5,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: TvColors.text,
                          fontSize: 15,
                          height: 1.2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFD0D0D0),
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (value != null)
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: value.clamp(0, 1).toDouble(),
                        minHeight: 4,
                        backgroundColor: const Color(0x55FFFFFF),
                        valueColor:
                            const AlwaysStoppedAnimation(TvColors.primary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A Continue Watching card for the remote: the episode still (or backdrop)
/// full-bleed, remaining time at the top right, title and episode line over a
/// shade to black, and a lime progress bar.
class TvContinueCard extends StatelessWidget {
  const TvContinueCard({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.detail,
    required this.progress,
    required this.width,
    required this.onPressed,
    this.chip,
    this.focusNode,
    this.onFocusChange,
  });

  final String? imageUrl;
  final String title;

  /// "S01E01  •  Pilot" for episodes, "Movie  •  1957" for films.
  final String detail;

  /// Remaining time ("57m left") or "Up next"; hidden when null.
  final String? chip;

  /// 0..1 watched.
  final double progress;
  final double width;
  final VoidCallback onPressed;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  static double heightFor(double width) => width * 9 / 16;

  @override
  Widget build(BuildContext context) {
    final height = heightFor(width);
    return TvFocusable(
      focusNode: focusNode,
      onPressed: onPressed,
      onFocusChange: onFocusChange,
      semanticLabel: '$title, $detail',
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.05 : 1,
        duration: TvMetrics.focusDuration,
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: TvMetrics.focusDuration,
          width: width,
          height: height,
          foregroundDecoration: tvFocusRing(focused),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(TvMetrics.radius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                TvNetworkImage(
                  url: imageUrl,
                  cacheWidth: tvCacheWidth(context, width, max: 900),
                  placeholder: const ColoredBox(
                    color: TvColors.placeholder,
                    child: Align(
                      alignment: Alignment(0, -.3),
                      child: Icon(Icons.movie_rounded,
                          color: TvColors.textDim, size: 30),
                    ),
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x25000000),
                        Color(0x08000000),
                        Color(0xF2000000),
                      ],
                      stops: [0, .42, 1],
                    ),
                  ),
                ),
                if (chip != null)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xCC000000),
                        borderRadius:
                            BorderRadius.circular(TvMetrics.badgeRadius),
                      ),
                      child: Text(
                        chip!,
                        maxLines: 1,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 13,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          shadows: [
                            Shadow(color: Colors.black87, blurRadius: 7),
                          ],
                        ),
                      ),
                      if (detail.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFD0D0D0),
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      const SizedBox(height: 9),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          minHeight: 4,
                          value: progress.clamp(0, 1).toDouble(),
                          backgroundColor:
                              Colors.white.withValues(alpha: .22),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                              TvColors.primary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A titled horizontal row that remembers its last focused item: moving up
/// or down into the row lands where the user left it.
class TvRow extends StatefulWidget {
  const TvRow({
    super.key,
    required this.title,
    required this.itemCount,
    required this.itemWidth,
    required this.itemHeight,
    required this.itemBuilder,
    this.spacing = 18,
    this.trailing,
    this.horizontalPadding = TvMetrics.pageHorizontal,
  });

  final String title;
  final String? trailing;
  final int itemCount;
  final double itemWidth;
  final double itemHeight;
  final double spacing;
  final double horizontalPadding;
  final Widget Function(BuildContext context, int index, FocusNode node)
      itemBuilder;

  /// Room above and below the items for the focus scale.
  static const verticalPadding = 12.0;

  @override
  State<TvRow> createState() => _TvRowState();
}

class _TvRowState extends State<TvRow> {
  final _nodes = <int, FocusNode>{};
  int? _current;
  int? _last;

  FocusNode _nodeFor(int index) => _nodes.putIfAbsent(index, () {
        final node = FocusNode(debugLabel: '${widget.title} $index');
        node.addListener(() {
          if (node.hasPrimaryFocus) _current = index;
        });
        return node;
      });

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _handleRowFocus(bool hasFocus) {
    if (!hasFocus) {
      _last = _current;
      return;
    }
    final last = _last;
    if (last == null) return;
    final remembered = _nodes[last];
    if (!tvCanFocus(remembered) || remembered!.hasPrimaryFocus) return;
    tvRequestFocus(remembered);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemCount == 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TvSectionHeader(
          widget.title,
          trailing: widget.trailing,
          padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
        ),
        SizedBox(
          height: widget.itemHeight + TvRow.verticalPadding * 2,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: _handleRowFocus,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(
                horizontal: widget.horizontalPadding,
                vertical: TvRow.verticalPadding,
              ),
              itemCount: widget.itemCount,
              separatorBuilder: (_, __) => SizedBox(width: widget.spacing),
              itemBuilder: (context, index) => SizedBox(
                width: widget.itemWidth,
                child: widget.itemBuilder(context, index, _nodeFor(index)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A full-width setting: icon, title, explanation and its current value.
class TvSettingsTile extends StatelessWidget {
  const TvSettingsTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.value,
    this.toggle,
    this.badge,
    this.onPressed,
    this.focusNode,
    this.preferred = false,
    this.enabled = true,
    this.showChevron = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// The current value, shown on the right.
  final String? value;

  /// When set, a switch showing this state is drawn on the right.
  final bool? toggle;
  final String? badge;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool preferred;
  final bool enabled;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      preferred: preferred,
      enabled: enabled,
      onPressed: onPressed,
      semanticLabel: title,
      builder: (context, focused) => _TvFocusTile(
        focused: focused,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Opacity(
          opacity: enabled ? 1 : .5,
          child: Row(
            children: [
              Icon(icon,
                  size: 25,
                  color: focused ? TvColors.primary : TvColors.textMuted),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TvText.label.copyWith(
                              color: TvColors.text,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 10),
                          TvBadge(badge!),
                        ],
                      ],
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 5),
                      Text(
                        subtitle!,
                        maxLines: focused ? 4 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TvText.caption.copyWith(
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 18),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TvText.label.copyWith(
                      color: focused ? TvColors.primary : TvColors.textMuted,
                    ),
                  ),
                ),
              ],
              if (toggle != null) ...[
                const SizedBox(width: 18),
                TvSwitch(value: toggle!, focused: focused),
              ] else if (showChevron && onPressed != null) ...[
                const SizedBox(width: 8),
                Icon(Icons.chevron_right_rounded,
                    color: focused ? TvColors.text : TvColors.textDim),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A switch drawn for TV (the tile around it takes focus).
class TvSwitch extends StatelessWidget {
  const TvSwitch({super.key, required this.value, this.focused = false});

  final bool value;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value ? 'On' : 'Off',
          style: TvText.label.copyWith(
            color: value ? TvColors.primary : TvColors.textMuted,
          ),
        ),
        const SizedBox(width: 10),
        AnimatedContainer(
          duration: TvMetrics.focusDuration,
          width: 50,
          height: 28,
          padding: const EdgeInsets.all(3),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(
            color: value ? TvColors.primary : const Color(0xFF2E2E2E),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: value ? TvColors.onPrimary : TvColors.textMuted,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ],
    );
  }
}

/// A small label such as BETA: a solid chip, never an outline.
class TvBadge extends StatelessWidget {
  const TvBadge(this.label, {super.key, this.color = TvColors.primary});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2A2A),
        borderRadius: BorderRadius.circular(TvMetrics.badgeRadius),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: color,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          letterSpacing: .6,
        ),
      ),
    );
  }
}

/// The body of a wide focusable tile: a quiet fill at rest, a lifted fill with
/// the lime ring under focus.
class _TvFocusTile extends StatelessWidget {
  const _TvFocusTile({
    required this.focused,
    required this.padding,
    required this.child,
  });

  final bool focused;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: focused ? TvMetrics.wideFocusScale : 1,
      duration: TvMetrics.focusDuration,
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: TvMetrics.focusDuration,
        curve: Curves.easeOutCubic,
        padding: padding,
        decoration: BoxDecoration(
          color: focused ? TvColors.cardFocused : TvColors.card,
          borderRadius: BorderRadius.circular(TvMetrics.radius),
        ),
        foregroundDecoration: tvFocusRing(focused),
        child: child,
      ),
    );
  }
}

/// The small square that holds a row's icon or number.
class TvGlyphTile extends StatelessWidget {
  const TvGlyphTile({super.key, required this.child, this.size = 42});

  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFF262626),
        borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
      ),
      child: child,
    );
  }
}

/// Clips a poster grid above and below only, so a focused poster in the first
/// or last column can grow past the page column without losing its ring.
class TvGridClip extends StatelessWidget {
  const TvGridClip({super.key, required this.child});

  /// The grid; it must not clip itself.
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ClipRect(clipper: const _TvGridClipper(), child: child);
}

class _TvGridClipper extends CustomClipper<Rect> {
  const _TvGridClipper();

  static const _overhang = 16.0;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-_overhang, 0, size.width + _overhang, size.height);

  @override
  bool shouldReclip(_TvGridClipper oldClipper) => false;
}

/// A list row: cloud files, providers, supporters.
class TvListRow extends StatelessWidget {
  const TvListRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailingIcon,
    this.onPressed,
    this.onLongPress,
    this.focusNode,
    this.preferred = false,
    this.autofocus = false,
    this.enabled = true,
    this.leading,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final IconData? trailingIcon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final FocusNode? focusNode;
  final bool preferred;
  final bool autofocus;
  final bool enabled;

  /// Replaces the icon tile (for example an avatar).
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      preferred: preferred,
      autofocus: autofocus,
      enabled: enabled,
      onPressed: onPressed,
      onLongPress: onLongPress,
      semanticLabel: title,
      builder: (context, focused) => _TvFocusTile(
        focused: focused,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          children: [
            leading ??
                TvGlyphTile(
                  child: Icon(icon,
                      size: 22,
                      color: focused ? TvColors.primary : TvColors.textMuted),
                ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TvText.label.copyWith(color: TvColors.text),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TvText.caption,
                    ),
                  ],
                ],
              ),
            ),
            if (trailingIcon != null) ...[
              const SizedBox(width: 12),
              Icon(trailingIcon,
                  color: focused ? TvColors.primary : TvColors.textDim),
            ],
          ],
        ),
      ),
    );
  }
}

/// A calm card for messages and empty states.
class TvMessage extends StatelessWidget {
  const TvMessage({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 46, color: TvColors.primary),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style: TvText.section.copyWith(fontSize: 21)),
            if (message != null) ...[
              const SizedBox(height: 8),
              Text(message!, textAlign: TextAlign.center, style: TvText.body),
            ],
            if (action != null) ...[
              const SizedBox(height: 20),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// A focusable information card, so text below the fold can be reached and
/// scrolled to with the remote.
class TvInfoCard extends StatelessWidget {
  const TvInfoCard({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.focusNode,
  });

  final IconData icon;
  final String title;
  final String text;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      focusNode: focusNode,
      semanticLabel: title,
      builder: (context, focused) => _TvFocusTile(
        focused: focused,
        padding: const EdgeInsets.all(18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 22, color: TvColors.primary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TvText.label.copyWith(color: TvColors.text)),
                  const SizedBox(height: 4),
                  Text(text, style: TvText.caption.copyWith(height: 1.45)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A TV list dialog: returns the chosen value, or null on Back.
Future<T?> showTvOptionsDialog<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  T? selected,
}) {
  return showDialog<T>(
    context: context,
    builder: (dialogContext) {
      final height = MediaQuery.sizeOf(dialogContext).height;
      return TvHeldKeyGuard(
        child: Dialog(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 460, maxHeight: height * .8),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(title, style: TvText.section),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      children: [
                        for (final (value, label) in options)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: _TvOptionRow(
                              label: label,
                              selected: value == selected,
                              autofocus: value == selected ||
                                  (selected == null &&
                                      value == options.first.$1),
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(value),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// One choice in [showTvOptionsDialog]: plain text at rest, solid lime under
/// focus, with a check on the current value.
class _TvOptionRow extends StatelessWidget {
  const _TvOptionRow({
    required this.label,
    required this.selected,
    required this.autofocus,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final bool autofocus;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      autofocus: autofocus,
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, focused) {
        final color = focused
            ? TvColors.onPrimary
            : selected
                ? TvColors.primary
                : TvColors.text;
        return AnimatedContainer(
          duration: TvMetrics.focusDuration,
          curve: Curves.easeOutCubic,
          constraints:
              const BoxConstraints(minHeight: TvMetrics.controlHeight),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: focused ? TvColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(TvMetrics.controlRadius),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TvText.control.copyWith(color: color),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 12),
                Icon(Icons.check_rounded, size: 24, color: color),
              ],
            ],
          ),
        );
      },
    );
  }
}
