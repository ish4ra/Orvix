import 'package:flutter/widgets.dart';

/// The Orvix lockup on Android TV: the official logo, whole and unaltered,
/// with the wordmark beside it.
class TvOrvixBrand extends StatelessWidget {
  const TvOrvixBrand({
    super.key,
    required this.logoSize,
    this.showWordmark = true,
  });

  /// Width and height of the logo. The wordmark scales with it.
  final double logoSize;
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Orvix',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
            'assets/branding/orvix_logo.webp',
            width: logoSize,
            height: logoSize,
            fit: BoxFit.contain,
            // Averages when shrinking, so the thin edge of the plate stays a
            // line; high breaks it into dots at this size.
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) => SizedBox.square(dimension: logoSize),
          ),
          if (showWordmark) ...[
            SizedBox(width: logoSize * .2),
            Text(
              'orvix',
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: const Color(0xFFEEFFD3),
                fontSize: logoSize * .55,
                fontWeight: FontWeight.w800,
                letterSpacing: -logoSize * .014,
                height: 1,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
