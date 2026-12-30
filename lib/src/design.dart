import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:vector_graphics/vector_graphics.dart' show AssetBytesLoader;
import 'package:visibility_detector/visibility_detector.dart';
import 'glass.dart';

export 'glass.dart';

const ink = Color(0xfff7f7f8);
const canvasColor = Color(0xff09090b);
const spring = Cubic(.16, 1.08, .25, 1);
const arrive = Cubic(.16, .9, .22, 1);
const motion = Duration(milliseconds: 280);
const pageEnterMotion = Duration(milliseconds: 320);
const pageExitMotion = Duration(milliseconds: 240);
const contentSwitchMotion = Duration(milliseconds: 360);

/// Reuse static content for the duration of a route, tab or panel transition.
class TransitionSnapshot extends StatefulWidget {
  const TransitionSnapshot({
    super.key,
    this.page,
    this.routeSurface = false,
    required this.active,
    required this.child,
  });
  final int? page;
  final bool routeSurface;
  final bool active;
  final Widget child;

  @override
  State<TransitionSnapshot> createState() => _TransitionSnapshotState();
}

class _TransitionSnapshotState extends State<TransitionSnapshot> {
  late final controller = SnapshotController(allowSnapshotting: widget.active);

  @override
  void didUpdateWidget(TransitionSnapshot oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A rapid tab change can replace the page before the motion completes.
    if (widget.active && oldWidget.active && oldWidget.page != widget.page) {
      controller.clear();
    }
    controller.allowSnapshotting = widget.active;
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.routeSurface ? MediaQuery.of(context) : null;
    // Limit only the temporary route texture. Keep layout and image decoding native.
    final snapshot = SnapshotWidget(
      controller: controller,
      mode: SnapshotMode.permissive,
      child: media == null
          ? widget.child
          : MediaQuery(data: media, child: widget.child),
    );
    if (media == null) return snapshot;
    return MediaQuery(
      data: media.copyWith(
        devicePixelRatio: math.min(2.0, media.devicePixelRatio),
      ),
      child: snapshot,
    );
  }
}

// Keep the native routes in charge of focus, dismissal and interactive drags.
Future<T?> showReelDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = true,
}) => showDialog<T>(
  context: context,
  useRootNavigator: useRootNavigator,
  animationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: Duration(milliseconds: 260),
          reverseDuration: Duration(milliseconds: 200),
        ),
  builder: (context) => _overlayMotion(context, builder(context), sheet: false),
);

Widget _overlayMotion(
  BuildContext context,
  Widget child, {
  required bool sheet,
}) {
  final animation = MediaQuery.disableAnimationsOf(context)
      ? kAlwaysCompleteAnimation
      : ModalRoute.of(context)!.animation!;
  return AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (_, child) {
      final remaining = 1 - Curves.easeOut.transform(animation.value);
      return Transform.translate(
        offset: Offset(0, sheet ? 0 : 24 * remaining),
        child: Transform.scale(
          scale: 1 - (sheet ? .06 : .12) * remaining,
          alignment: sheet ? Alignment.bottomCenter : Alignment.center,
          child: child,
        ),
      );
    },
  );
}

Future<T?> showReelSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: .46),
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: motion,
              reverseDuration: Duration(milliseconds: 200),
            ),
      builder: (context) =>
          _overlayMotion(context, builder(context), sheet: true),
    );

/// A covered page recedes with the next route and returns along the same path.
class PageDepth extends StatelessWidget {
  const PageDepth({super.key, required this.secondary, required this.child});
  final Animation<double> secondary;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final clock = MediaQuery.disableAnimationsOf(context)
        ? kAlwaysDismissedAnimation
        : secondary;
    return AnimatedBuilder(
      animation: clock,
      child: child,
      builder: (_, child) {
        final depth = Curves.easeOutCubic.transform(clock.value);
        return Transform.translate(
          offset: Offset(0, depth * 8),
          child: Transform.scale(scale: 1 - depth * .028, child: child),
        );
      },
    );
  }
}

