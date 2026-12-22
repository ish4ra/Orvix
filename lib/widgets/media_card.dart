import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../desktop/desktop_style.dart';
import '../desktop/desktop_widgets.dart';
import '../models/media_item.dart';
import '../services/platform_profile.dart';

class MediaCard extends StatefulWidget {
  const MediaCard({
    super.key,
    required this.item,
    required this.onTap,
    this.width = 150,
    this.focusNode,
    this.autofocus = false,
    this.compact = false,
    this.focusScale = 1.035,
    this.onFocusChanged,
    this.onPreview,
  });

  final MediaItem item;
  final VoidCallback onTap;
  final double width;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool compact;
  final double focusScale;
  final ValueChanged<bool>? onFocusChanged;
  final VoidCallback? onPreview;

  /// Height of the desktop card at [width] with two title lines, in the
  /// user's text size.
  static double desktopHeight(BuildContext context, double width) =>
      width / .675 + 14 + MediaQuery.textScalerOf(context).scale(50);

  @override
  State<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<MediaCard> {
  bool _focused = false;
  bool _hovered = false;

  void _onFocusChanged(bool focused) {
    if (_focused != focused && mounted) {
      setState(() => _focused = focused);
    }
    widget.onFocusChanged?.call(focused);
    if (focused) {
      widget.onPreview?.call();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          alignment: .45,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (PlatformProfile.isDesktop) return _buildDesktop(context);
    final poster = widget.item.poster;
    final focusColor = Theme.of(context).colorScheme.primary;

    return MouseRegion(
      onEnter: (_) => widget.onPreview?.call(),
      child: AnimatedScale(
      scale: _focused ? widget.focusScale : 1,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      child: SizedBox(
        width: widget.width,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = widget.compact || constraints.maxWidth < 132;
            final radius = compact ? 10.0 : 14.0;
            final titleSize = compact ? 12.5 : 14.0;
            final detailSize = compact ? 10.5 : 12.0;

            return AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius + 3),
                border: Border.all(
                  color: _focused ? Colors.white : Colors.transparent,
                  width: _focused ? 3 : 0,
                ),
                boxShadow: _focused
                    ? [
                        BoxShadow(
                          color: focusColor.withValues(alpha: .28),
                          blurRadius: 18,
                          spreadRadius: 2,
                        ),
                      ]
                    : const [],
              ),
              padding: EdgeInsets.all(_focused ? 3 : 0),
              child: InkWell(
                focusNode: widget.focusNode,
                autofocus: widget.autofocus,
                canRequestFocus: true,
                borderRadius: BorderRadius.circular(radius),
                focusColor: Colors.transparent,
                onFocusChange: _onFocusChanged,
                onTap: widget.onTap,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: .675,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Container(
                              color: const Color(0xFF171A23),
                              child: poster == null || poster.isEmpty
                                  ? const Center(
                                      child: Icon(Icons.movie_outlined, size: 36),
                                    )
                                  : CachedNetworkImage(
                                      imageUrl: poster,
                                      fit: BoxFit.cover,
                                      alignment: Alignment.topCenter,
                                      fadeInDuration: Duration.zero,
                                      fadeOutDuration: Duration.zero,
                                      useOldImageOnUrlChange: true,
                                      memCacheWidth: (constraints.maxWidth *
                                              MediaQuery.devicePixelRatioOf(
                                                context,
                                              ))
                                          .round()
                                          .clamp(180, 720)
                                          .toInt(),
                                      placeholder: (_, __) => const DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: Color(0xFF151B16),
                                        ),
                                      ),
                                      errorWidget: (_, __, ___) => const Center(
                                        child: Icon(
                                          Icons.broken_image_outlined,
                                          size: 34,
                                        ),
                                      ),
                                    ),
                            ),
                            if (widget.item.isUpcoming)
                              Positioned(
                                top: 7,
                                left: 7,
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: compact ? 6 : 8,
                                    vertical: compact ? 3 : 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xE6191B24),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: focusColor),
                                  ),
                                  child: Text(
                                    'UPCOMING',
                                    style: TextStyle(
                                      color: focusColor,
                                      fontSize: compact ? 8 : 10,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: .5,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: compact ? 6 : 8),
                    Text(
                      widget.item.title,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: titleSize,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: compact ? 2 : 3),
                    Text(
                      [
                        widget.item.typeLabel,
                        if (widget.item.year != null) widget.item.year!,
                        if (widget.item.isUpcoming) 'Not released',
                      ].join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: detailSize,
                        height: 1.15,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
      ),
    );
  }

  /// The Windows and macOS card. The pointer lifts the poster a little, and
  /// keyboard focus adds a lime ring. The text below stays where it is.
  Widget _buildDesktop(BuildContext context) {
    final item = widget.item;
    final poster = item.poster?.trim() ?? '';
    return MouseRegion(
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onPreview?.call();
      },
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        width: widget.width,
        child: InkWell(
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: Colors.transparent,
          onFocusChange: _onFocusChanged,
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: .675,
                child: AnimatedScale(
                  scale: _hovered || _focused ? widget.focusScale : 1,
                  duration: DesktopMetrics.hoverDuration,
                  curve: Curves.easeOutCubic,
                  child: DesktopFocusRing(
                    focused: _focused,
                    child: ClipRRect(
                      borderRadius:
                          BorderRadius.circular(DesktopMetrics.radius),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: DesktopColors.placeholder),
                          if (poster.isEmpty)
                            const Icon(
                              Icons.movie_outlined,
                              size: 34,
                              color: DesktopColors.textDim,
                            )
                          else
                            LayoutBuilder(
                              builder: (context, constraints) =>
                                  CachedNetworkImage(
                                imageUrl: poster,
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter,
                                fadeInDuration: Duration.zero,
                                fadeOutDuration: Duration.zero,
                                useOldImageOnUrlChange: true,
                                memCacheWidth: (constraints.maxWidth *
                                        MediaQuery.devicePixelRatioOf(context))
                                    .round()
                                    .clamp(180, 720)
                                    .toInt(),
                                errorWidget: (_, __, ___) => const Icon(
                                  Icons.broken_image_outlined,
                                  size: 32,
                                  color: DesktopColors.textDim,
                                ),
                              ),
                            ),
                          if (item.isUpcoming)
                            Positioned(
                              top: 8,
                              left: 8,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xE6000000),
                                  borderRadius: BorderRadius.circular(
                                    DesktopMetrics.badgeRadius,
                                  ),
                                ),
                                child: Text(
                                  'UPCOMING',
                                  style: DesktopText.caption.copyWith(
                                    color: DesktopColors.primary,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: .4,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 11),
              Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: DesktopText.label.copyWith(fontSize: 13.5),
              ),
              const SizedBox(height: 3),
              Text(
                [
                  item.typeLabel,
                  if (item.year != null) item.year!,
                  if (item.isUpcoming) 'Not released',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DesktopText.caption.copyWith(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
