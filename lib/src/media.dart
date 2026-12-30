import 'dart:async';
import 'dart:ui' show ImageFilter, TileMode;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'design.dart';

// The backend's signed HLS endpoint has no .m3u8 suffix, so Android cannot
// infer the media source type from its URI. Keep the signed URI unchanged.
VideoFormat? videoFormatHint(Uri uri) =>
    uri.path.toLowerCase().endsWith('.m3u8') ||
        uri.path.endsWith('/skit/media/play')
    ? VideoFormat.hls
    : null;

Future<void> initializeVideo(
  VideoPlayerController controller, {
  Future<void>? cancelled,
}) {
  final ready = controller.initialize();
  return (cancelled == null ? ready : Future.any([ready, cancelled])).timeout(
    const Duration(seconds: 15),
  );
}

Future<void> releaseVideo(VideoPlayerController controller) async {
  // Failed native creation can leave the plugin's creation completer pending.
  try {
    await controller.dispose().timeout(const Duration(seconds: 1));
  } catch (_) {
    // Disposal continues independently if the native reply arrives late.
  }
}

Duration bufferedAhead(VideoPlayerValue value) {
  var end = value.position;
  for (final range in value.buffered) {
    if (range.start <= value.position && range.end > end) end = range.end;
  }
  return end - value.position;
}

/// Android can stay buffering with seconds of data queued and no error.
/// Check position independently of player events, which can also stop.
Timer watchPlayback(
  VideoPlayerController controller, {
  required bool Function() shouldPlay,
  required VoidCallback onStalled,
  bool recovering = false,
  VoidCallback? onStable,
}) {
  const interval = Duration(milliseconds: 500);
  Duration? position;
  var bufferedEnd = Duration.zero;
  var starved = Duration.zero;
  var stalled = Duration.zero;
  var nudged = false;
  var advancing = Duration.zero;
  return Timer.periodic(interval, (timer) async {
    final value = controller.value;
    if (!shouldPlay() ||
        !value.isInitialized ||
        value.hasError ||
        value.isCompleted ||
        (!value.isBuffering && !value.isPlaying)) {
      position = null;
      advancing = Duration.zero;
      return;
    }
    // A seek updates the reported position even if decoding never resumes.
    if (position == null ||
        (value.position - position!).abs() > const Duration(milliseconds: 50)) {
      // Require six seconds of progress before allowing another rebuild.
      if (recovering && position != null && value.position > position!) {
        if (stalled < const Duration(seconds: 2)) {
          advancing += stalled + interval;
        }
        if (advancing >= const Duration(seconds: 6)) {
          recovering = false;
          onStable?.call();
        }
      } else {
        advancing = Duration.zero;
      }
      position = value.position;
      bufferedEnd = value.position;
      starved = Duration.zero;
      stalled = Duration.zero;
      nudged = false;
      return;
    }
    stalled += interval;
    if (stalled >= const Duration(seconds: 2)) advancing = Duration.zero;
    final ahead = bufferedAhead(value);
    final end = value.position + ahead;
    // Let Media3 refill its recovery buffer before attempting a seek.
    final queued = ahead >= const Duration(milliseconds: 1500);
    // Keep the in-flight segment and decoder through a short outage.
    if (!recovering &&
        value.isBuffering &&
        value.position > Duration.zero &&
        !queued &&
        end <= bufferedEnd) {
      starved += interval;
    } else {
      starved = Duration.zero;
    }
    bufferedEnd = end;
    if (!queued) {
      final timeout = value.isBuffering ? 10 : 16;
      if (starved < const Duration(seconds: 5) &&
          stalled < Duration(seconds: timeout)) {
        return;
      }
    } else if (nudged) {
      if (stalled < const Duration(seconds: 2)) return;
    } else {
      // Give a replacement decoder time to resume before nudging it again.
      if (stalled <
          Duration(seconds: recovering && !value.isBuffering ? 8 : 2)) {
        return;
      }
      // Seeking to the exact same millisecond can be a no-op in Media3.
      nudged = true;
      stalled = Duration.zero;
      try {
        await controller.seekTo(
          value.position + const Duration(milliseconds: 1),
        );
        if (timer.isActive && shouldPlay() && !controller.value.isCompleted) {
          await controller.play();
        }
        return;
      } catch (_) {
        if (!timer.isActive || !shouldPlay()) return;
      }
    }
    timer.cancel();
    onStalled();
  });
}

/// A view of a shared decoder; ownership belongs to the home video pool.
class PreviewVideo extends StatelessWidget {
  const PreviewVideo({
    super.key,
    required this.source,
    required this.poster,
    this.fullscreen = false,
    required this.controller,
  });
  final String source, poster;
  final bool fullscreen;
  final VideoPlayerController? controller;
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Stack(
      fit: StackFit.expand,
      children: [
        // This same poster expands from the Next card to full screen. Keep a
        // stable image cache key throughout that size animation.
        if (controller == null)
          DecoratedBox(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -.4),
                radius: .95,
                colors: [Color(0xff302f34), canvasColor],
              ),
            ),
            child: Art(
              poster,
              decodeToDisplaySize: false,
              placeholderColor: Colors.transparent,
              fallback: const SizedBox.shrink(),
              eager: true,
            ),
          )
        else
          VideoCover(controller: controller!, fillPortrait: fullscreen),
        if (fullscreen && controller != null && !kIsWeb)
          for (final top in [true, false])
            _PreviewEdge(
              top: top,
              child: VideoCover(controller: controller!, fillPortrait: true),
            ),
      ],
    ),
  );
}

// Fade a blurred copy of the same texture over just the two edge strips.
class _PreviewEdge extends StatelessWidget {
  const _PreviewEdge({required this.top, required this.child});
  final bool top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final edge = top ? Alignment.topCenter : Alignment.bottomCenter;
    final fade = LinearGradient(
      begin: edge,
      end: -edge,
      colors: const [Colors.white, Colors.white, Colors.transparent],
      stops: [0, top ? .21 : .08, 1],
    );
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (_, bounds) => Align(
          alignment: edge,
          child: SizedBox(
            height: bounds.maxHeight * (top ? .22 : .30),
            child: ClipRect(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: fade.createShader,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: 10,
                    sigmaY: 10,
                    tileMode: TileMode.clamp,
                  ),
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: edge,
                      minHeight: bounds.maxHeight,
                      maxHeight: bounds.maxHeight,
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class VideoCover extends StatelessWidget {
  const VideoCover({
    super.key,
    required this.controller,
    this.fillPortrait = false,
  });
  final bool fillPortrait;
  final VideoPlayerController controller;
  @override
  Widget build(BuildContext context) => ClipRect(
    child: ColoredBox(
      color: Colors.black,
      child: FittedBox(
        fit: fillPortrait && controller.value.aspectRatio < 1
            ? BoxFit.cover
            : BoxFit.contain,
        child: SizedBox(
          width: controller.value.size.width,
          height: controller.value.size.height,
          child: VideoPlayer(controller),
        ),
      ),
    ),
  );
}
