import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'category.dart';
import 'design.dart';
import 'data.dart';
import 'detail.dart';
import 'home.dart';
import 'library.dart';
import 'search.dart';
import 'profile.dart';
import 'account_state.dart';
import 'localization.dart';
import 'startup.dart';
import 'api.dart';
import 'live_catalog.dart';

bool get _showPrototypeStatusBar =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux;

class ReelMaxApp extends StatefulWidget {
  const ReelMaxApp({super.key, this.demo = false});
  final bool demo;
  @override
  State<ReelMaxApp> createState() => _ReelMaxAppState();
}

class _ReelMaxAppState extends State<ReelMaxApp> {
  late final account = AccountStore(api: widget.demo ? null : SkitApi());
  @override
  void initState() {
    super.initState();
    account.initialize();
  }

  @override
  void dispose() {
    account.dispose();
    account.api?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AccountScope(
    store: account,
    child: MaterialApp(
      title: 'Reel Max',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const AppScrollBehavior(),
      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: 'Commissioner',
        scaffoldBackgroundColor: canvasColor,
        colorScheme: const ColorScheme.dark(primary: Colors.white),
        splashFactory: NoSplash.splashFactory,
        useMaterial3: true,
      ),
      home: const _PhoneStage(),
    ),
  );
}

class _PhoneStage extends StatelessWidget {
  const _PhoneStage();
  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: false,
    body: LayoutBuilder(
      builder: (context, constraints) {
        // Android can attach the Flutter surface before sending its first size.
        if (constraints.biggest.isEmpty) {
          return const ColoredBox(color: canvasColor);
        }
        final desktop = constraints.maxWidth > 520;
        final devicePadding = desktop
            ? EdgeInsets.zero
            : MediaQuery.paddingOf(context);
        final pagePadding = devicePadding.copyWith(
          top: _showPrototypeStatusBar
              ? math.max(36, devicePadding.top)
              : devicePadding.top,
        );
        final width = desktop
            ? math.min(430.0, constraints.maxWidth - 36)
            : constraints.maxWidth;
        final height = desktop
            ? math.max(660.0, math.min(900.0, constraints.maxHeight - 36))
            : constraints.maxHeight;
        return Container(
          decoration: BoxDecoration(
            gradient: desktop
                ? const RadialGradient(
                    center: Alignment(0, -.84),
                    radius: 1.1,
                    colors: [
                      Color(0xff39393d),
                      Color(0xff1b1b1e),
                      Color(0xff101012),
                    ],
                    stops: [0, .34, 1],
                  )
                : null,
            color: desktop ? null : canvasColor,
          ),
          child: Center(
            child: Container(
              width: width,
              height: height,
              decoration: desktop
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(44),
                      border: Border.all(color: const Color(0x1cffffff)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x80000000),
                          blurRadius: 90,
                          offset: Offset(0, 36),
                        ),
                      ],
                    )
                  : null,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(desktop ? 44 : 0),
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    size: Size(width, height),
                    textScaler: TextScaler.noScaling,
                    padding: pagePadding,
                  ),
                  child: const StartupGate(child: _AppShell()),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _AppShell extends StatefulWidget {
  const _AppShell();
  @override
  State<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<_AppShell> {
  final navigator = GlobalKey<NavigatorState>();
  final heroes = HeroController();
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop) navigator.currentState?.maybePop();
    },
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            navigator.currentState?.maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Navigator(
              key: navigator,
              observers: [heroes],
              onGenerateRoute: (_) => PageRouteBuilder<void>(
                pageBuilder: (_, animation, secondary) => AnimatedBuilder(
                  animation: secondary,
                  builder: (_, child) => Transform.translate(
                    offset: Offset(0, secondary.value * 8),
                    child: Transform.scale(
                      scale: 1 - secondary.value * .028,
                      child: child,
                    ),
                  ),
                  child: _Tabs(secondary),
                ),
                transitionsBuilder: (_, animation, secondary, child) => child,
              ),
            ),
            if (_showPrototypeStatusBar)
              const Positioned(top: 0, left: 0, right: 0, child: _StatusBar()),
          ],
        ),
      ),
    ),
  );
}

