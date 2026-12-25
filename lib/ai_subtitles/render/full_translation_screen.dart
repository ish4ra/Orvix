import 'package:flutter/widgets.dart';

import '../../tv/tv_theme.dart';
import '../../tv/tv_widgets.dart';
import 'full_translation_hold.dart';

/// What a player shows while the whole subtitle is translated: how far it is,
/// and the choice to start now or to leave.
///
/// It covers the player and keeps the remote's focus to itself.
class FullTranslationScreen extends StatelessWidget {
  const FullTranslationScreen({
    super.key,
    required this.hold,
    required this.title,
  });

  final FullTranslationHold hold;
  final String title;

  @override
  Widget build(BuildContext context) => FocusScope(
        debugLabel: 'FullTranslation',
        child: GestureDetector(
          // Taps next to the buttons are not for the player underneath.
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          onDoubleTap: () {},
          child: ColoredBox(
            color: TvColors.background,
            child: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: ListenableBuilder(
                      listenable: hold,
                      builder: (context, _) => _content(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _content() {
    final progress = hold.progress;
    final provider = progress.provider;
    final detail = progress.detail;
    final share = progress.isReading
        ? progress.readShare
        : progress.total == 0
            ? null
            : progress.translated / progress.total;
    return DefaultTextStyle(
      style: TvText.body,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TvText.caption,
          ),
          const SizedBox(height: 8),
          Semantics(
            liveRegion: progress.isStopped,
            child: Text(
              progress.headline,
              key: const ValueKey('full-translation-headline'),
              style: TvText.section,
            ),
          ),
          if (!progress.isStopped || progress.total > 0) ...[
            const SizedBox(height: 16),
            _Bar(share: share ?? 0),
          ],
          const SizedBox(height: 12),
          if (detail != null)
            Text(
              detail,
              key: const ValueKey('full-translation-detail'),
              style: TvText.caption,
            ),
          if (hold.isSlow && !progress.isStopped)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'This takes longer than usual. You can start now; the rest '
                'is translated while you watch.',
                key: ValueKey('full-translation-slow'),
                style: TvText.caption,
              ),
            ),
          if (provider != null && !progress.isStopped)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Translated by $provider',
                key: const ValueKey('full-translation-provider'),
                style: TvText.caption.copyWith(color: TvColors.textDim),
              ),
            ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              TvButton(
                key: const ValueKey('full-translation-play'),
                label: progress.isStopped && progress.translated > 0
                    ? 'Play with what\'s ready'
                    : 'Play now',
                autofocus: true,
                onPressed: hold.playNow,
              ),
              TvButton(
                key: const ValueKey('full-translation-cancel'),
                label: 'Cancel',
                onPressed: hold.cancel,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A slim lime bar on a grey track.
class _Bar extends StatelessWidget {
  const _Bar({required this.share});

  final double share;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: SizedBox(
          height: 4,
          width: double.infinity,
          child: ColoredBox(
            color: TvColors.borderStrong,
            child: AnimatedFractionallySizedBox(
              key: const ValueKey('full-translation-bar'),
              duration: const Duration(milliseconds: 250),
              alignment: Alignment.centerLeft,
              widthFactor: share.clamp(0.0, 1.0),
              child: const ColoredBox(color: TvColors.primary),
            ),
          ),
        ),
      );
}