/// Keep each header close to the status bar without entering its safe area.
double pageTop(BuildContext context) => MediaQuery.paddingOf(context).top + 12;

TextStyle playLabel(double size) => TextStyle(
  fontFamily: 'Roboto',
  fontFamilyFallback: const ['Poppins'],
  fontSize: size,
  fontWeight: FontWeight.w600,
  height: 18 / 16,
  color: canvasColor,
);

TextStyle poppins(
  double size, {
  FontWeight weight = FontWeight.w400,
  Color color = ink,
  double height = 1,
}) => TextStyle(
  fontFamily: 'Poppins',
  fontSize: size,
  fontWeight: weight,
  color: color,
  height: height,
  letterSpacing: 0,
);

TextStyle type(
  double size, {
  double weight = 400,
  Color color = ink,
  double height = 1,
  double spacing = 0,
  double slant = 0,
  double flare = 0,
  double volume = 0,
}) => TextStyle(
  fontFamily: 'Commissioner',
  fontSize: size,
  color: color,
  height: height,
  letterSpacing: spacing,
  // Weight comes from the variable axis; avoid synthetic bold on the font face.
  fontWeight: FontWeight.normal,
  fontVariations: [
    FontVariation('wght', weight),
    FontVariation('slnt', slant),
    FontVariation('FLAR', flare),
    FontVariation('VOLM', volume),
  ],
);

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();
  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class Art extends StatefulWidget {
  static bool hasPreview(String url) {
    // A returning Hero remounts its source. Reuse bundled posters immediately
    // as well as network covers, without starting offscreen image loads.
    if (!url.startsWith('http')) {
      return PaintingBinding.instance.imageCache.containsKey(
        AssetBundleImageKey(bundle: rootBundle, name: 'assets/$url', scale: 1),
      );
    }
    final provider = _ArtState.readyNetworkArt[url];
    return provider != null &&
        PaintingBinding.instance.imageCache.containsKey(provider);
  }

  const Art(
    this.name, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.scale = 1,
    this.radius = 0,
    this.decodeToDisplaySize = true,
    this.eager = false,
    this.previewFromCache = false,
    this.cachedOnly = false,
    this.placeholderColor = const Color(0xff202722),
    this.fallback,
  });
  final String name;
  final Color placeholderColor;
  final Widget? fallback;
  final double? width, height;
  final double scale, radius;
  final BoxFit fit;
  final Alignment alignment;

  /// Disable for artwork whose bounds continuously animate through many sizes.
  final bool decodeToDisplaySize;
  final bool eager, previewFromCache, cachedOnly;

  @override
  State<Art> createState() => _ArtState();
}

class _ArtState extends State<Art> with SingleTickerProviderStateMixin {
  static bool visibilityCallbacksConfigured = false;
  static final readyNetworkArt = <String, ImageProvider>{};
  bool visible = false;
  bool revealScheduled = false;
  int imageVersion = 0;
  late final AnimationController revealController;
  late final CurvedAnimation reveal;
  late final Animation<double> revealScale;

  @override
  void initState() {
    super.initState();
    revealController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    reveal = CurvedAnimation(
      parent: revealController,
      curve: Curves.easeOutCubic,
    );
    revealScale = Tween<double>(begin: 1.035, end: 1).animate(reveal);
    if (!visibilityCallbacksConfigured) {
      // Report the first visible frame without a timer or a half-second delay.
      VisibilityDetectorController.instance.updateInterval = Duration.zero;
      visibilityCallbacksConfigured = true;
    }
  }

