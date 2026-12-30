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
  const ReelMaxApp({super.key, this.demo = false, this.account});
  final bool demo;
  final AccountStore? account;
  @override
  State<ReelMaxApp> createState() => _ReelMaxAppState();
}

class _ReelMaxAppState extends State<ReelMaxApp> {
  late final account =
      widget.account ??
      AccountStore(api: widget.demo ? null : SkitApi(debugAssets: rootBundle));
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
                  child: const StartupGate(
                    preloadChild: true,
                    child: _AppShell(),
                  ),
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
                pageBuilder: (_, animation, secondary) =>
                    PageDepth(secondary: secondary, child: _Tabs(secondary)),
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
  int _previous = 0;
  double _start = 0;
  double get _slide =>
      _start +
      (1 - _start) * const Cubic(.32, .08, .22, 1).transform(_travel.value);
  Animation<double> _profileEntrance = kAlwaysCompleteAnimation;
  Timer? _warmup;
  bool _warming = false;
  final _preview = SnapshotController();

  @override
  void initState() {
    super.initState();
    // Keep the catalog request in flight, but build and snapshot it after the wipe.
    StartupGate.revealed(context).then((_) {
      if (!mounted || tab != 0 || visited.contains(1)) return;
      final account = context
          .getInheritedWidgetOfExactType<AccountScope>()
          ?.notifier;
      if (account?.live != true) return;
      setState(() => visited.add(1));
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
    // Reverse from the current split, even when the tab bar is tapped rapidly.
    final split = _slide;
    if (_travel.isAnimating && next == _previous) {
      _previous = tab;
      _start = 1 - split;
    } else {
      if (split >= .5) _previous = tab;
      _start = 0;
    }
    _profileEntrance = next == 3 && !visited.contains(3) && !reduced
        ? _travel
        : kAlwaysCompleteAnimation;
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

  Widget _tabLayer(int index, bool live) {
    final current = index == tab;
    final warming = index == 1 && _warming;
    final page = switch (index) {
      0 =>
        live
            ? LiveHome(
                active: current && routeCount == 0,
                openDetail: openDetail,
                openPreview: (drama, link) => openDetail(drama, null, link),
                openSearch: openSearch,
              )
            : HomePage(
                openDetail: openDetail,
                active: current && routeCount == 0,
                openSearch: openSearch,
              ),
      1 =>
        live
            ? SnapshotWidget(
                controller: _preview,
                autoresize: true,
                child: _catalog,
              )
            : CategoryPage(openDetail: openDetail, openPoster: openDetail),
      2 =>
        live
            ? LiveListPage(
                title: 'List',
                path: 'skit/myCollectList',
                library: true,
                historyRequest: historyRequest,
                openDetail: openDetail,
                openPoster: openDetail,
              )
            : LibraryPage(openDetail: openDetail, openPoster: openDetail),
      _ => ProfilePage(
        openPage: openPage,
        openSearch: openSearch,
        entrance: _profileEntrance,
      ),
    };
    return AnimatedBuilder(
      key: ValueKey(('tab-page', index)),
      animation: Listenable.merge([
        if (current || index == _previous) _travel,
        if (current) widget.secondary,
      ]),
      child: HeroMode(
        enabled: current,
        child: TickerMode(enabled: current, child: page),
      ),
      builder: (context, child) {
        final leaving = !current && index == _previous && _travel.isAnimating;
        final direction = (tab - _previous).sign;
        final shift = warming ? 1.0 : direction * ((current ? 1 : 0) - _slide);
        final route = widget.secondary;
        // Wait for the source Hero to hide before capturing the route.
        final captureRoute =
            current &&
            route.isAnimating &&
            switch (index) {
              0 => detailOpen,
              1 || 2 => route.value > 0 && route.value < 1,
              _ => true,
            };
        final captureTab =
            current &&
            _travel.isAnimating &&
            !detailOpen &&
            ((index == 3 && _profileEntrance != _travel) ||
                (index == 1 && !live));
        return Offstage(
          offstage: !current && !leaving && !warming,
          child: IgnorePointer(
            ignoring: !current,
            child: ExcludeFocus(
              excluding: !current,
              child: ExcludeSemantics(
                excluding: !current,
                child: FractionalTranslation(
                  translation: Offset(shift, 0),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      TransitionSnapshot(
                        page: index,
                        active: captureRoute || captureTab,
                        child: child!,
                      ),
                      if (leaving)
                        ColoredBox(
                          color: canvasColor.withValues(alpha: .28 * _slide),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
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
            openPoster: openDetail,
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
    if (posterTag != null) _preview.allowSnapshotting = false;
    setState(() => detailOpen = true);
    await openPage(
      drama.serverId != null
          ? LiveDetail(drama: drama, posterTag: posterTag, preview: preview)
          : DetailPage(
              drama: drama,
              posterTag: posterTag,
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
        for (final index in visited)
          _tabLayer(index, AccountScope.of(context).live),
        Positioned(
          left: MediaQuery.sizeOf(context).width * .1,
          right: MediaQuery.sizeOf(context).width * .1,
          bottom: math.max(18, MediaQuery.paddingOf(context).bottom),
          child: AnimatedBuilder(
            animation: widget.secondary,
            child: _TabBar(selected: tab, onChange: _select),
            builder: (context, bar) {
              final reduced = MediaQuery.disableAnimationsOf(context);
              final covered = widget.secondary.value;
              final hide = reduced
                  ? (covered > 0 || routeCount > 0 ? 1.0 : 0.0)
                  : const Interval(
                      0,
                      .58,
                      curve: Curves.easeOut,
                    ).transform(covered);
              return IgnorePointer(
                ignoring: routeCount > 0 || hide > 0,
                child: Opacity(
                  opacity: 1 - hide,
                  child: Transform.translate(
                    offset: Offset(0, 16 * hide),
                    child: bar,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    ),
  );
}

// The lens has its own clock so dragging never drives the page transition.
class _TabBar extends StatefulWidget {
  const _TabBar({required this.selected, required this.onChange});

  final int selected;
  final ValueChanged<int> onChange;

  @override
  State<_TabBar> createState() => _TabBarState();
}

typedef _Capsule = ({double center, double stretch, double shine});
typedef _TabIcon = ({double level, double lift});

class _TabBarState extends State<_TabBar> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, value: 1);
  final _drag = ValueNotifier<double?>(null);
  late final _motion = Listenable.merge([_move, _drag]);
  var _start = (center: 0.0, stretch: 0.0, shine: 0.0);
  var _icons = List.filled(4, (level: 0.0, lift: 0.0));

  @override
  void didUpdateWidget(_TabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) _settle(oldWidget.selected);
  }

  @override
  void dispose() {
    _drag.dispose();
    _move.dispose();
    super.dispose();
  }

  void _settle(int previous) {
    final dragged = _drag.value != null;
    _start = _pose(previous);
    _icons = List.generate(4, (i) => _iconPose(i, previous));
    _drag.value = null;
    final distance = (widget.selected - _start.center).abs();
    if (MediaQuery.disableAnimationsOf(context) || (dragged && distance == 0)) {
      _move.value = 1;
      return;
    }
    _move.duration = dragged && distance <= .5
        ? const Duration(milliseconds: 180)
        : Duration(milliseconds: 230 + (30 * distance).round());
    _move.forward(from: 0);
  }

  void _release({bool cancel = false}) {
    final next = _drag.value?.round();
    if (next == null) return;
    if (cancel || next == widget.selected) {
      _settle(widget.selected);
    } else {
      HapticFeedback.selectionClick();
      widget.onChange(next);
    }
  }

  // Work in tab slots so an interrupted animation also survives a width change.
  _Capsule _pose(int target) {
    final drag = _drag.value;
    if (drag != null) {
      return (
        center: drag,
        stretch: .12 * math.sin(math.pi * (drag - drag.round()).abs()),
        shine: .45 * math.sin(2 * math.pi * drag),
      );
    }
    final t = _move.value;
    if (t == 1) return (center: target.toDouble(), stretch: 0.0, shine: 0.0);
    final distance = target - _start.center;
    final progress = const Cubic(.24, .58, .24, 1).transform(t);
    final pulse = math.sin(math.pi * Curves.easeOutQuad.transform(t));
    final settle = math.sin(math.pi * const Interval(.58, 1).transform(t));
    final stretch =
        _start.stretch * (1 - pulse) * (1 - t) +
        (.12 * pulse - .038 * settle) * math.min(1.0, distance.abs());
    final center = _start.center + distance * progress;
    return (
      center: center.clamp(stretch / 2, 3 - stretch / 2),
      stretch: stretch,
      shine: _start.shine * (1 - progress) + .65 * distance.sign * pulse,
    );
  }

  _TabIcon _iconPose(int i, int target) {
    final drag = _drag.value;
    if (drag != null) {
      return (level: (1 - (drag - i).abs()).clamp(0.0, 1.0), lift: 0);
    }
    final t = _move.value;
    if (t == 1) return (level: i == target ? 1.0 : 0.0, lift: 0);
    final blend = const Interval(
      0,
      .72,
      curve: Curves.easeOutQuad,
    ).transform(t);
    final start = _icons[i];
    final lift = i == target
        ? math.sin(math.pi * Curves.easeOutQuad.transform(t))
        : 0.0;
    return (
      level: start.level * (1 - blend) + (i == target ? blend : 0),
      lift: start.lift * (1 - blend) + (1 - start.level) * lift,
    );
  }

  Widget _icon(int i) {
    const names = ['play', 'category', 'bookmark', 'profile'];
    final muted = i == 0 ? const Color(0xff949494) : const Color(0x80ffffff);
    return AnimatedBuilder(
      animation: _motion,
      builder: (_, _) {
        final (:level, :lift) = _iconPose(i, widget.selected);
        return Transform.translate(
          offset: Offset(0, -1.6 * lift),
          child: Transform.scale(
            scale: 1 + .08 * level + .07 * lift,
            child: Glyph(
              '${names[i]}-active',
              size: 28,
              color: Color.lerp(muted, Colors.white, level),
            ),
          ),
        );
      },
    );
  }

  Widget _lens(double itemWidth) => Positioned(
    top: 7.5,
    bottom: 7.5,
    left: 10,
    width: itemWidth - 10,
    child: AnimatedBuilder(
      animation: _motion,
      child: const Glass(
        key: ValueKey('tab-selection'),
        variant: GlassVariant.selection,
        radius: 23,
        borderOpacity: .12,
        child: SizedBox.expand(),
      ),
      builder: (_, glass) {
        final pose = _pose(widget.selected);
        return Transform.translate(
          offset: Offset(itemWidth * pose.center, 0),
          child: Transform.scale(
            scaleX: 1 + pose.stretch,
            scaleY: 1 - pose.stretch * .32,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(23),
                gradient: RadialGradient(
                  center: Alignment(pose.shine, -.85),
                  radius: .9,
                  colors: [
                    Colors.white.withValues(alpha: pose.stretch.abs() * 1.8),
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
  );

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
        void preview(double x) {
          final slot = ((x - 5) / itemWidth - .5).clamp(0.0, 3.0);
          final position = MediaQuery.disableAnimationsOf(context)
              ? slot.roundToDouble()
              : slot;
          if (_move.isAnimating) _move.stop();
          _drag.value = position;
        }

        // A cancelled pointer can also end an already accepted horizontal drag.
        return Listener(
          onPointerCancel: (_) => _release(cancel: true),
          child: GestureDetector(
            excludeFromSemantics: true,
            onHorizontalDragStart: (d) => preview(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => preview(d.localPosition.dx),
            onHorizontalDragEnd: (_) => _release(),
            child: Stack(
              children: [
                _lens(itemWidth),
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
                            selected: i == widget.selected,
                            onTap: () => widget.onChange(i),
                            child: Center(child: _icon(i)),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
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
