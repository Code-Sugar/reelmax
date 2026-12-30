import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'account_state.dart';
import 'api.dart';
import 'design.dart';
import 'localization.dart';

const startupBackground = Color(0xff09090b);

Future<void> prepareStartup(BuildContext context) async {
  final account = AccountScope.maybeOf(context);
  if (account != null && account.api != null) {
    await _warmLiveArtwork(context, account);
    return;
  }
  await _optionalWarmup(
    Future.wait([
      for (final name in [
        'battle-of-two-cities.png',
        'euphoria-cover.png',
        'history-fight-club.png',
        'history-fashion.png',
        'history-crowd.png',
      ])
        precacheImage(AssetImage('assets/$name'), context),
    ]),
  );
}

Future<void> _optionalWarmup(Future<void> work) async {
  try {
    await work.timeout(const Duration(seconds: 2));
  } catch (error) {
    debugPrint('Optional startup artwork skipped: $error');
  }
}

Future<void> _warmLiveArtwork(
  BuildContext context,
  AccountStore account,
) async {
  unawaited(account.initialize());
  if (!context.mounted) return;
  final home = _warmHomeArtwork(context, account);
  unawaited(_optionalWarmup(_warmHistoryArtwork(context, account)));
  unawaited(_warmCategoryInBackground(context, account));
  await home;
}

Future<void> _warmCategoryInBackground(
  BuildContext context,
  AccountStore account,
) async {
  try {
    // This request continues after the startup cover is removed. LiveCategory
    // joins the same cachedGet future if opened before it has completed.
    await _warmCategoryArtwork(context, account);
  } catch (error) {
    debugPrint('Featured preload failed: $error');
  }
}

Future<void> _warmHomeArtwork(
  BuildContext context,
  AccountStore account,
) async {
  final result = await account.api!.cachedGet('skit/show');
  if (!context.mounted) return;
  final tabs =
      objects(object(result)['tabs'])
          .where((tab) => tab['status'] == null || integer(tab['status']) == 1)
          .toList()
        ..sort((a, b) => integer(a['sort']).compareTo(integer(b['sort'])));
  if (tabs.isEmpty) return;
  final dramas = objects(
    tabs.first['dramas'],
  ).where((drama) => integer(drama['skitId']) > 0).take(2);
  final size = MediaQuery.sizeOf(context);
  // Let the player start while Art shares these in-flight image requests.
  unawaited(
    _optionalWarmup(
      Future.wait([
        for (final drama in dramas)
          _warmCover(
            context,
            string(drama['cover']),
            size,
            decodeToDisplaySize: false,
          ),
      ]),
    ),
  );
}

Future<void> _warmHistoryArtwork(
  BuildContext context,
  AccountStore account,
) async {
  await account.prepareSession();
  if (!context.mounted) return;
  final scope = account.historyScope;
  if (scope == null) return;
  await account.watchHistory.load(scope);
  if (!context.mounted) return;
  final width = ((MediaQuery.sizeOf(context).width - 40) - 24) / 3;
  await Future.wait([
    for (final row in account.watchHistory.rows(scope).take(3))
      _warmCover(context, string(row['cover']), Size(width, width * 151 / 104)),
  ]);
}

Future<void> _warmCategoryArtwork(
  BuildContext context,
  AccountStore account,
) async {
  final result = await account.api!.cachedGet('skit/init', {
    'language': 'en',
    'device': SkitApi.device,
  });
  if (!context.mounted) return;
  final groups = objects(object(result)['init']);
  if (groups.isEmpty) return;
  final modules = objects(groups.first['module'])
    ..sort((a, b) => integer(a['order']).compareTo(integer(b['order'])));
  final first = modules
      .where((m) => objects(m['skits']).isNotEmpty)
      .firstOrNull;
  if (first == null) return;
  final rows = objects(first['skits']).take(3).toList();
  final width = MediaQuery.sizeOf(context).width - 40;
  final style = integer(first['style']);
  Size coverSize(int index) => switch (style) {
    1 => Size(
      width * (1 - .0716 - .0687 - 2 * .0269) / 3,
      width * (1 - .0716 - .0687 - 2 * .0269) / 3 * 132 / 89,
    ),
    2 =>
      index == 0
          ? Size((width - 10) * 124 / 224, width * 246 / 335)
          : Size((width - 10) * 100 / 224, (width * 246 / 335 - 11) / 2),
    4 => Size((width + 20) * .69014, (width + 20) * .69014 * 331 / 245),
    5 => Size(width, width * 128 / 335),
    _ => Size((width - 24) / 3, (width - 24) / 3 * 152 / 104),
  };
  await Future.wait([
    for (var i = 0; i < rows.length; i++)
      _warmCover(context, string(rows[i]['cover']), coverSize(i)),
  ]);
}