  @override
  void didUpdateWidget(covariant Art oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name) {
      imageVersion++;
      visible = false;
      revealScheduled = false;
      revealController.reset();
    }
  }

  @override
  void dispose() {
    reveal.dispose();
    revealController.dispose();
    super.dispose();
  }

  void showImage() {
    if (mounted && !visible) setState(() => visible = true);
  }

  void startReveal() {
    if (revealScheduled) return;
    revealScheduled = true;
    final version = imageVersion;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !revealScheduled || version != imageVersion) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        revealController.value = 1;
      } else {
        revealController.forward();
      }
    });
  }

  Widget revealFrame(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (frame != null) startReveal();
    return ColoredBox(
      color: widget.placeholderColor,
      child: FadeTransition(
        opacity: reveal,
        child: ScaleTransition(scale: revealScale, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(widget.radius),
    child: SizedBox(
      width: widget.width,
      height: widget.height,
      child: Transform.scale(
        scale: widget.scale,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Keep unconstrained artwork's intrinsic size. Scrollable artwork
            // with known bounds waits until it intersects every viewport.
            if (widget.eager ||
                (widget.previewFromCache && Art.hasPreview(widget.name)) ||
                visible ||
                Scrollable.maybeOf(context) == null ||
                !constraints.isTight) {
              return image(context);
            }
            return VisibilityDetector(
              key: ValueKey((this, widget.name)),
              onVisibilityChanged: (info) {
                if (info.visibleFraction > 0) showImage();
              },
              child: ColoredBox(color: widget.placeholderColor),
            );
          },
        ),
      ),
    ),
  );

  Widget image(BuildContext context) => widget.name.isEmpty
      ? ColoredBox(color: widget.placeholderColor, child: widget.fallback)
      : widget.name.startsWith('http')
      ? widget.cachedOnly
            ? readyNetworkArt[widget.name] == null
                  ? ColoredBox(color: widget.placeholderColor)
                  : Image(
                      image: readyNetworkArt[widget.name]!,
                      fit: widget.fit,
                      alignment: widget.alignment,
                      excludeFromSemantics: true,
                    )
            : LayoutBuilder(
                builder: (context, box) {
                  final provider = artNetworkProvider(
                    widget.name,
                    width: box.maxWidth,
                    height: box.maxHeight,
                    devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                    scale: widget.scale,
                    fit: widget.fit,
                    decodeToDisplaySize: widget.decodeToDisplaySize,
                  );
                  final bounded = box.hasBoundedWidth && box.hasBoundedHeight;
                  final preview = widget.previewFromCache && bounded
                      ? readyNetworkArt[widget.name]
                      : null;
                  final full = Image(
                    image: provider,
                    fit: widget.fit,
                    alignment: widget.alignment,
                    width: widget.width,
                    height: widget.height,
                    frameBuilder: (context, child, frame, synchronous) {
                      if (frame != null) {
                        if (readyNetworkArt.length >= 80 &&
                            !readyNetworkArt.containsKey(widget.name)) {
                          readyNetworkArt.remove(readyNetworkArt.keys.first);
                        }
                        readyNetworkArt[widget.name] = provider;
                      }
                      if (preview != null) {
                        if (frame == null) return const SizedBox.shrink();
                        startReveal();
                        return FadeTransition(opacity: reveal, child: child);
                      }
                      return revealFrame(context, child, frame, synchronous);
                    },
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) {
                      if (preview != null) return const SizedBox.shrink();
                      startReveal();
                      return ColoredBox(
                        color: widget.placeholderColor,
                        child:
                            widget.fallback ??
                            const Center(
                              child: Icon(
                                Icons.image_not_supported_outlined,
                                color: Colors.white38,
                              ),
                            ),
                      );
                    },
                  );
                  if (!bounded) return full;
                  return Stack(
                    // Let a contained poster keep its natural aspect ratio in a loose box.
                    fit: widget.fit == BoxFit.contain
                        ? StackFit.passthrough
                        : StackFit.expand,
                    children: [
                      if (preview != null)
                        Image(
                          image: preview,
                          fit: widget.fit,
                          alignment: widget.alignment,
                          excludeFromSemantics: true,
                        ),
                      full,
                    ],
                  );
                },
              )
      : Image.asset(
          'assets/${widget.name}',
          fit: widget.fit,
          alignment: widget.alignment,
          width: widget.width,
          height: widget.height,
          frameBuilder: (context, child, frame, synchronous) =>
              widget.previewFromCache && synchronous && frame != null
              ? child
              : revealFrame(context, child, frame, synchronous),
          gaplessPlayback: true,
          excludeFromSemantics: true,
        );
}

