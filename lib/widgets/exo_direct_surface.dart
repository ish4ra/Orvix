import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// The native SurfaceView one ExoPlayer draws into with Direct video output.
///
/// The player controls stay in Flutter and are drawn above it. The view
/// takes no touches and no focus, so the remote keeps working as it does
/// with the texture.
class ExoDirectSurface extends StatelessWidget {
  const ExoDirectSurface({super.key, required this.playerId});

  static const viewType = 'orvix/exo_surface';

  /// Replaces the platform view, which only exists on Android.
  @visibleForTesting
  static WidgetBuilder? debugBuilder;

  final int playerId;

  @override
  Widget build(BuildContext context) {
    final debug = debugBuilder;
    if (debug != null) return debug(context);
    return IgnorePointer(
      child: ExcludeFocus(
        child: PlatformViewLink(
          viewType: viewType,
          surfaceFactory: (context, controller) => AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers:
                const <Factory<OneSequenceGestureRecognizer>>{},
            hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          ),
          onCreatePlatformView: (params) =>
              // Hybrid composition: the only mode that keeps a real
              // SurfaceView, which the TV can show as HDR.
              PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: viewType,
            layoutDirection: TextDirection.ltr,
            creationParams: <String, Object?>{'playerId': playerId},
            creationParamsCodec: const StandardMessageCodec(),
          )
                ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
                ..create(),
        ),
      ),
    );
  }
}
