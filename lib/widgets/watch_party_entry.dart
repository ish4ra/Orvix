import 'package:flutter/material.dart';

import '../models/media_item.dart';
import '../screens/watch_party_screen.dart';
import '../services/watch_party/watch_party_feature.dart';
import '../services/watch_party/watch_party_service.dart';
import '../services/watch_party/watch_party_session.dart';
import '../services/watch_party/watch_party_text.dart';
import '../tv/tv_theme.dart';
import '../tv/tv_widgets.dart';

// Ways into Watch Party: the Settings entry and the navigation's room
// indicators. Each one builds nothing of Watch Party while the feature is off.

const _lime = Color(0xFFB9FF45);
const _softLime = Color(0xFFCBFF75);
const _mutedGreen = Color(0xFF426B2E);
const _card = Color(0xFF0D120E);
const _iconWell = Color(0xFF263B18);
const _text = Color(0xFFEAF5DF);
const _muted = Color(0xFF9CA99E);
const _amber = Color(0xFFFFC56B);

/// Rebuilds [builder] with the room this device is in. The session is null
/// without a room, once the room has ended, and always while Watch Party is
/// off.
class WatchPartyActiveRoom extends StatelessWidget {
  const WatchPartyActiveRoom({super.key, required this.builder});

  final Widget Function(BuildContext context, WatchPartySession? session)
      builder;

  @override
  Widget build(BuildContext context) {
    if (!WatchPartyFeature.enabled) return builder(context, null);
    return ValueListenableBuilder<WatchPartySession?>(
      valueListenable: WatchPartyService.instance.session,
      builder: (context, session, _) {
        if (session == null) return builder(context, null);
        return ListenableBuilder(
          listenable: session,
          builder: (context, _) =>
              builder(context, session.isEnded ? null : session),
        );
      },
    );
  }
}

/// What the room indicators say, for people using a screen reader.
String _roomDescription(WatchPartySession session) {
  final status = WatchPartyText.liveStatus(session.connection);
  return 'Watch Party room ${session.room.formattedCode}. $status. '
      '${WatchPartyText.role(session)}. ${WatchPartyText.people(session)}. '
      'Open the room.';
}

/// "Live · Host · 3 of 10" (with " people" when [people]), or only the
/// trouble while the room is not live.
String _statusLine(WatchPartySession session, {bool people = false}) {
  if (!WatchPartyText.isLive(session.connection)) {
    return WatchPartyText.liveStatus(session.connection);
  }
  return 'Live · ${WatchPartyText.role(session)} · '
      '${session.roster.participants.length} of '
      '${session.room.maxParticipants}${people ? ' people' : ''}';
}

/// The way into Watch Party from Settings. Shows the room this device is in,
/// if any. Settings only builds it when the feature is on.
class WatchPartyEntry extends StatelessWidget {
  const WatchPartyEntry({
    super.key,
    this.onOpenMedia,
    this.onOpen,
    this.tv = false,
  });

  final Future<void> Function(MediaItem item)? onOpenMedia;

  /// Shows Watch Party's own navigation destination. Without it the entry
  /// opens the room screen on top of Settings.
  final VoidCallback? onOpen;
  final bool tv;

  static const _idle =
      'Watch a movie or episode in sync with friends, each from your own source.';

  void _open(BuildContext context) {
    final open = onOpen;
    if (open != null) {
      open();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WatchPartyScreen(onOpenMedia: onOpenMedia),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return WatchPartyActiveRoom(
      builder: (context, session) => _tile(context, session),
    );
  }

  Widget _tile(BuildContext context, WatchPartySession? session) {
    final subtitle = session == null
        ? _idle
        : 'In room ${session.room.formattedCode} · '
            '${session.roster.participants.length} of '
            '${session.room.maxParticipants} people';
    if (tv) {
      return TvSettingsTile(
        key: const ValueKey('watch-party-entry'),
        icon: Icons.groups_outlined,
        title: 'Watch Party',
        subtitle: subtitle,
        value: session == null ? null : 'Open room',
        onPressed: () => _open(context),
      );
    }
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF0D120E),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF263827)),
      ),
      child: Row(
        children: [
          const Icon(Icons.groups_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Watch Party',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  style:
                      const TextStyle(color: Color(0xFF9CA99E), height: 1.45),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            key: const ValueKey('watch-party-entry'),
            onPressed: () => _open(context),
            child: Text(session == null ? 'Open' : 'Open room'),
          ),
        ],
      ),
    );
  }
}