// Nearby layout sizes share an image-cache entry instead of decoding a new
// bitmap for every pixel of an animated constraint. Round upward for sharpness.
int? _decodeBucket(double pixels) =>
    pixels.isFinite && pixels > 0 ? (pixels / 64).ceil() * 64 : null;

/// Use this provider for precaching so the image cache key matches Art.
ImageProvider artNetworkProvider(
  String url, {
  required double width,
  required double height,
  required double devicePixelRatio,
  double scale = 1,
  BoxFit fit = BoxFit.cover,
  bool decodeToDisplaySize = true,
}) {
  final pixels = devicePixelRatio * scale.abs();
  final pixelWidth = _decodeBucket(width * pixels);
  final pixelHeight = _decodeBucket(height * pixels);
  return !decodeToDisplaySize || (pixelWidth == null && pixelHeight == null)
      ? NetworkImage(url)
      : ArtNetworkImage(
          url,
          pixelWidth: pixelWidth,
          pixelHeight: pixelHeight,
          fit: fit,
        );
}

/// Decodes remote artwork to the pixels actually visible at its fitted size.
/// Unlike a two-dimensional ResizeImage, this keeps the source aspect ratio;
/// unlike ResizeImagePolicy.fit, cover crops retain enough pixels to stay sharp.
@immutable
class ArtNetworkImage extends ImageProvider<ArtNetworkImage> {
  const ArtNetworkImage(
    this.url, {
    this.pixelWidth,
    this.pixelHeight,
    this.fit = BoxFit.cover,
  }) : assert(pixelWidth != null || pixelHeight != null);

  final String url;
  final int? pixelWidth, pixelHeight;
  final BoxFit fit;

  @override
  Future<ArtNetworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  TargetImageSize decodeSize(int intrinsicWidth, int intrinsicHeight) {
    final source = Size(intrinsicWidth.toDouble(), intrinsicHeight.toDouble());
    double ratio;
    if (pixelWidth == null) {
      ratio = pixelHeight! / intrinsicHeight;
    } else if (pixelHeight == null) {
      ratio = pixelWidth! / intrinsicWidth;
    } else {
      final fitted = applyBoxFit(
        fit,
        source,
        Size(pixelWidth!.toDouble(), pixelHeight!.toDouble()),
      );
      ratio = math.max(
        fitted.destination.width / fitted.source.width,
        fitted.destination.height / fitted.source.height,
      );
    }
    ratio = ratio.clamp(0, 1);
    return TargetImageSize(
      width: math.max(1, (intrinsicWidth * ratio).ceil()),
      height: math.max(1, (intrinsicHeight * ratio).ceil()),
    );
  }

  @override
  ImageStreamCompleter loadImage(
    ArtNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    final source = NetworkImage(url);
    final completer = source.loadImage(
      source,
      (buffer, {getTargetSize}) =>
          decode(buffer, getTargetSize: key.decodeSize),
    );
    completer.addEphemeralErrorListener((_, _) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
    });
    return completer;
  }

  @override
  bool operator ==(Object other) =>
      other is ArtNetworkImage &&
      other.url == url &&
      other.pixelWidth == pixelWidth &&
      other.pixelHeight == pixelHeight &&
      other.fit == fit;

  @override
  int get hashCode => Object.hash(url, pixelWidth, pixelHeight, fit);
}

class Glyph extends StatelessWidget {
  const Glyph(this.name, {super.key, this.size = 24, this.color});
  final String name;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => SvgPicture(
    AssetBytesLoader('assets/icons/$name.svg'),
    width: size,
    height: size,
    excludeFromSemantics: true,
    colorFilter: color == null
        ? null
        : ColorFilter.mode(color!, BlendMode.srcIn),
  );
}