Future<void> _warmCover(
  BuildContext context,
  String name,
  Size size, {
  bool decodeToDisplaySize = true,
}) async {
  if (name.isEmpty || !context.mounted) return;
  final provider = name.startsWith('http')
      ? artNetworkProvider(
          name,
          width: size.width,
          height: size.height,
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          decodeToDisplaySize: decodeToDisplaySize,
        )
      : AssetImage('assets/$name');
  try {
    await precacheImage(provider, context).timeout(const Duration(seconds: 2));
  } catch (error) {
    debugPrint('Artwork preload skipped: $error');
  }
}

/// Mounted once inside the phone stage. Backgrounding or changing tabs does
/// not replay it, and the home state survives removal of the visual cover.
class StartupGate extends StatefulWidget {
  const StartupGate({
    super.key,
    required this.child,
    this.prepare = prepareStartup,
    this.preloadChild = false,
  });
  final Widget child;
  final Future<void> Function(BuildContext) prepare;
  final bool preloadChild;

  static Future<void> revealed(BuildContext context) =>
      context.findAncestorStateOfType<_StartupGateState>()?.revealed.future ??
      Future.value();
  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate>
    with TickerProviderStateMixin {
  final revealed = Completer<void>();

  void finish() {
    setState(() => finished = true);
    revealed.complete();
  }

  late final entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..addListener(revealIfReady);
  late final exit =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 360),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          finish();
        }
      });
  late final ambience = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );
  bool loading = false;
  bool started = false,
      ready = false,
      leaving = false,
      finished = false,
      reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (started) return;
    started = true;
    reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (reducedMotion) {
      entrance.value = 1;
    } else {
      entrance.forward();
      ambience.repeat();
    }
    unawaited(warmup());
  }

  Future<void> warmup() async {
    if (loading || ready) return;
    setState(() {
      loading = true;
    });
    try {
      // Warmup is optional. The home joins any request still in progress and
      // owns its loading/error state; a network outage must not lock the shell.
      await widget.prepare(context).timeout(const Duration(seconds: 2));
    } catch (error) {
      debugPrint('Startup preload skipped: $error');
    }
    if (mounted) prepared();
  }

  void prepared() {
    if (!mounted || ready) return;
    AccountScope.maybeOf(
      context,
    )?.api?.traceCatalog('startup warmup finished; entering app');
    setState(() {
      loading = false;
      ready = true;
    });
    revealIfReady();
  }

  void revealIfReady() {
    // Overlap the end of the logo motion with the reveal of the home page.
    if (!mounted || !ready || leaving || entrance.value < .75) return;
    leaving = true;
    if (reducedMotion) {
      finish();
    } else {
      ambience.stop();
      exit.forward();
    }
  }

  @override
  void dispose() {
    entrance.dispose();
    exit.dispose();
    ambience.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (ready || widget.preloadChild)
        ExcludeFocus(
          excluding: !finished,
          child: ExcludeSemantics(
            excluding: !finished,
            child: IgnorePointer(ignoring: !finished, child: widget.child),
          ),
        ),
      // Warm the home glass shaders behind the opaque logo, before the wipe.
      if (!ready &&
          widget.preloadChild &&
          !reducedMotion &&
          !kIsWeb &&
          Theme.of(context).platform == TargetPlatform.android)
        const ExcludeSemantics(
          child: Center(
            child: Wrap(
              children: [
                Glass(
                  variant: GlassVariant.homePlay,
                  width: 146,
                  height: 46,
                  active: true,
                  child: Glyph('play-button'),
                ),
                Glass(
                  variant: GlassVariant.homeFilter,
                  width: 36,
                  height: 36,
                  child: Glyph('search'),
                ),
                Glass(width: 60, height: 22, child: Glyph('next')),
              ],
            ),
          ),
        ),
      if (!finished)
        StartupArtwork(
          animation: entrance,
          ambience: ambience,
          departure: exit,
          onSkip: () {
            // Shorten only the intro. Preparation and the input guard stay intact.
            if (entrance.value < .75) {
              entrance.animateTo(
                1,
                duration: Duration(
                  milliseconds: (200 * (1 - entrance.value)).round(),
                ),
              );
            }
          },
        ),
    ],
  );
}