/// The room's state as a dot: lime while live, amber while (re)connecting.
class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.live, this.size = 8});

  final bool live;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = live ? _lime : _amber;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: .55), blurRadius: 6),
        ],
      ),
    );
  }
}

/// A surface that opens the room: pointer, keyboard (Enter or Space once
/// focused with Tab) and screen readers. Focus draws a lime outline.
class _OpenRoomSurface extends StatefulWidget {
  const _OpenRoomSurface({
    super.key,
    required this.session,
    required this.onOpen,
    required this.radius,
    required this.child,
    this.tooltip = false,
  });

  final WatchPartySession session;
  final VoidCallback onOpen;
  final double radius;
  final Widget child;

  /// Whether hovering shows the room details (for the icon-only rail).
  final bool tooltip;

  @override
  State<_OpenRoomSurface> createState() => _OpenRoomSurfaceState();
}

class _OpenRoomSurfaceState extends State<_OpenRoomSurface> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    Widget surface = Material(
      color: _card,
      borderRadius: radius,
      child: InkWell(
        onTap: widget.onOpen,
        onFocusChange: (focused) => setState(() => _focused = focused),
        borderRadius: radius,
        focusColor: _softLime.withValues(alpha: .10),
        hoverColor: _softLime.withValues(alpha: .06),
        splashColor: _lime.withValues(alpha: .12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: _focused ? _lime : _mutedGreen,
              width: _focused ? 2 : 1,
            ),
          ),
          child: ExcludeSemantics(child: widget.child),
        ),
      ),
    );
    surface = Semantics(
      button: true,
      label: _roomDescription(widget.session),
      child: surface,
    );
    if (!widget.tooltip) return surface;
    final session = widget.session;
    return Tooltip(
      message: 'Watch Party · ${session.room.formattedCode}\n'
          '${_statusLine(session, people: true)}',
      excludeFromSemantics: true,
      child: surface,
    );
  }
}

/// The room this device is in, at the foot of the desktop navigation rail.
/// Nothing without a room. Selecting it opens Watch Party.
class WatchPartyRailIndicator extends StatelessWidget {
  const WatchPartyRailIndicator({
    super.key,
    required this.extended,
    required this.onOpen,
    this.hidden = false,
  });

  /// Whether the rail shows labels, leaving room for the code.
  final bool extended;

  /// Set while Watch Party itself is on screen, which says the same.
  final bool hidden;
  final VoidCallback onOpen;

  /// Width of the extended pill: the extended rail less its margins.
  static const extendedWidth = 202.0;
  static const compactSize = 56.0;