class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.label,
    this.selected,
    this.radius = 24,
    this.onHorizontalDragUpdate,
    this.onHorizontalDragEnd,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.onVerticalDragStart,
  });
  final Widget child;
  final VoidCallback? onTap;
  final String? label;
  final bool? selected;
  final double radius;
  final GestureDragUpdateCallback? onHorizontalDragUpdate, onVerticalDragUpdate;
  final GestureDragEndCallback? onHorizontalDragEnd, onVerticalDragEnd;
  final GestureDragStartCallback? onVerticalDragStart;
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool down = false;
  void handleTap() {
    HapticFeedback.selectionClick();
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: widget.onTap != null,
    label: widget.label,
    selected: widget.selected,
    child: FocusableActionDetector(
      mouseCursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            handleTap();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => down = true),
        onTapCancel: () => setState(() => down = false),
        onTapUp: (_) => setState(() => down = false),
        onTap: widget.onTap == null ? null : handleTap,
        onHorizontalDragUpdate: widget.onHorizontalDragUpdate,
        onHorizontalDragEnd: widget.onHorizontalDragEnd,
        onVerticalDragStart: widget.onVerticalDragStart,
        onVerticalDragUpdate: widget.onVerticalDragUpdate,
        onVerticalDragEnd: widget.onVerticalDragEnd,
        child: AnimatedScale(
          scale: down && !MediaQuery.disableAnimationsOf(context) ? .978 : 1,
          duration: Duration(milliseconds: down ? 90 : 200),
          curve: spring,
          child: widget.child,
        ),
      ),
    ),
  );
}

class CircleControl extends StatelessWidget {
  const CircleControl({
    super.key,
    required this.onTap,
    required this.child,
    required this.label,
    this.size = 42,
    this.selected,
    this.red = false,
    this.variant = GlassVariant.control,
    this.tint,
  });
  final VoidCallback? onTap;
  final Widget child;
  final String label;
  final double size;
  final bool red;
  final bool? selected;
  final GlassVariant variant;
  final Color? tint;
  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    label: label,
    selected: selected,
    child: Glass(
      variant: variant,
      width: size,
      height: size,
      red: red,
      tint: tint,
      child: Center(child: child),
    ),
  );
}

class StickyHeader extends SliverPersistentHeaderDelegate {
  StickyHeader({
    required this.height,
    required this.child,
    this.color = const Color(0xbb0c1110),
    this.idleColor,
    this.blur = true,
    this.blurAtRest = true,
  });
  final double height;
  final Widget child;
  final Color color;
  final Color? idleColor;
  final bool blur, blurAtRest;
  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    // A pinned header can scroll over its own content without another sliver overlapping it.
    final scrolled = shrinkOffset > 0 || overlapsContent;
    final surface = AnimatedContainer(
      duration: scrolled ? Duration.zero : const Duration(milliseconds: 200),
      color: scrolled ? color : idleColor ?? color.withValues(alpha: .12),
      child: child,
    );
    return ClipRect(
      child: blur
          ? BackdropFilter(
              enabled: scrolled || blurAtRest,
              filter: ImageFilter.blur(
                sigmaX: scrolled ? 56 : 12,
                sigmaY: scrolled ? 56 : 12,
              ),
              child: surface,
            )
          : surface,
    );
  }

  @override
  bool shouldRebuild(covariant StickyHeader oldDelegate) => true;
}