class StartupArtwork extends StatelessWidget {
  const StartupArtwork({
    super.key,
    this.animation = const AlwaysStoppedAnimation(1),
    this.ambience = const AlwaysStoppedAnimation(.25),
    this.departure = const AlwaysStoppedAnimation(0),
    this.onSkip,
  });
  final Animation<double> animation, ambience, departure;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    key: const ValueKey('startup-screen'),
    child: LayoutBuilder(
      builder: (context, bounds) {
        final size = bounds.biggest;
        final scale = math.min(
          1.0,
          math.min(size.width / 310, size.height / 330),
        );
        final center = size.center(Offset.zero);
        return AnimatedBuilder(
          animation: Listenable.merge([animation, ambience, departure]),
          child: Text(
            'Reel Max',
            textScaler: TextScaler.noScaling,
            style: type(
              50 * scale,
              weight: 800,
              slant: -8,
              spacing: -2.25 * scale,
              height: 1.18,
            ).copyWith(inherit: false),
          ),
          builder: (context, title) {
            final t = animation.value;
            final out = departure.value;
            final rise = const Interval(
              0,
              .48,
              curve: Curves.easeOutCubic,
            ).transform(t);
            final spread = const Interval(
              .06,
              .56,
              curve: Cubic(.22, .88, .32, 1.10),
            ).transform(t);
            final word = const Interval(.19, .59, curve: arrive).transform(t);
            final fade =
                1 - const Interval(0, .32, curve: Curves.easeIn).transform(out);
            final open = const Interval(
              .12,
              1,
              curve: Cubic(.40, 0, .22, 1),
            ).transform(out);
            final breath = math.sin(ambience.value * math.pi * 2);
            final origin = center.translate(
              0,
              -(52 + 2 * breath) * rise * scale,
            );
            final card = Rect.fromCenter(
              center: origin,
              width: (78 + 18 * rise) * scale,
              height: (78 + 48 * rise) * scale,
            );
            final mark = Transform.scale(
              scale: scale * (1 + .32 * rise + .3 * open),
              child: const ReelLaunchMark(),
            );
            return CustomPaint(
              painter: _LaunchFrames(
                card: card,
                spread: spread * (1 - const Interval(0, .27).transform(out)),
                light: rise,
                gleam: const Interval(
                  .17,
                  .79,
                  curve: Curves.easeInOut,
                ).transform(t),
                open: open,
                pulse: breath,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    top: center.dy + 32 * scale,
                    left: 0,
                    right: 0,
                    child: ExcludeSemantics(
                      excluding: t < .75 && onSkip != null,
                      child: ClipRect(
                        child: FractionalTranslation(
                          translation: Offset(
                            0,
                            .8 * (1 - word) + .16 * (1 - fade),
                          ),
                          child: Opacity(
                            opacity: word * fade,
                            child: Center(child: title),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fromRect(
                    rect: card,
                    child: Opacity(
                      opacity: fade,
                      child: t < .75 && onSkip != null
                          ? Pressable(
                              label: tr(
                                context,
                                'Reel Max, skip intro',
                                'Reel Max，跳过动画',
                              ),
                              onTap: onSkip,
                              child: Center(child: mark),
                            )
                          : Center(child: mark),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}

// Paint the opening around the live home page without blurring or copying it.
class _LaunchFrames extends CustomPainter {
  const _LaunchFrames({
    required this.card,
    required this.spread,
    required this.light,
    required this.gleam,
    required this.open,
    required this.pulse,
  });

  final Rect card;
  final double spread, light, gleam, open, pulse;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || open == 1) return;
    final screen = Offset.zero & size;
    final front = Rect.lerp(card, screen, open)!;
    final window = RRect.fromRectAndRadius(
      front,
      Radius.circular(24 * (1 - open)),
    );
    final glow = Rect.fromCircle(
      center: card.center.translate(20 * pulse - 25, -20),
      radius: size.shortestSide * .93,
    );
    final backdrop = Paint()
      ..shader = RadialGradient(
        colors: [
          Color.lerp(
            startupBackground,
            const Color(0xff3c5d54),
            light * (.94 + .06 * pulse),
          )!,
          Color.lerp(startupBackground, const Color(0xff131e1d), light)!,
          startupBackground,
        ],
        stops: const [0, .54, 1],
      ).createShader(glow);
    if (open == 0) {
      canvas.drawRect(screen, backdrop);
    } else {
      canvas.drawDRRect(
        RRect.fromRectAndRadius(screen, Radius.zero),
        window,
        backdrop,
      );
    }

    final paint = Paint();
    const rim = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color(0xffffffff),
        Color(0xd1ecfff9),
        Color(0x51d0e2de),
        Color(0x26ffffff),
        Color(0xc1bafae8),
        Color(0xffedfffa),
      ],
      stops: [0, .14, .35, .58, .89, 1],
    );
    if (spread > 0) {
      for (final side in [-1, 1]) {
        canvas.save();
        canvas.translate(
          card.center.dx + side * card.width * .57 * spread,
          card.center.dy + card.height * .09 * spread,
        );
        canvas.rotate(side * .235 * spread);
        final rect = Rect.fromCenter(
          center: Offset.zero,
          width: card.width * .88,
          height: card.height * .87,
        );
        final pane = RRect.fromRectAndRadius(rect, const Radius.circular(19));
        paint
          ..color = Colors.white.withValues(alpha: spread.clamp(0, 1))
          ..style = PaintingStyle.fill
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xffb0c5be),
              Color(0xff435852),
              Color(0xff15211f),
              Color(0xff4b776b),
            ],
            stops: [0, .23, .65, 1],
          ).createShader(rect);
        canvas.drawRRect(pane, paint);
        canvas.drawRRect(
          pane,
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..shader = rim.createShader(rect),
        );
        canvas.restore();
      }
      canvas.drawShadow(
        Path()..addRRect(window),
        Colors.black.withValues(alpha: .78 * spread),
        10,
        false,
      );
    }

    paint
      ..style = PaintingStyle.fill
      ..color = Colors.white.withValues(alpha: 1 - open)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          for (final color in const [
            Color(0xffe9fbf5),
            Color(0xff789e93),
            Color(0xff2d4943),
            Color(0xff142421),
            Color(0xff7abfab),
          ])
            Color.lerp(const Color(0xff24302f), color, light)!,
        ],
        stops: const [0, .19, .46, .74, 1],
      ).createShader(front);
    canvas.drawRRect(window, paint);
    if (gleam > 0 && gleam < 1 && open == 0) {
      final beam = card.shift(Offset((gleam * 2.6 - 1.3) * card.width, 0));
      paint.shader = const LinearGradient(
        begin: Alignment(-1, -.3),
        end: Alignment(1, .3),
        colors: [
          Color(0x00ffffff),
          Color(0x40ffffff),
          Color(0x0affffff),
          Color(0x00ffffff),
        ],
        stops: [0, .43, .65, 1],
      ).createShader(beam);
      canvas.drawRRect(window, paint);
    }
    canvas.drawRRect(
      window.deflate(2),
      paint
        ..style = PaintingStyle.stroke
        ..color = Colors.white.withValues(alpha: .24 * light * (1 - open))
        ..strokeWidth = 3.8
        ..shader = rim.createShader(front),
    );
    canvas.drawRRect(
      window.deflate(.65),
      paint
        ..color = Colors.white.withValues(alpha: 1 - open)
        ..strokeWidth = 1.3,
    );
  }

  @override
  bool shouldRepaint(_LaunchFrames old) =>
      old.card != card ||
      old.light != light ||
      old.spread != spread ||
      old.gleam != gleam ||
      old.open != open ||
      old.pulse != pulse;
}

class ReelLaunchMark extends StatelessWidget {
  const ReelLaunchMark({super.key});
  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 80,
    child: CustomPaint(painter: _LaunchMarkPainter()),
  );
}

class _LaunchMarkPainter extends CustomPainter {
  const _LaunchMarkPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2 - 40, size.height / 2 - 40);
    final play = Path()
      ..moveTo(34, 25)
      ..cubicTo(32, 24, 30, 25, 30, 28)
      ..lineTo(30, 52)
      ..cubicTo(30, 55, 32, 56, 34, 55)
      ..lineTo(56, 43)
      ..cubicTo(58, 41, 58, 39, 56, 37)
      ..close();
    canvas.drawShadow(play, const Color(0x9906110f), 3, false);
    canvas.drawPath(
      play,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.white, Color(0xfff7fffc), Color(0xffb4d3ca)],
          stops: [0, .5, 1],
        ).createShader(play.getBounds()),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LaunchMarkPainter oldDelegate) => false;
}