class _Tabs extends StatefulWidget {
  const _Tabs(this.secondary);
  final Animation<double> secondary;
  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> with SingleTickerProviderStateMixin {
  late final _travel = AnimationController(
    vsync: this,
    duration: pageEnterMotion,
    value: 1,
  );
  var _start = (center: 0.0, stretch: 0.0);
  double _direction = 0;
  Timer? _warmup;
  bool _warming = false;
  final _preview = SnapshotController();

  @override
  void initState() {
    super.initState();
    // Join startup's catalog request even if it is still loading at first paint.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || tab != 0 || visited.contains(1)) return;
      final account = context
          .getInheritedWidgetOfExactType<AccountScope>()
          ?.notifier;
      if (account?.live != true) return;
      setState(() => visited.add(1));
      // Let the catalog icons resolve under the 360 ms startup fade.
      // An early tap cancels this work and captures the live page instead.
      _warmup = Timer(const Duration(milliseconds: 120), () {
        if (tab != 0 ||
            routeCount != 0 ||
            !_travel.isCompleted ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed ||
            MediaQuery.disableAnimationsOf(context)) {
          return;
        }
        _preview.allowSnapshotting = true;
        setState(() => _warming = true);
      });
    });
    _travel.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _preview.allowSnapshotting = false;
      }
    });
  }

  void _select(int next, {bool history = false}) {
    if (next == tab) return;
    _warmup?.cancel();
    _warming = false;
    final reduced = MediaQuery.disableAnimationsOf(context);
    _preview.allowSnapshotting = next == 1 && !reduced;
    _start = _capsule(_start, tab, _travel.value);
    _direction = (next - tab).sign.toDouble();
    setState(() {
      tab = next;
      visited.add(next);
      if (history) historyRequest++;
    });
    if (reduced) {
      _travel.value = 1;
    } else {
      _travel.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _warmup?.cancel();
    _preview.dispose();
    _travel.dispose();
    super.dispose();
  }

  Widget _enterPage(BuildContext context, Widget? child) {
    final remaining = tab == 0
        ? 0.0
        : 1 -
              const Interval(
                0,
                .6875,
                curve: Curves.easeOutCubic,
              ).transform(_travel.value);
    return Stack(
      fit: StackFit.expand,
      children: [
        Transform.translate(
          offset: Offset(_direction * remaining * 10, 0),
          child: AnimatedBuilder(
            animation: widget.secondary,
            builder: (_, page) => TransitionSnapshot(
              page: tab,
              active:
                  ((tab != 0 || detailOpen) && widget.secondary.isAnimating) ||
                  ((tab == 3 || (tab == 1 && !AccountScope.of(context).live)) &&
                      _travel.isAnimating),
              child: page!,
            ),
            child: child,
          ),
        ),
        if (remaining > 0)
          IgnorePointer(
            child: ColoredBox(
              color: canvasColor.withValues(alpha: remaining * .18),
            ),
          ),
      ],
    );
  }

  int tab = 0;
  int historyRequest = 0;
  final visited = <int>{0};
  // Keep the preloaded catalog intact when only the active tab changes.
  late final _catalog = LiveCategory(
    preview: _preview,
    openPoster: openDetail,
    openDetail: openDetail,
    onOpenHistory: () => _select(2, history: true),
  );
  bool detailOpen = false;
  int routeCount = 0;
  final likedDramas = <String>{};
  Future<void> openPage(Widget page, {bool sharedPoster = false}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => routeCount++);
    try {
      await Navigator.of(context).push(
        reelRoute(
          page,
          sharedPoster: sharedPoster,
          detail: page is LiveDetail || page is DetailPage,
          reduced: MediaQuery.disableAnimationsOf(context),
        ),
      );
    } finally {
      if (mounted) setState(() => routeCount--);
    }
  }

  void openSearch() => openPage(
    AccountScope.of(context).live
        ? LiveListPage(
            title: 'Search',
            path: 'skit/search',
            search: true,
            openDetail: openDetail,
          )
        : SearchPage(openDetail: openDetail, showBack: true),
  );
  Future<void> openDetail(
    DramaInfo drama, [
    Object? posterTag,
    PreviewSource? preview,
  ]) async {
    if (detailOpen) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => detailOpen = true);
    await openPage(
      drama.serverId != null
          ? LiveDetail(drama: drama, posterTag: posterTag, preview: preview)
          : DetailPage(
              drama: drama,
              cast: detailCast,
              recommendations: [searchDramas[0], searchDramas[2]],
              initialLiked: likedDramas.contains(drama.id),
              onLiked: (value) => value
                  ? likedDramas.add(drama.id)
                  : likedDramas.remove(drama.id),
            ),
      sharedPoster: posterTag != null,
    );
    if (mounted) setState(() => detailOpen = false);
  }

  @override
  Widget build(BuildContext context) => Material(
    color: canvasColor,
    child: Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _travel,
          builder: _enterPage,
          child: Stack(
            fit: StackFit.expand,
            children: [
              IndexedStack(
                index: tab,
                children: [
                  for (var index = 0; index < 4; index++)
                    TickerMode(
                      enabled: tab == index,
                      child: !visited.contains(index)
                          ? const SizedBox.shrink()
                          : switch (index) {
                              0 =>
                                AccountScope.of(context).live
                                    ? LiveHome(
                                        active: tab == 0 && routeCount == 0,
                                        openDetail: openDetail,
                                        openPreview: (drama, link) =>
                                            openDetail(drama, null, link),
                                        openSearch: openSearch,
                                      )
                                    : HomePage(
                                        openDetail: openDetail,
                                        active: tab == 0 && routeCount == 0,
                                        openSearch: openSearch,
                                      ),
                              1 =>
                                AccountScope.of(context).live
                                    ? const SizedBox.shrink()
                                    : CategoryPage(openDetail: openDetail),
                              2 =>
                                AccountScope.of(context).live
                                    ? LiveListPage(
                                        title: 'List',
                                        path: 'skit/myCollectList',
                                        library: true,
                                        historyRequest: historyRequest,
                                        openDetail: openDetail,
                                      )
                                    : LibraryPage(openDetail: openDetail),
                              _ => ProfilePage(
                                openPage: openPage,
                                openSearch: openSearch,
                              ),
                            },
                    ),
                ],
              ),
              // IndexedStack skips painting hidden tabs. Paint the catalog outside
              // the clipped viewport once so the first transition can reuse it.
              if (visited.contains(1) && AccountScope.of(context).live)
                Offstage(
                  offstage: tab != 1 && !_warming,
                  child: ExcludeFocus(
                    excluding: tab != 1,
                    child: ExcludeSemantics(
                      excluding: tab != 1,
                      child: TickerMode(
                        enabled: tab == 1,
                        child: FractionalTranslation(
                          translation: _warming
                              ? const Offset(1, 0)
                              : Offset.zero,
                          child: SnapshotWidget(
                            controller: _preview,
                            autoresize: true,
                            child: _catalog,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Positioned(
          left: MediaQuery.sizeOf(context).width * .1,
          right: MediaQuery.sizeOf(context).width * .1,
          bottom: math.max(18, MediaQuery.paddingOf(context).bottom),
          child: IgnorePointer(
            ignoring: routeCount > 0,
            child: AnimatedOpacity(
              opacity: routeCount > 0 ? 0 : 1,
              duration: pageExitMotion,
              child: _TabBar(
                selected: tab,
                onChange: _select,
                travel: _travel,
                start: _start,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

// Use tab slots as units so interrupted motion survives changes in bar width.
typedef _Capsule = ({double center, double stretch});

_Capsule _capsule(_Capsule start, int target, double t) {
  if (t == 1) return (center: target.toDouble(), stretch: 0.0);
  final distance = target - start.center;
  final progress = const Cubic(.28, .72, .32, 1.06).transform(t);
  final pulse = math.sin(math.pi * Curves.easeOutQuad.transform(t));
  final stretch =
      start.stretch * (1 - pulse) * (1 - t) +
      .12 * pulse * math.min(1.0, distance.abs());
  final center = start.center + distance * progress;
  return (center: center.clamp(stretch / 2, 3 - stretch / 2), stretch: stretch);
}

class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.selected,
    required this.onChange,
    required this.travel,
    required this.start,
  });
  final Animation<double> travel;
  final _Capsule start;
  final int selected;
  final ValueChanged<int> onChange;
  @override
  Widget build(BuildContext context) => Glass(
    variant: GlassVariant.navigation,
    height: 60,
    radius: 30,
    blur: 4,
    borderOpacity: .26,
    child: LayoutBuilder(
      builder: (_, constraints) {
        final itemWidth = (constraints.maxWidth - 10) / 4;
        return Stack(
          children: [
            Positioned(
              top: 7.5,
              bottom: 7.5,
              left: 10,
              width: itemWidth - 10,
              child: AnimatedBuilder(
                animation: travel,
                child: const Glass(
                  key: ValueKey('tab-selection'),
                  variant: GlassVariant.selection,
                  radius: 23,
                  borderOpacity: .12,
                  child: SizedBox.expand(),
                ),
                builder: (_, glass) {
                  final pose = _capsule(start, selected, travel.value);
                  final direction = (selected - start.center).sign;
                  return Transform.translate(
                    offset: Offset(itemWidth * pose.center, 0),
                    child: Transform.scale(
                      scaleX: 1 + pose.stretch,
                      scaleY: 1 - pose.stretch * .25,
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(27),
                          gradient: RadialGradient(
                            center: Alignment(
                              direction * (.76 - travel.value * .62),
                              -.85,
                            ),
                            radius: .9,
                            colors: [
                              Colors.white.withValues(
                                alpha: pose.stretch * 1.7,
                              ),
                              Colors.transparent,
                            ],
                          ),
                        ),
                        child: glass,
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(5),
              child: Row(
                children: [
                  for (var i = 0; i < 4; i++)
                    Expanded(
                      child: Pressable(
                        key: ValueKey('tab-$i'),
                        label: tr(
                          context,
                          ['Today', 'Category', 'List', 'Profile'][i],
                        ),
                        selected: i == selected,
                        onTap: () => onChange(i),
                        child: Center(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(end: selected == i ? 1.0 : 0.0),
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 160),
                            curve: Curves.easeOut,
                            builder: (_, value, _) {
                              final name = [
                                'play',
                                'category',
                                'bookmark',
                                'profile',
                              ][i];
                              return Transform.scale(
                                scale: 1 + .08 * value,
                                child: Stack(
                                  children: [
                                    if (value < 1)
                                      Opacity(
                                        opacity: 1 - value,
                                        child: Glyph(
                                          '$name-inactive',
                                          size: 28,
                                        ),
                                      ),
                                    if (value > 0)
                                      Opacity(
                                        opacity: value,
                                        child: Glyph('$name-active', size: 28),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _StatusBar extends StatelessWidget {
  const _StatusBar();
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(36, 18, 28, 0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('9:41', style: type(17, weight: 650, spacing: -.35)),
            const SizedBox(
              width: 82,
              height: 15,
              child: CustomPaint(painter: _StatusPainter()),
            ),
          ],
        ),
      ),
    ),
  );
}

class _StatusPainter extends CustomPainter {
  const _StatusPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white;
    for (var i = 0; i < 4; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(1 + i * 5, 10.0 - i * 3, 3, 4.0 + i * 3),
          const Radius.circular(1),
        ),
        paint,
      );
    }
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final y = 5.2 + i * 3.2;
      final half = 8.5 - i * 3.1;
      canvas.drawPath(
        Path()
          ..moveTo(37 - half, y)
          ..quadraticBezierTo(37, y - 5 + i, 37 + half, y),
        paint,
      );
    }
    paint.style = PaintingStyle.fill;
    canvas.drawCircle(const Offset(37, 13.4), 1.1, paint);
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(55, 1, 23, 12),
        const Radius.circular(3),
      ),
      paint,
    );
    canvas.drawLine(const Offset(80, 5), const Offset(80, 9), paint);
    paint.style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(57, 3, 19, 8),
        const Radius.circular(1.6),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _StatusPainter oldDelegate) => false;
}