/// Newly mounted results get their own entrance if the route is already open.
/// The route still drives the exit, including a back press during loading.
class Entrance extends StatefulWidget {
  const Entrance({
    super.key,
    required this.step,
    this.progress,
    required this.child,
  });
  final int step;
  final Animation<double>? progress;
  final Widget child;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> {
  bool? _late;

  @override
  Widget build(BuildContext context) {
    final route = widget.progress == null ? ModalRoute.of(context) : null;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final clock = reduced
        ? kAlwaysCompleteAnimation
        : widget.progress ??
              (route is PageRoute ? route.animation : null) ??
              kAlwaysCompleteAnimation;
    _late ??=
        !reduced &&
        widget.step <= 4 &&
        route is PageRoute &&
        clock.value > .45 &&
        TickerMode.of(context);
    final step = widget.step.clamp(0, 4);
    final start = (widget.progress != null ? 0.0 : .10) + step * .09;
    final curve = Interval(start, start + .54, curve: Curves.easeOutCubic);
    final offset = step == 0 ? -14.0 : 20.0 + 4 * step;
    Widget transition(double arrival, Widget? content) => AnimatedBuilder(
      animation: clock,
      child: content,
      builder: (_, child) {
        final t = curve.transform(math.min(clock.value, arrival));
        return Transform.translate(
          offset: Offset(0, offset * (1 - t)),
          child: Opacity(opacity: .08 + .92 * t, child: child),
        );
      },
    );
    if (_late != true) return transition(1, widget.child);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: reduced ? Duration.zero : pageEnterMotion,
      builder: (_, value, child) => transition(value, child),
      child: widget.child,
    );
  }
}

/// Switch only the pane below a fixed tab strip. Keep at most one outgoing
/// pane painted, with all input, focus and hero flights on the new pane.
class TabContentSwitch extends StatefulWidget {
  const TabContentSwitch({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  State<TabContentSwitch> createState() => _TabContentSwitchState();
}

class _TabContentSwitchState extends State<TabContentSwitch> {
  double direction = 1;

  @override
  void didUpdateWidget(TabContentSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      direction = widget.index > oldWidget.index ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final key = ValueKey(widget.index);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : motion,
        switchInCurve: Curves.easeInOut,
        switchOutCurve: Curves.easeInOut,
        transitionBuilder: (child, animation) {
          final entering = child.key == key;
          return SlideTransition(
            textDirection: Directionality.of(context),
            position: Tween(
              begin: Offset(entering ? direction : -direction, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          );
        },
        layoutBuilder: (current, previous) => Stack(
          fit: StackFit.passthrough,
          children: [
            for (final pane in [
              if (!reduced && previous.isNotEmpty) previous.last,
              ?current,
            ])
              IgnorePointer(
                key: pane.key,
                ignoring: pane != current,
                child: ExcludeFocus(
                  excluding: pane != current,
                  child: ExcludeSemantics(
                    excluding: pane != current,
                    child: HeroMode(enabled: pane == current, child: pane),
                  ),
                ),
              ),
          ],
        ),
        child: KeyedSubtree(key: key, child: widget.child),
      ),
    );
  }
}

class LikeFeedback extends StatelessWidget {
  const LikeFeedback({
    super.key,
    required this.active,
    required this.child,
    this.color = const Color(0xffff2d55),
  });
  final bool active;
  final Widget child;
  final Color color;
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    // No begin value: restored likes and saved episodes start at rest.
    return TweenAnimationBuilder<double>(
      tween: Tween(end: active ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 220),
      builder: (_, value, child) {
        final t = active ? value : 1 - value;
        final pulse = math.sin(math.pi * t);
        return CustomPaint(
          foregroundPainter: active && t > 0 && t < 1
              ? _HeartParticles(t, color)
              : null,
          child: Transform.scale(
            scale: active ? 1 + .13 * pulse * (1.35 - t) : 1 - .07 * pulse,
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

class _HeartParticles extends CustomPainter {
  _HeartParticles(this.t, this.color);
  final double t;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (t == 0 || t == 1) return;
    final paint = Paint()..color = color.withValues(alpha: (1 - t) * .9);
    for (var i = 0; i < 8; i++) {
      final angle = math.pi + i * math.pi / 7;
      canvas.drawCircle(
        Offset(
          size.width / 2 + math.cos(angle) * (14 + 22 * t),
          size.height / 2 + math.sin(angle) * (14 + 26 * t),
        ),
        2 * (1 - t * .2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _HeartParticles oldDelegate) =>
      oldDelegate.t != t || oldDelegate.color != color;
}
