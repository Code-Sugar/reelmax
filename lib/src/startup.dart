import 'dart:async';
import 'dart:math' as math;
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
  });
  final Widget child;
  final Future<void> Function(BuildContext) prepare;
  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate>
    with TickerProviderStateMixin {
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
          setState(() => finished = true);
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
    // Overlap the last 275 ms of the logo motion with the home fade.
    if (!mounted || !ready || leaving || entrance.value < .75) return;
    leaving = true;
    if (reducedMotion) {
      setState(() => finished = true);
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
      if (ready)
        ExcludeFocus(
          excluding: !finished,
          child: ExcludeSemantics(
            excluding: !finished,
            child: IgnorePointer(ignoring: !finished, child: widget.child),
          ),
        ),
      if (!finished)
        Positioned.fill(
          child: FadeTransition(
            opacity: ReverseAnimation(
              CurvedAnimation(parent: exit, curve: Curves.easeOut),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                StartupArtwork(
                  animation: entrance,
                  ambience: ambience,
                  loadingMessage: tr(
                    context,
                    'PREPARING YOUR STORIES',
                    '正在准备首页',
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

/// Starts at the native mark, then opens into a softly moving cinema ident.
class StartupArtwork extends StatelessWidget {
  const StartupArtwork({
    super.key,
    this.animation = const AlwaysStoppedAnimation(1),
    this.ambience = const AlwaysStoppedAnimation(.25),
    this.loadingMessage,
  });
  final Animation<double> animation, ambience;
  final String? loadingMessage;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Reel Max',
    container: true,
    image: true,
    child: ExcludeSemantics(
      child: Material(
        color: startupBackground,
        key: const ValueKey('startup-screen'),
        child: AnimatedBuilder(
          animation: Listenable.merge([animation, ambience]),
          builder: (context, _) {
            final t = animation.value;
            final reveal = Curves.easeOutCubic.transform(t);
            final title = const Interval(
              .18,
              .8,
              curve: Curves.easeOutCubic,
            ).transform(t);
            final caption = const Interval(
              .48,
              .75,
              curve: Curves.easeOut,
            ).transform(t);
            return LayoutBuilder(
              builder: (context, bounds) {
                final compact = bounds.maxHeight < 540;
                final center = bounds.maxHeight * .5;
                final markY = center - (compact ? 62 : 86) * reveal;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _CinemaLightPainter(
                          reveal: reveal,
                          phase: ambience.value,
                          markY: markY,
                        ),
                      ),
                    ),
                    Positioned(
                      top: markY - 40,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Transform.scale(
                          scale:
                              1 +
                              .18 * reveal +
                              .025 *
                                  reveal *
                                  math.sin(ambience.value * math.pi * 2),
                          child: const ReelLaunchMark(),
                        ),
                      ),
                    ),
                    Positioned(
                      top: center + (compact ? 4 : 12) + (1 - title) * 24,
                      left: 28,
                      right: 28,
                      child: Opacity(
                        opacity: title,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text.rich(
                            TextSpan(
                              children: [
                                const TextSpan(text: 'Reel'),
                                TextSpan(
                                  text: ' Max',
                                  style: type(
                                    compact ? 48 : 56,
                                    weight: 750,
                                    spacing: -2.8,
                                    color: const Color(0xffffa078),
                                  ),
                                ),
                              ],
                            ),
                            style: type(
                              compact ? 48 : 56,
                              weight: 750,
                              spacing: -2.8,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: center + (compact ? 68 : 86) + (1 - caption) * 12,
                      left: 24,
                      right: 24,
                      child: Opacity(
                        opacity: caption,
                        child: Text(
                          'Short stories. Big feelings.',
                          textAlign: TextAlign.center,
                          style: type(
                            12,
                            weight: 450,
                            spacing: 1.2,
                            color: const Color(0xffafa4a4),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom:
                          math.max(MediaQuery.paddingOf(context).bottom, 16) +
                          44,
                      left: 0,
                      right: 0,
                      child: Opacity(
                        opacity: caption,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 64,
                              height: 3,
                              child: CustomPaint(
                                painter: _LoadingLightPainter(ambience.value),
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              loadingMessage ?? 'A LITTLE ESCAPE',
                              style: type(
                                8,
                                weight: 500,
                                spacing: 2.8,
                                color: const Color(0xff827575),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    ),
  );
}

class _CinemaLightPainter extends CustomPainter {
  const _CinemaLightPainter({
    required this.reveal,
    required this.phase,
    required this.markY,
  });
  final double reveal, phase, markY;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, markY);
    final pulse = math.sin(phase * math.pi * 2);
    final glow = Rect.fromCircle(center: center, radius: size.width * .9);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Color.fromRGBO(132, 51, 42, (.32 + pulse * .04) * reveal),
            const Color(0x001d1015),
          ],
        ).createShader(glow),
    );
    // Fine orbital trails give the mark movement even during a slow warmup.
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-.45);
    canvas.scale(1, .64);
    for (var i = 0; i < 3; i++) {
      final radius = 100.0 + i * 30;
      final rect = Rect.fromCircle(center: Offset.zero, radius: radius);
      canvas.drawOval(
        rect,
        Paint()
          ..color = const Color(
            0xffffa078,
          ).withValues(alpha: reveal * (.13 - i * .025))
          ..style = PaintingStyle.stroke
          ..strokeWidth = .7,
      );
      canvas.drawArc(
        rect,
        phase * math.pi * 2 + i * 2.1,
        .7,
        false,
        Paint()
          ..shader = const SweepGradient(
            colors: [Color(0x00ff825d), Color(0xffffba95), Color(0x00ff825d)],
          ).createShader(rect)
          ..color = Colors.white.withValues(alpha: reveal)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.6,
      );
      final angle = phase * math.pi * 2 + i * 2.1 + .7;
      canvas.drawCircle(
        Offset(math.cos(angle) * radius, math.sin(angle) * radius),
        2 - i * .35,
        Paint()..color = const Color(0xffffba95).withValues(alpha: reveal * .8),
      );
    }
    canvas.restore();
    // Sparse pin lights, rather than a full-screen particle effect.
    for (var i = 0; i < 16; i++) {
      final x = size.width * ((i * .618 + .12) % 1);
      final y = size.height * (.18 + ((i * .381 + phase * .025) % .62));
      final alpha =
          (.08 + .12 * (1 + math.sin(phase * math.pi * 2 + i)) / 2) * reveal;
      canvas.drawCircle(
        Offset(x, y),
        i % 3 == 0 ? 1.2 : .7,
        Paint()..color = const Color(0xffffcbb3).withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_CinemaLightPainter old) =>
      old.reveal != reveal || old.phase != phase || old.markY != markY;
}

class _LoadingLightPainter extends CustomPainter {
  const _LoadingLightPainter(this.phase);
  final double phase;
  @override
  void paint(Canvas canvas, Size size) {
    final track = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(2),
    );
    canvas.drawRRect(track, Paint()..color = const Color(0xff382727));
    canvas.save();
    canvas.clipRRect(track);
    final x = phase * (size.width + 28) - 28;
    final rect = Rect.fromLTWH(x, 0, 28, size.height);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0x00ff9974), Color(0xffffba95), Color(0x00ff9974)],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LoadingLightPainter old) => old.phase != phase;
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
    canvas.scale(size.width / 80, size.height / 80);
    const rect = Rect.fromLTWH(1, 1, 78, 78);
    final shape = RRect.fromRectAndRadius(rect, const Radius.circular(25));
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xffffc4a0), Color(0xffff9068), Color(0xffd95240)],
          stops: [0, .45, 1],
        ).createShader(rect),
    );
    canvas.drawRRect(
      shape.deflate(.5),
      Paint()
        ..color = const Color(0x70ffe0ce)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final play = Path()
      ..moveTo(34, 25)
      ..cubicTo(32, 24, 30, 25, 30, 28)
      ..lineTo(30, 52)
      ..cubicTo(30, 55, 32, 56, 34, 55)
      ..lineTo(56, 43)
      ..cubicTo(58, 41, 58, 39, 56, 37)
      ..close();
    canvas.drawPath(play, Paint()..color = const Color(0xff361914));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LaunchMarkPainter oldDelegate) => false;
}