  @override
  Widget build(BuildContext context) {
    return WatchPartyActiveRoom(
      builder: (context, session) {
        if (session == null || hidden) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 16),
          child: extended ? _extended(session) : _compact(session),
        );
      },
    );
  }

  Widget _extended(WatchPartySession session) {
    final live = WatchPartyText.isLive(session.connection);
    return SizedBox(
      width: extendedWidth,
      child: _OpenRoomSurface(
        key: const ValueKey('watch-party-rail-indicator'),
        session: session,
        onOpen: onOpen,
        radius: 16,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _StatusDot(live: live, size: 7),
                        const SizedBox(width: 6),
                        Text(
                          'WATCH PARTY',
                          maxLines: 1,
                          style: TextStyle(
                            color: live ? _lime : _amber,
                            fontSize: 10.5,
                            height: 1.2,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      session.room.formattedCode,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: const TextStyle(
                        color: _text,
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _statusLine(session),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 18, color: _muted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _compact(WatchPartySession session) {
    return SizedBox.square(
      dimension: compactSize,
      child: _OpenRoomSurface(
        key: const ValueKey('watch-party-rail-indicator'),
        session: session,
        onOpen: onOpen,
        radius: 16,
        tooltip: true,
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.groups_rounded, size: 20, color: _lime),
                  const SizedBox(height: 2),
                  Text(
                    '${session.roster.participants.length}',
                    style: const TextStyle(
                      color: _text,
                      fontSize: 11,
                      height: 1.1,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 7,
              right: 7,
              child: _StatusDot(
                live: WatchPartyText.isLive(session.connection),
                size: 7,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The room this device is in, docked above the phone navigation bar like a
/// mini player. Nothing without a room. Tapping it opens Watch Party.
class WatchPartyRoomBar extends StatelessWidget {
  const WatchPartyRoomBar({
    super.key,
    required this.onOpen,
    this.hidden = false,
  });

  final VoidCallback onOpen;

  /// Set while Watch Party itself is on screen, which says the same.
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    return WatchPartyActiveRoom(
      builder: (context, session) {
        final visible = session != null && !hidden;
        return AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child:
              visible ? _bar(session) : const SizedBox(width: double.infinity),
        );
      },
    );
  }

  Widget _bar(WatchPartySession session) {
    final live = WatchPartyText.isLive(session.connection);
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFF1B2A1C))),
      ),
      child: Material(
        color: _card,
        child: Semantics(
          button: true,
          label: _roomDescription(session),
          child: InkWell(
            key: const ValueKey('watch-party-room-bar'),
            onTap: onOpen,
            splashColor: _lime.withValues(alpha: .12),
            child: ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 9, 10, 9),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 36,
                      child: Stack(
                        children: [
                          Container(
                            decoration: const BoxDecoration(
                              color: _iconWell,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: const Icon(Icons.groups_rounded,
                                size: 19, color: _lime),
                          ),
                          Positioned(
                            top: 1,
                            right: 1,
                            child: _StatusDot(live: live, size: 8),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Watch Party · ${session.room.formattedCode}',
                            key: const ValueKey('watch-party-room-bar-title'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: _text,
                              fontSize: 14,
                              height: 1.25,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _statusLine(session, people: true),
                            key: const ValueKey('watch-party-room-bar-status'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: live ? _muted : _amber,
                              fontSize: 12,
                              height: 1.25,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'Open',
                      style: TextStyle(
                        color: _lime,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        size: 20, color: _lime),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Watch Party's row in the phone's More menu, saying which room this device
/// is in, if any.
class WatchPartyMoreTile extends StatelessWidget {
  const WatchPartyMoreTile({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return WatchPartyActiveRoom(
      builder: (context, session) => ListTile(
        key: const ValueKey('more-watch-party'),
        leading: const Icon(Icons.groups_rounded, color: _lime),
        title: const Text('Watch Party'),
        subtitle: Text(
          session == null
              ? 'Watch in sync with friends'
              : 'In room ${session.room.formattedCode} · '
                  '${WatchPartyText.liveStatus(session.connection)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: session == null
            ? null
            : _StatusDot(live: WatchPartyText.isLive(session.connection)),
        onTap: onTap,
      ),
    );
  }
}

/// On the Android TV menu's Watch Party entry: how many people are in the
/// room this device is in. Nothing without a room. Drawn only; the entry
/// itself takes focus and OK opens the room.
class WatchPartyNavBadge extends StatelessWidget {
  const WatchPartyNavBadge({super.key, required this.focused});

  /// Whether the remote is on the entry (a solid lime pill).
  final bool focused;

  @override
  Widget build(BuildContext context) {
    return WatchPartyActiveRoom(
      builder: (context, session) {
        if (session == null) return const SizedBox.shrink();
        final fill = WatchPartyText.isLive(session.connection)
            ? TvColors.primary
            : _amber;
        final count = session.roster.participants.length;
        return Semantics(
          label: '${WatchPartyText.liveStatus(session.connection)} room, '
              '$count ${count == 1 ? 'person' : 'people'}',
          child: Container(
            key: const ValueKey('watch-party-nav-badge'),
            height: 18,
            constraints: const BoxConstraints(minWidth: 18),
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: focused ? TvColors.onPrimary : fill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: focused ? fill : TvColors.canvas,
                width: 1.5,
              ),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(
                '$count',
                style: TextStyle(
                  color: focused ? fill : TvColors.onPrimary,
                  fontSize: 10.5,
                  height: 1,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Under the Android TV menu's Watch Party label while the menu is open:
/// "Live · ABCD-EFGH". Nothing without a room.
class WatchPartyNavCaption extends StatelessWidget {
  const WatchPartyNavCaption({super.key, required this.focused});

  final bool focused;

  @override
  Widget build(BuildContext context) {
    return WatchPartyActiveRoom(
      builder: (context, session) {
        if (session == null) return const SizedBox.shrink();
        final live = WatchPartyText.isLive(session.connection);
        return Padding(
          key: const ValueKey('watch-party-nav-caption'),
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            live
                ? 'Live · ${session.room.formattedCode}'
                : WatchPartyText.liveStatus(session.connection),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: focused
                  ? TvColors.onPrimary
                  : live
                      ? TvColors.primary
                      : _amber,
              fontSize: 11.5,
              height: 1.15,
              letterSpacing: .2,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      },
    );
  }
}
