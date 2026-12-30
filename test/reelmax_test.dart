import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:reelmax/src/app.dart';
import 'package:reelmax/src/design.dart';
import 'package:reelmax/src/detail.dart' show reelRoute;
import 'package:reelmax/src/home.dart';
import 'package:reelmax/src/data.dart';
import 'package:reelmax/src/media.dart';
import 'package:reelmax/src/player_panels.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/account_ui.dart' show AccountFrame, AccountRow;
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/live_account.dart';
import 'package:reelmax/src/live_store.dart';
import 'package:reelmax/src/profile.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'api_test.dart' show MemorySessionStorage, response;
import 'support/fake_video.dart';
import 'support/poppins.dart';

// Screenshot comparisons need the same soft shadows as the running app.
class _VisualTestBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

void main() {
  _VisualTestBinding();
  late FakeVideoPlatform video;
  setUp(() {
    video = FakeVideoPlatform();
    VideoPlayerPlatform.instance = video;
  });
  Future<void> prepareScreen(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      debugDefaultTargetPlatformOverride = null;
    });
    await loadPoppins();
    final loader = FontLoader('Commissioner')
      ..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf'));
    await loader.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  }

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(390, 844),
  }) async {
    await prepareScreen(tester, size);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.pumpWidget(
      const RepaintBoundary(
        key: ValueKey('capture'),
        child: ReelMaxApp(demo: true),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(ReelMaxApp));
    await tester.runAsync(() async {
      for (final file in Directory('assets').listSync().whereType<File>()) {
        if (file.path.endsWith('.png') || file.path.endsWith('.jpg')) {
          await precacheImage(
            AssetImage(file.path.replaceAll('\\', '/')),
            context,
          );
        }
      }
      for (final bytes in video.frames.values) {
        await precacheImage(MemoryImage(bytes), context);
      }
    });
    await tester.pumpAndSettle();
  }

  Future<void> settleControls(WidgetTester tester) async {
    await tester.pump();
    if (find
        .byKey(const ValueKey('episode-playing-bars'))
        .evaluate()
        .isNotEmpty) {
      // The current episode indicator loops while the sheet is open.
      await tester.pump(const Duration(milliseconds: 600));
    } else {
      await tester.pumpAndSettle();
    }
  }

  Future<void> shot(
    WidgetTester tester,
    String name, {
    double pixelRatio = 1,
  }) async {
    await tester.pump(const Duration(seconds: 2));
    await settleControls(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('capture')),
    );
    await tester.runAsync(() async {
      final picture = await boundary.toImage(pixelRatio: pixelRatio);
      final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/verification/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      picture.dispose();
    });
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settleControls(tester);
  }

  void checkAccountActions(WidgetTester tester, String prefix) {
    final cancel = find.byKey(ValueKey('$prefix-cancel'));
    final confirm = find.byKey(ValueKey('$prefix-confirm'));
    final left = tester.getRect(cancel);
    final right = tester.getRect(confirm);
    expect(left.size, right.size);
    expect(left.top, right.top);
    expect(left.right, lessThan(right.left));
    Glass surface(Finder action) => tester.widget<Glass>(
      find.descendant(of: action, matching: find.byType(Glass)),
    );
    expect(surface(cancel).variant, GlassVariant.control);
    expect(surface(confirm).variant, GlassVariant.play);
    final label = find.descendant(of: confirm, matching: find.byType(Text));
    expect(tester.widget<Text>(label).style!.color, canvasColor);
    expect(tester.takeException(), isNull);
  }

  Future<void> accountTap(WidgetTester tester, String key) async {
    final target = find.byKey(ValueKey(key));
    await tester.ensureVisible(target);
    await settleControls(tester);
    await tap(tester, target);
  }

  Future<void> signOut(WidgetTester tester) async {
    await accountTap(tester, 'profile-sign-out');
    await tap(tester, find.byKey(const ValueKey('profile-sign-out-confirm')));
  }

  Future<void> accountEnter(
    WidgetTester tester,
    String key,
    String value,
  ) async {
    final target = find.byKey(ValueKey(key));
    await tester.ensureVisible(target);
    await tester.enterText(target, value);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testWidgets('route texture cap preserves the native content scale', (
    tester,
  ) async {
    const content = SizedBox(key: ValueKey('native-content'));
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(devicePixelRatio: 3),
        child: TransitionSnapshot(
          routeSurface: true,
          active: true,
          child: content,
        ),
      ),
    );
    expect(
      MediaQuery.devicePixelRatioOf(
        tester.element(find.byType(SnapshotWidget)),
      ),
      2,
    );
    expect(
      MediaQuery.devicePixelRatioOf(tester.element(find.byWidget(content))),
      3,
    );
  });

  testWidgets(
    'glass resumes sampling once the loading background is replaced',
    (tester) async {
      for (final solid in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: SolidGlassBackground(
              active: solid,
              child: const Glass(child: SizedBox.square(dimension: 44)),
            ),
          ),
        );
        expect(
          tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
          !solid,
        );
      }
    },
  );

  testWidgets('idle detail still is released after the player covers it', (
    tester,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: nav, home: const SizedBox()),
    );
    unawaited(
      nav.currentState!.push(
        reelRoute(const ColoredBox(color: Colors.black), detail: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    unawaited(
      nav.currentState!.push(
        reelRoute(const ColoredBox(color: Colors.blue), player: true),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(RawImage), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(RawImage, skipOffstage: false), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  Finder label(String text) =>
      find.byWidgetPredicate((w) => w is Pressable && w.label == text);
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets(
    'tab capsule retargets from its current bounds without visiting skipped tabs',
    (tester) async {
      await mount(tester, size: const Size(360, 640));
      Finder tab(int i) => find.byKey(ValueKey('tab-$i'));
      Rect capsule() =>
          tester.getRect(find.byKey(const ValueKey('tab-selection')));
      Rect icon(int i) => tester.getRect(
        find.descendant(of: tab(i), matching: find.byType(Glyph)),
      );
      bool frozen() => tester
          .widgetList<TransitionSnapshot>(find.byType(TransitionSnapshot))
          .any((snapshot) => snapshot.active);
      expect(frozen(), isFalse);
      final initial = capsule();
      await tester.tap(tab(3));
      await tester.pump();
      expect(tester.widget<Pressable>(tab(3)).selected, isTrue);
      expect(
        find.byKey(const ValueKey('category-scroll'), skipOffstage: false),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 95));
      // Keep the first visit live so the profile sections can enter separately.
      expect(frozen(), isFalse);
      final moving = capsule();
      final lifting = icon(3);
      expect(lifting.center.dy, lessThan(tester.getCenter(tab(3)).dy));
      expect(
        moving.width,
        inInclusiveRange(initial.width * 1.1, initial.width * 1.121),
      );
      expect(moving.center.dx, greaterThan(initial.center.dx));
      expect(
        moving.right,
        lessThanOrEqualTo(tester.getRect(tab(3)).right + .01),
      );
      await tester.tap(tab(0));
      await tester.pump();
      expect(capsule(), moving);
      expect(icon(3), lifting);
      expect(frozen(), isFalse);
      await tester.pump(pageEnterMotion);
      expect(capsule(), initial);
      await tester.tap(tab(0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(capsule(), initial);
      await tester.tap(tab(3));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 95));
      expect(frozen(), isTrue);
      await finish(tester);
    },
  );

  testWidgets(
    'tab drag previews locally, cancels and commits only on release',
    (tester) async {
      await mount(tester, size: const Size(360, 640));
      Finder tab(int i) => find.byKey(ValueKey('tab-$i'));
      final lens = find.byKey(const ValueKey('tab-selection'));
      final home = tester.getCenter(tab(0));
      final profile = tester.getCenter(tab(3));
      final between = Offset.lerp(home, profile, .55)!;
      final drag = await tester.startGesture(home);
      await drag.moveTo(between);
      await tester.pump();
      expect(tester.getCenter(lens).dx, closeTo(between.dx, 1));
      expect(tester.widget<Pressable>(tab(0)).selected, isTrue);
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(tester.getCenter(lens), home);
      expect(find.byType(ProfilePage, skipOffstage: false), findsNothing);

      final swipe = await tester.startGesture(home);
      await swipe.moveTo(tester.getCenter(tab(1)));
      await tester.pump();
      await swipe.moveTo(profile - const Offset(12, 0));
      await tester.pump();
      final beforeRelease = tester.getRect(lens);
      expect(find.byType(ProfilePage, skipOffstage: false), findsNothing);
      await swipe.up();
      await tester.pump();
      expect(tester.widget<Pressable>(tab(3)).selected, isTrue);
      expect(tester.getRect(lens), beforeRelease);
      await tester.pumpAndSettle();
      expect(tester.getCenter(lens), profile);
      expect(
        find.byKey(const ValueKey('category-scroll'), skipOffstage: false),
        findsNothing,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'reaction starts at rest, pulses on activation and respects reduced motion',
    (tester) async {
      const icon = SizedBox.square(key: ValueKey('reaction'), dimension: 40);
      Future<void> render(bool active, {bool reduced = false}) =>
          tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Center(
                child: LikeFeedback(active: active, child: icon),
              ),
            ),
          );
      double width() =>
          tester.getRect(find.byKey(const ValueKey('reaction'))).width;
      await render(true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(width(), closeTo(40, .01));
      await render(false);
      await tester.pumpAndSettle();
      await render(true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(width(), greaterThan(42));
      await tester.pump(const Duration(milliseconds: 120));
      expect(width(), closeTo(40, .01));
      await render(false, reduced: true);
      await render(true, reduced: true);
      expect(find.byType(CustomPaint), findsNothing);
      expect(width(), 40);
    },
  );

  testWidgets('poster expands to detail and returns to the tapped card', (
    tester,
  ) async {
    await mount(tester);
    await tap(tester, find.byKey(const ValueKey('tab-1')));
    final source = label('Love Scout');
    final bar = find.byKey(const ValueKey('tab-1'));
    final barY = tester.getCenter(bar).dy;
    await Scrollable.ensureVisible(tester.element(source), alignment: .3);
    await tester.pumpAndSettle();
    final card = tester.getRect(source);
    final flight = find.byKey(const ValueKey('poster-flight'));
    await tester.tap(source);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 72));
    expect(tester.widget<Art>(flight).name, 'poster-love-scout.png');
    final early = tester.getSize(flight);
    expect(early.width, greaterThan(card.width));
    expect(tester.getCenter(bar).dy, greaterThan(barY));
    final title = find.byKey(const ValueKey('detail-title'));
    final titleY = tester.getTopLeft(title).dy;
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getSize(flight).width, greaterThan(early.width));
    expect(tester.getTopLeft(title).dy, lessThan(titleY));
    await tester.pumpAndSettle();
    expect(flight, findsNothing);
    final large = tester.getSize(find.byKey(const ValueKey('detail-poster')));
    await tester.tap(label('Back to previous page'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 108));
    expect(
      tester.getSize(flight).width,
      inExclusiveRange(card.width, large.width),
    );
    await tester.pump(const Duration(milliseconds: 140));
    await tester.pump();
    expect(flight, findsNothing);
    // On landing the source must be visible without a second image fade.
    expect(
      find.descendant(of: source, matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: source, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(source), card);
    expect(tester.getCenter(bar).dy, barY);
    await finish(tester);
  });

  testWidgets(
    'dialogs and sheets animate in and reverse without losing results',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      final panel = find.byKey(const ValueKey('panel'));
      Widget content(BuildContext context) => SizedBox(
        key: const ValueKey('panel'),
        width: 240,
        height: 160,
        child: TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Done'),
        ),
      );
      for (final sheet in [false, true]) {
        final result = sheet
            ? showReelSheet<bool>(context, content)
            : showReelDialog<bool>(
                context: context,
                builder: (context) => Dialog(child: content(context)),
              );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 48));
        final entering = tester.getRect(panel);
        await tester.pumpAndSettle();
        final settled = tester.getRect(panel);
        expect(entering.width, lessThan(settled.width));
        expect(entering.center.dy, greaterThan(settled.center.dy));
        await tester.tap(find.text('Done'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 130));
        expect(tester.getRect(panel).width, lessThan(settled.width));
        await tester.pumpAndSettle();
        expect(await result, isTrue);
        expect(panel, findsNothing);
      }
      await finish(tester);
    },
  );

  testWidgets(
    'library changes panes in both directions below the pinned tabs',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byKey(const ValueKey('tab-2')));
      final history = find.text('History');
      final collect = find.text('Collect');
      final first = find.text('78% · Episode 1').first;
      final saved = find.text('18.6K');
      final header = tester.getCenter(history);
      final x = tester.getTopLeft(first).dx;
      await tester.tap(collect);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 85));
      expect(tester.getCenter(history), header);
      expect(tester.getTopLeft(first).dx, lessThan(x));
      final incomingX = tester.getTopLeft(saved).dx;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(saved).dx, lessThan(incomingX));
      expect(find.text('78% · Episode 1'), findsNothing);
      await tester.tap(history);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 85));
      expect(tester.getTopLeft(first).dx, lessThan(x));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(first).dx, x);
      expect(saved, findsNothing);
      await finish(tester);
    },
  );

  testWidgets('profile sections arrive in order only on the first visit', (
    tester,
  ) async {
    await mount(tester);
    final profile = find.byKey(const ValueKey('tab-3'));
    double y(String key) => tester.getCenter(find.byKey(ValueKey(key))).dy;
    await tester.tap(profile);
    await tester.pump();
    final name = y('profile-name');
    final coins = y('profile-top-up');
    await tester.pump(const Duration(milliseconds: 78));
    expect(y('profile-name'), lessThan(name));
    expect(y('profile-top-up'), closeTo(coins, .01));
    await tester.pumpAndSettle();
    final settled = y('profile-top-up');
    expect(settled, lessThan(coins));
    await tap(tester, find.byKey(const ValueKey('tab-0')));
    await tester.tap(profile);
    await tester.pump();
    expect(y('profile-top-up'), closeTo(settled, .01));
    await finish(tester);
  });

  testWidgets('both tabs move, reversing keeps their edges together', (
    tester,
  ) async {
    await mount(tester);
    Finder tab(int i) => find.byKey(ValueKey('tab-$i'));
    Rect page(int i) => tester.getRect(
      find.descendant(
        of: find.byKey(ValueKey(('tab-page', i))),
        matching: find.byWidgetPredicate(
          (w) => w is TransitionSnapshot && w.page == i,
        ),
      ),
    );
    final width = page(0).width;
    await tester.tap(tab(2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 112));
    final split = page(0).right;
    expect(split, inExclusiveRange(0, width));
    expect(page(2).left, closeTo(split, .01));
    await tester.tap(tab(0));
    await tester.pump();
    expect(page(0).right, closeTo(split, .01));
    expect(page(2).left, closeTo(split, .01));
    await tester.pump(const Duration(milliseconds: 120));
    expect(page(0).right, greaterThan(split));
    await tester.pumpAndSettle();
    expect(page(0).left, 0);
    expect(find.byKey(const ValueKey('list-edit')), findsNothing);
    await finish(tester);
  });

  testWidgets('page entrance preserves input and reverses safely mid-flight', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    void open() => navigator.currentState!.push(
      reelRoute(
        const AccountFrame(
          title: 'Search',
          footer: Text('Continue'),
          children: [TextField(), Text('Results')],
        ),
      ),
    );
    open();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final start = tester.getCenter(find.text('Continue'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getCenter(find.text('Continue')).dx, lessThan(start.dx));
    await tester.enterText(find.byType(TextField), 'Drama');
    await tester.pumpAndSettle();
    expect(find.text('Drama'), findsOneWidget);
    expect(tester.getCenter(find.text('Continue')).dy, lessThan(start.dy));
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    open();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(AccountFrame), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late results arrive once and still move out on back', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final loaded = ValueNotifier(false);
    addTearDown(loaded.dispose);
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    navigator.currentState!.push(
      reelRoute(
        ValueListenableBuilder<bool>(
          valueListenable: loaded,
          builder: (_, ready, _) => AccountFrame(
            title: 'Search',
            children: [
              const TextField(),
              if (ready)
                const Text('Story')
              else
                const SizedBox(height: 80, child: Text('Loading')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    loaded.value = true;
    await tester.pump();
    double y() => tester.getCenter(find.text('Story')).dy;
    final start = y();
    await tester.pump(const Duration(milliseconds: 145));
    final middle = y();
    await tester.pumpAndSettle();
    final settled = y();
    expect(middle, inExclusiveRange(settled, start));
    await tester.enterText(find.byType(TextField), 'new query');
    await tester.pump();
    expect(y(), settled);
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 165));
    expect(y(), greaterThan(settled));
    await tester.pumpAndSettle();
    expect(find.text('Story'), findsNothing);
  });

  testWidgets('reduced motion switches tab and page immediately', (
    tester,
  ) async {
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    await mount(tester);
    final profile = find.byKey(const ValueKey('tab-3'));
    await tester.tap(profile);
    await tester.pump();
    expect(
      tester.getCenter(find.byKey(const ValueKey('tab-selection'))),
      tester.getCenter(profile),
    );
    expect(tester.getTopLeft(find.byType(ProfilePage)).dx, 0);
    final coins = find.byKey(const ValueKey('profile-top-up'));
    final position = tester.getCenter(coins);
    await tester.pump(pageEnterMotion);
    expect(tester.getCenter(coins), position);
    final home = find.byKey(const ValueKey('tab-0'));
    final swipe = await tester.startGesture(tester.getCenter(profile));
    await swipe.moveTo(tester.getCenter(home) + const Offset(15, 0));
    await tester.pump();
    expect(
      tester.getCenter(find.byKey(const ValueKey('tab-selection'))),
      tester.getCenter(home),
    );
    await swipe.up();
    await tester.pump();
    expect(tester.widget<Pressable>(home).selected, isTrue);
    await finish(tester);
  });

  testWidgets('tab cache retains category position and genre selection', (
    tester,
  ) async {
    await mount(tester);
    await tap(tester, find.byKey(const ValueKey('tab-1')));
    await tap(tester, find.text('Action'));
    final category = find.byKey(const ValueKey('category-scroll'));
    await tester.drag(category, const Offset(0, -420));
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: category, matching: find.byType(Scrollable)).first,
    );
    final offset = scroll.position.pixels;
    expect(offset, greaterThan(100));
    await tap(tester, find.byKey(const ValueKey('tab-3')));
    await tap(tester, find.byKey(const ValueKey('tab-1')));
    final restored = tester.state<ScrollableState>(
      find.descendant(of: category, matching: find.byType(Scrollable)).first,
    );
    expect(identical(scroll, restored), isTrue);
    expect(restored.position.pixels, offset);
    final action = tester.widget<Pressable>(
      find
          .ancestor(of: find.text('Action'), matching: find.byType(Pressable))
          .first,
    );
    expect(action.selected, isTrue);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'reference tour: tabs, filters, Next, details, player, search and list',
    (tester) async {
      await mount(tester);
      expect(find.text('Battle Of Two Cities'), findsOneWidget);
      await shot(tester, '01-today');
      await tap(tester, find.text('Top'));
      expect(find.text('已切换到 Top'), findsNothing);
      await tap(tester, find.byKey(const ValueKey('next-teaser')));
      expect(find.text('Redline'), findsOneWidget);
      await shot(tester, '01b-today-redline');
      await tap(tester, find.byKey(const ValueKey('next-collapse')));
      await tester.drag(
        find.byKey(const ValueKey('hero-open')),
        const Offset(0, -140),
      );
      await tester.pumpAndSettle();
      expect(find.text('Battle Of Two Cities'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('next-expand')));
      await tap(tester, find.byKey(const ValueKey('hero-open')));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-title'))).data,
        'Battle Of Two Cities',
      );
      final detailPage = find.byKey(const ValueKey('detail-page'));
      expect(find.byKey(const ValueKey('tab-0')), findsNothing);
      final beforeDrag = tester.getRect(detailPage);
      final gesture = await tester.startGesture(const Offset(230, 240));
      await gesture.moveBy(const Offset(-120, 190));
      await tester.pump();
      expect(tester.getRect(detailPage), beforeDrag);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(detailPage, findsOneWidget);
      expect(tester.getRect(detailPage), beforeDrag);
      await shot(tester, '02-detail');
      await tap(tester, label('Like'));
      expect(find.text('1365'), findsOneWidget);
      await tap(tester, label('Watch Trailer'));
      expect(detailPage, findsNothing);
      expect(find.text('Episodes 03'), findsOneWidget);
      await shot(tester, '03-player');
      await tap(tester, find.byKey(const ValueKey('player-collect')));
      expect(find.text('Saved'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('player-like')));
      await tap(tester, find.byKey(const ValueKey('player-list')));
      expect(find.byKey(const ValueKey('episode-panel')), findsOneWidget);
      await tap(tester, label('Close Episodes'));
      await tester.dragFrom(const Offset(110, 430), const Offset(0, -130));
      await tester.pumpAndSettle();
      expect(find.text('Episodes 04'), findsOneWidget);
      expect(find.text('已切换到下一集'), findsNothing);
      expect(find.text('下滑切换剧集'), findsNothing);
      await tester.tapAt(const Offset(175, 410));
      await tester.pumpAndSettle();
      expect(label('Play'), findsOneWidget);
      await tester.tapAt(const Offset(280, 816));
      await tester.pumpAndSettle();
      expect(video.positions.values.any((p) => p.inSeconds > 10), isTrue);
      await tap(tester, label('Back to details'));
      await tap(tester, label('Back to previous page'));
      await tap(tester, find.byKey(const ValueKey('tab-1')));
      expect(find.text('Explore Genres'), findsOneWidget);
      await shot(tester, '04-category');
      await tester.drag(
        find.byKey(const ValueKey('category-scroll')),
        const Offset(0, -620),
      );
      await tester.pumpAndSettle();
      await shot(tester, '05-category-more');
      await tap(tester, find.byKey(const ValueKey('tab-2')));
      expect(find.text('78% · Episode 1'), findsWidgets);
      await shot(tester, '06-history');
      await tap(tester, find.text('Collect'));
      expect(find.text('18.6K'), findsOneWidget);
      await shot(tester, '07-collect');
      await tap(tester, find.byKey(const ValueKey('list-edit')));
      await tap(tester, label('Remove My Sister Covets MyFiancé').first);
      expect(find.text('18.6K'), findsNothing);
      await tap(tester, find.text('History'));
      await tester.drag(
        label('Open My Sister Covets MyFiancé').first,
        const Offset(-100, 0),
      );
      await tester.pumpAndSettle();
      await shot(tester, '08-list-swipe');
      await tap(tester, label('Delete My Sister Covets MyFiancé').first);
      expect(find.text('78% · Episode 1'), findsNWidgets(3));
      await tap(tester, find.byKey(const ValueKey('tab-3')));
      await tap(tester, find.byKey(const ValueKey('profile-search')));
      await shot(tester, '09-search');
      await tester.enterText(find.byKey(const ValueKey('search-input')), 'red');
      await tester.pumpAndSettle();
      expect(find.text('Redline'), findsOneWidget);
      expect(find.text('Afterlight'), findsNothing);
      await tap(tester, label('Clear search'));
      expect(find.text('Afterlight'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'every drama card opens its own detail and returns to its source',
    (tester) async {
      await mount(tester);
      void expectDrama(String title, String image) {
        expect(
          tester.widget<Text>(find.byKey(const ValueKey('detail-title'))).data,
          title,
        );
        expect(
          tester.widget<Art>(find.byKey(const ValueKey('detail-poster'))).name,
          image,
        );
      }

      Future<void> visit(
        Finder card,
        String title,
        String image, {
        bool bottomEdge = false,
      }) async {
        await Scrollable.ensureVisible(tester.element(card), alignment: .3);
        await tester.pumpAndSettle();
        if (bottomEdge) {
          final box = tester.getRect(card);
          await tester.tapAt(Offset(box.center.dx, box.bottom - 8));
          await tester.pumpAndSettle();
        } else {
          await tap(tester, card);
        }
        expectDrama(title, image);
        await tap(tester, label('Back to previous page'));
        expect(find.byKey(const ValueKey('detail-page')), findsNothing);
      }

      await tap(tester, find.byKey(const ValueKey('hero-open')));
      expectDrama(features[0].title, features[0].image);
      await tap(tester, label('Like'));
      await tap(tester, label('Back to previous page'));
      await tap(tester, find.byKey(const ValueKey('next-teaser')));
      await tap(tester, find.byKey(const ValueKey('hero-open')));
      expectDrama(features[1].title, features[1].image);
      expect(label('Like'), findsOneWidget);
      await tap(tester, label('Like'));
      await tap(tester, label('Back to previous page'));

      await tap(tester, find.byKey(const ValueKey('tab-1')));
      for (final asset in [
        'history-fight-club.png',
        'history-fashion.png',
        'history-crowd.png',
      ]) {
        await visit(
          find.byKey(ValueKey('category-$asset')),
          'My Sister Covets',
          asset,
        );
      }
      for (final (title, asset) in [
        ('Love Scout', 'poster-love-scout.png'),
        ('One of Them Days', 'poster-one-of-them-days.png'),
        ('Steve', 'poster-steve.png'),
        ('Obsession', 'poster-obsession.png'),
        ('Then You Run', 'poster-then-you-run.png'),
        ('The Best Horror Movie', 'poster-horror.png'),
      ]) {
        await visit(
          label(title),
          title,
          asset,
          bottomEdge: title == 'Love Scout',
        );
      }
      for (final asset in [
        'poster-film-yourself.png',
        'poster-agent-husband.png',
        'poster-john-wick.png',
      ]) {
        await visit(
          find.byKey(ValueKey('category-$asset')),
          'My Sister Covets',
          asset,
        );
      }
      for (final (title, asset) in [
        ('The Chosen One', 'poster-chosen-one.png'),
        ('Greendale', 'poster-greendale.png'),
        ('Euphoria', 'euphoria-cover.png'),
        ('Fight Club', 'fight-club-cover.jpg'),
      ]) {
        for (
          var attempt = 0;
          label(title).evaluate().isEmpty && attempt < 4;
          attempt++
        ) {
          await tester.drag(
            find.byKey(const ValueKey('cinema-scroll')),
            const Offset(-220, 0),
          );
          await tester.pumpAndSettle();
        }
        await visit(label(title), title, asset);
      }
      await visit(
        label('Unlimited Drama'),
        'Unlimited Drama',
        'unlimited-drama-art.png',
      );

      await tap(tester, find.byKey(const ValueKey('tab-2')));
      for (var i = 0; i < history.length; i++) {
        await visit(
          label('Open ${history[i].title}').at(i),
          history[i].title,
          history[i].image,
        );
      }
      await tap(tester, find.text('Collect'));
      for (var i = 0; i < collected.length; i++) {
        await visit(
          label('Open ${collected[i].title}').at(i),
          collected[i].title,
          collected[i].image,
        );
      }
      await tap(tester, find.byKey(const ValueKey('tab-3')));
      await tap(tester, find.byKey(const ValueKey('profile-search')));
      for (final drama in searchDramas) {
        await visit(label('Open ${drama.title}'), drama.title, drama.image);
      }
      await tester.enterText(find.byKey(const ValueKey('search-input')), 'red');
      await tester.pumpAndSettle();
      await tap(tester, label('Open Redline'));
      expect(label('Unlike'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail-page')), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('search-input')))
            .controller!
            .text,
        'red',
      );
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets('detail shows fixed content and opens the selected episode', (
    tester,
  ) async {
    await mount(tester);
    await tap(tester, find.byKey(const ValueKey('hero-open')));
    final synopsis = tester.widget<Text>(
      find.byKey(const ValueKey('detail-synopsis')),
    );
    expect(synopsis.data!.length, greaterThan(160));
    await tap(tester, find.text('More'));
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('detail-synopsis')))
          .maxLines,
      isNull,
    );
    await tap(tester, find.text('Less'));
    await tester.drag(
      find.byKey(const ValueKey('detail-scroll')),
      const Offset(0, -420),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-cast')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('detail-recommendations')),
      findsOneWidget,
    );
    await shot(tester, '02b-detail-content');
    await tap(tester, find.byKey(const ValueKey('detail-episode-1')));
    expect(find.text('Episodes 04'), findsOneWidget);
    await tap(tester, label('Back to details'));
    expect(find.byKey(const ValueKey('detail-episodes')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('cold start tolerates an initially empty Android surface', (
    tester,
  ) async {
    await mount(tester, size: Size.zero);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('Battle Of Two Cities'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('home swipes only with Next collapsed and settles continuously', (
    tester,
  ) async {
    await mount(tester);
    Finder video(int index) => find.descendant(
      of: find.byKey(ValueKey('home-video-$index')),
      matching: find.byType(PreviewVideo),
    );
    await tester.drag(
      find.byKey(const ValueKey('home-swipe')),
      const Offset(0, -540),
    );
    await tester.pumpAndSettle();
    expect(find.text('Battle Of Two Cities'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('next-collapse')));
    final gesture = await tester.startGesture(const Offset(110, 740));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump();
    final start = tester.getTopLeft(video(0)).dy;
    await gesture.moveBy(const Offset(0, -240));
    await tester.pump();
    expect(tester.getTopLeft(video(0)).dy, closeTo(start - 240, .1));
    await gesture.moveBy(const Offset(0, -280));
    await tester.pump();
    final beforeRelease = tester.getTopLeft(video(0)).dy;
    expect(beforeRelease, closeTo(start - 520, .1));
    expect(
      tester.getBottomLeft(video(0)).dy,
      closeTo(tester.getTopLeft(video(1)).dy, .1),
    );
    await gesture.up();
    await tester.pump();
    expect(tester.getTopLeft(video(0)).dy, closeTo(beforeRelease, .1));
    await tester.pumpAndSettle();
    expect(find.text('Redline'), findsOneWidget);

    // A vertical drag beginning on a filter still changes the video.
    final reverse = await tester.startGesture(
      tester.getCenter(find.text('Top')),
    );
    await reverse.moveBy(const Offset(0, 24));
    await tester.pump();
    await reverse.moveBy(const Offset(0, 540));
    await tester.pump();
    expect(tester.getTopLeft(video(1)).dy, greaterThan(500));
    await reverse.up();
    await tester.pumpAndSettle();
    expect(find.text('Battle Of Two Cities'), findsOneWidget);
    expect(find.text('已切换到 Top'), findsNothing);

    final canceled = await tester.startGesture(const Offset(110, 500));
    await canceled.moveBy(const Offset(0, -24));
    await tester.pump();
    await canceled.moveBy(const Offset(0, -40));
    await tester.pump();
    await canceled.cancel();
    await tester.pump();
    expect(tester.getTopLeft(video(0)).dy, lessThan(0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(video(0)).dy, closeTo(0, .1));
    expect(find.text('Battle Of Two Cities'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('expanded Next advances on tap with a slower zoom transition', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('next-teaser')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final dynamic state = tester.state(find.byType(HomePage));
    expect(state.expanding, isTrue);
    expect(state.feature, 0);
    // Repeated taps during expansion must not skip another video.
    await tester.tap(find.byKey(const ValueKey('next-teaser')));
    await tester.pumpAndSettle();
    expect(state.expanding, isFalse);
    expect(state.feature, 1);
    expect(find.text('Redline'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'player drags across a full screen from controls, reverses and auto-advances',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byKey(const ValueKey('hero-open')));
      await tap(tester, label('Watch Trailer'));
      Finder videoFrame(String name) => find.descendant(
        of: find.byKey(ValueKey('player-$name-video')),
        matching: find.byType(VideoCover),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('player-like'))),
      );
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      final start = tester.getTopLeft(videoFrame('current')).dy;
      await gesture.moveBy(const Offset(0, -240));
      await tester.pump();
      expect(
        tester.getTopLeft(videoFrame('current')).dy,
        closeTo(start - 240, .1),
      );
      await gesture.moveBy(const Offset(0, -280));
      await tester.pump();
      final beforeRelease = tester.getTopLeft(videoFrame('current')).dy;
      expect(beforeRelease, closeTo(start - 520, .1));
      expect(
        tester.getBottomLeft(videoFrame('current')).dy,
        closeTo(tester.getTopLeft(videoFrame('adjacent')).dy, .1),
      );
      await gesture.up();
      await tester.pump();
      expect(
        tester.getTopLeft(videoFrame('current')).dy,
        closeTo(beforeRelease, .1),
      );
      await tester.pumpAndSettle();
      expect(find.text('Episodes 04'), findsOneWidget);
      expect(
        tester
            .widget<Pressable>(find.byKey(const ValueKey('player-like')))
            .selected,
        isFalse,
      );

      await tester.dragFrom(const Offset(110, 180), const Offset(0, 560));
      await tester.pumpAndSettle();
      expect(find.text('Episodes 03'), findsOneWidget);
      final shortDrag = await tester.startGesture(const Offset(110, 500));
      await shortDrag.moveBy(const Offset(0, -24));
      await tester.pump();
      await shortDrag.moveBy(const Offset(0, -30));
      await tester.pump();
      await shortDrag.up();
      await tester.pumpAndSettle();
      expect(find.text('Episodes 03'), findsOneWidget);
      expect(tester.getTopLeft(videoFrame('current')).dy, closeTo(0, .1));
      final currentId = video.playing.entries
          .singleWhere((entry) => entry.value)
          .key;
      video.complete(currentId);
      await tester.pumpAndSettle();
      expect(find.text('Episodes 04'), findsOneWidget);
      expect(video.playing.values.where((playing) => playing), hasLength(1));
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'collection uses yellow feedback and episode sheet enforces its locks',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byKey(const ValueKey('hero-open')));
      await tap(tester, label('Watch Trailer'));
      final collect = find.byKey(const ValueKey('player-collect'));
      await tap(tester, collect);
      expect(tester.widget<Pressable>(collect).selected, isTrue);
      final bookmark = tester.widget<Glyph>(
        find.descendant(of: collect, matching: find.byType(Glyph)),
      );
      expect(bookmark.name, 'bookmark-active');
      expect(bookmark.color, collectionYellow);
      await shot(tester, '12-player-saved');
      await tap(tester, find.byKey(const ValueKey('player-list')));
      expect(find.byKey(const ValueKey('episode-panel')), findsOneWidget);
      expect(video.playing.values.where((playing) => playing), isEmpty);
      for (var number = 1; number <= 20; number++) {
        expect(find.byKey(ValueKey('episode-option-$number')), findsOneWidget);
        expect(
          find.byKey(ValueKey('episode-lock-$number')),
          number > 5 ? findsOneWidget : findsNothing,
        );
      }
      expect(
        tester
            .widget<Pressable>(find.byKey(const ValueKey('episode-option-3')))
            .selected,
        isTrue,
      );
      await shot(tester, '13-player-episodes');
      await tap(tester, find.byKey(const ValueKey('episode-option-20')));
      expect(find.text('Episode 20 is locked'), findsOneWidget);
      expect(find.text('Episodes 03'), findsOneWidget);
      expect(find.byKey(const ValueKey('episode-panel')), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('episode-option-1')));
      expect(find.byKey(const ValueKey('episode-panel')), findsNothing);
      expect(find.text('Episodes 01'), findsOneWidget);
      expect(video.playing.values.where((playing) => playing), hasLength(1));
      await tap(tester, find.byKey(const ValueKey('player-list')));
      expect(
        tester
            .widget<Pressable>(find.byKey(const ValueKey('episode-option-1')))
            .selected,
        isTrue,
      );
      await tap(tester, find.byKey(const ValueKey('episode-option-5')));
      expect(find.text('Episodes 05'), findsOneWidget);
      await tester.dragFrom(const Offset(110, 680), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('Episodes 01'), findsOneWidget);
      await tap(tester, collect);
      expect(tester.widget<Pressable>(collect).selected, isFalse);
      expect(
        tester
            .widget<Glyph>(
              find.descendant(of: collect, matching: find.byType(Glyph)),
            )
            .name,
        'player-bookmark',
      );
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'quality options remember selection and sheets preserve paused playback',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byKey(const ValueKey('hero-open')));
      await tap(tester, label('Watch Trailer'));
      await tap(tester, label('Pause'));
      final controller = tester
          .widget<VideoCover>(
            find.descendant(
              of: find.byKey(const ValueKey('player-current-video')),
              matching: find.byType(VideoCover),
            ),
          )
          .controller;
      await controller.seekTo(const Duration(seconds: 9));
      await tester.pumpAndSettle();
      var selected = '4K';
      for (final quality in playerQualities) {
        await tap(tester, find.byKey(const ValueKey('player-quality')));
        expect(find.byKey(const ValueKey('quality-panel')), findsOneWidget);
        expect(
          tester
              .widget<Pressable>(
                find.byKey(ValueKey('quality-option-$selected')),
              )
              .selected,
          isTrue,
        );
        for (final option in playerQualities) {
          expect(
            find.byKey(ValueKey('quality-option-$option')),
            findsOneWidget,
          );
        }
        if (quality == '720p') await shot(tester, '14-player-quality');
        await tap(tester, find.byKey(ValueKey('quality-option-$quality')));
        expect(find.byKey(const ValueKey('quality-panel')), findsNothing);
        expect(label('Quality $quality'), findsOneWidget);
        if (quality == '1080p') await shot(tester, '14b-player-quality-1080p');
        expect(controller.value.position, const Duration(seconds: 9));
        expect(controller.value.isPlaying, isFalse);
        selected = quality;
      }
      await tap(tester, find.byKey(const ValueKey('player-list')));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('episode-panel')), findsNothing);
      expect(find.text('Episodes 03'), findsOneWidget);
      expect(controller.value.isPlaying, isFalse);
      await tap(tester, label('Play'));
      await tap(tester, find.byKey(const ValueKey('player-quality')));
      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quality-panel')), findsNothing);
      expect(controller.value.isPlaying, isTrue);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets('player sheets fit a narrow phone with a bottom safe area', (
    tester,
  ) async {
    await mount(tester, size: const Size(360, 640));
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetPadding);
    await tap(tester, find.byKey(const ValueKey('hero-open')));
    await tap(tester, label('Watch Trailer'));
    for (final control in ['list', 'quality']) {
      await tap(tester, find.byKey(ValueKey('player-$control')));
      expect(tester.takeException(), isNull);
      final panel = find.byType(PlayerPanel);
      expect(tester.getRect(panel).top, greaterThanOrEqualTo(36));
      expect(tester.getRect(panel).bottom, lessThanOrEqualTo(640));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await finish(tester);
  });

  testWidgets('coin history automatically appends one page at the bottom', (
    tester,
  ) async {
    await prepareScreen(tester, const Size(360, 720));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final nextPage = Completer<void>();
    const scene =
        'OATHBEAST — Struggling in the water, the white owl guides the breathing rhythm.';
    final requests = <String>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        expect(request.url.path, endsWith('/user/coinRecord/list'));
        final page = request.url.queryParameters['page']!;
        requests.add(page);
        if (page == '2') await nextPage.future;
        if (requests.length == 3) return response([]);
        return response({
          'pages': 2,
          'records': page == '1'
              ? [
                  {
                    'description': 'Interactive story unlock · $scene',
                    'coin': -30,
                    'balance': 940,
                    'createdAt': '2026-12-11 14:33:37',
                  },
                  {
                    'description':
                        'Interactive story unlock · OATHBEAST — Final showdown with Hollow: keep attacking, or stop?',
                    'coin': '-30',
                    'balance': 970,
                    'createdAt': '2026-12-11T14:24:51',
                  },
                  {
                    'description':
                        'Interactive story unlock · OATHBEAST — Varro offers a deal.',
                    'coin': -30,
                    'balance': 1000,
                    'createdAt': '2026-12-11 14:23:30',
                  },
                  {
                    'name': '',
                    'recordInfo': 'Coin top-up',
                    'coin': 1000,
                    'balance': 1030,
                    'createdAt': '2026-12-11 12:03:00',
                  },
                  {
                    'title': 'Episode unlock',
                    'coin': -10,
                    'balance': 30,
                    'createdAt': '2026-12-11 10:15:00',
                  },
                  {
                    'title': 'Daily reward',
                    'coin': 10,
                    'balance': 40,
                    'createdAt': '2026-12-11 09:00:00',
                  },
                ]
              : [
                  {
                    'title': 'Bonus',
                    'amount': 30,
                    'createdAt': '2026-12-11 08:30:00',
                  },
                  {'title': 'Adjustment', 'coin': 0, 'createdAt': '2026-12-10'},
                ],
        });
      }),
    );
    final store = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await api.setToken('test-session');
    store.signIn('viewer@example.com');
    store.user!.balance = 940;
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('capture'),
        child: AccountScope(
          store: store,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: Brightness.dark,
              fontFamily: 'Commissioner',
            ),
            home: const Scaffold(body: LiveRecordsPage(coins: true)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await shot(tester, 'coin-history-live', pixelRatio: 2);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.text('940'), findsOneWidget);
    expect(find.text('Interactive story unlock'), findsNWidgets(3));
    expect(find.text(scene), findsOneWidget);
    expect(find.text('−30'), findsNWidgets(3));
    expect(find.text('Balance 1,000'), findsOneWidget);
    expect(find.text('14:33'), findsOneWidget);
    expect(find.text('+1,000'), findsOneWidget);
    expect(
      tester.getTopRight(find.text('−30').first).dx,
      closeTo(tester.getTopRight(find.text('+1,000')).dx, 1),
    );
    expect(find.text('Dec 11, 2026'), findsOneWidget);
    tester.view.physicalSize = const Size(320, 568);
    await shot(tester, 'coin-history-narrow', pixelRatio: 2);
    expect(
      tester.getCenter(find.text('Interactive story unlock').first).dy,
      closeTo(tester.getCenter(find.text('−30').first).dy, 2),
    );
    expect(
      tester.getTopRight(find.text('Balance 940')).dx,
      closeTo(tester.getTopRight(find.text('−30').first).dx, 1),
    );
    expect(find.text('Load more'), findsNothing);
    expect(requests, ['1']);
    final list = find.byType(SingleChildScrollView);
    await tester.drag(list, const Offset(0, -400));
    await tester.pump();
    expect(requests, ['1', '2']);
    await tester.drag(list, const Offset(0, -300));
    await tester.pump();
    expect(requests, ['1', '2']);
    nextPage.complete();
    await tester.pumpAndSettle();
    await tester.drag(list, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('Dec 11, 2026'), findsOneWidget);
    expect(find.text('Dec 10, 2026'), findsOneWidget);
    expect(find.text('+30'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(requests, ['1', '2']);
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: const MaterialApp(home: LiveRecordsPage(coins: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, ['1', '2', '1']);
    expect(find.text('No coin activity yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'short coin history fills the screen and stops on a failed or empty page',
    (tester) async {
      final requests = <String>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          final page = request.url.queryParameters['page']!;
          requests.add(page);
          if (requests.length == 2) {
            return response(null, code: 500, message: 'Failed');
          }
          return response({
            'pages': 3,
            'records': [
              if (page == '1') {'title': 'Bonus', 'coin': 30},
            ],
          });
        }),
      );
      final store = AccountStore(api: api);
      addTearDown(api.dispose);
      addTearDown(store.dispose);
      await api.setToken('test-session');
      await tester.pumpWidget(
        AccountScope(
          store: store,
          child: const MaterialApp(home: LiveRecordsPage(coins: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, ['1', '2']);
      expect(find.text('Bonus'), findsOneWidget);
      await tap(tester, find.text('Retry'));
      await tester.pump(const Duration(seconds: 1));
      expect(requests, ['1', '2', '2']);
      expect(find.text('Bonus'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'live subscriptions show plan status, dates and allowed actions',
    (tester) async {
      await prepareScreen(tester, const Size(360, 640));
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const previous = {
        'name': 'Membership Subscription',
        'description': '  ',
        'expirationDate': '2026-12-09',
      };
      Json data = {
        'inactive': [previous],
      };
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          expect(request.method, 'GET');
          if (request.url.path.endsWith(
            '/payment/subscription/plan/change/list',
          )) {
            return response([]);
          }
          expect(request.url.path, endsWith('/payment/subscription/list'));
          return response(data);
        }),
      );
      final store = AccountStore(api: api);
      addTearDown(api.dispose);
      addTearDown(store.dispose);
      await api.setToken('test-session');
      Future<void> showSubscriptions(String image) async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('capture'),
            child: AccountScope(
              store: store,
              child: MaterialApp(
                key: ValueKey(image),
                debugShowCheckedModeBanner: false,
                theme: ThemeData(
                  brightness: Brightness.dark,
                  fontFamily: 'Commissioner',
                ),
                home: const Scaffold(body: LiveSubscriptions()),
              ),
            ),
          ),
        );
        await shot(tester, image, pixelRatio: 2);
        expect(tester.takeException(), isNull);
      }

      await showSubscriptions('subscriptions-live');
      expect(find.text('Inactive'), findsOneWidget);
      expect(find.text('Dec 9, 2026'), findsOneWidget);
      expect(
        tester.getCenter(find.text('Reel Max')).dy,
        closeTo(tester.getCenter(find.text('Dec 9, 2026')).dy, 1),
      );
      expect(find.text('Expiration date'), findsNothing);
      expect(find.byIcon(Icons.calendar_today_outlined), findsNothing);
      expect(find.text('  '), findsNothing);
      expect(find.text('Cancel renewal'), findsNothing);
      expect(find.text('Request refund'), findsNothing);
      await tap(tester, find.text('View available plans'));
      expect(find.byType(LivePlanChanges), findsOneWidget);
      await shot(tester, 'available-plans-empty', pixelRatio: 2);
      expect(find.text('No other plans available'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      await back(tester);

      tester.view.physicalSize = const Size(320, 568);
      data = {
        'active': [
          {
            'name': 'Monthly membership',
            'description': 'Monthly access to Reel Max Plus.',
            'expirationDate': '2027-01-09',
            'orderId': 'ORD-42',
            'canCancel': 1,
            'canRefund': '1',
          },
        ],
        'inactive': [previous],
      };
      await showSubscriptions('subscriptions-narrow');
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Inactive'), findsOneWidget);
      expect(find.text('Monthly access to Reel Max Plus.'), findsNothing);
      await tap(tester, find.text('Cancel renewal'));
      expect(find.text('Cancel renewal?'), findsOneWidget);
      checkAccountActions(tester, 'cancel-renewal');
      expect(find.text('Confirm'), findsOneWidget);
      await shot(tester, 'subscriptions-cancel-confirm', pixelRatio: 2);
      await tap(tester, find.text('Cancel'));
      expect(find.text('Cancel renewal?'), findsNothing);
      await tap(tester, find.text('Request refund'));
      expect(
        tester.widget<LiveFeedback>(find.byType(LiveFeedback)).orderId,
        'ORD-42',
      );
      await back(tester);

      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await shot(tester, 'subscriptions-large-text', pixelRatio: 2);
      expect(tester.takeException(), isNull);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      data = {};
      await showSubscriptions('subscriptions-empty');
      expect(find.text('No subscriptions yet'), findsOneWidget);
      expect(find.text('Your subscriptions will appear here.'), findsOneWidget);
      expect(find.text('View available plans'), findsNothing);
      expect(find.text('Dec 9, 2026'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets('live orders show products and copy full IDs on small phones', (
    tester,
  ) async {
    await prepareScreen(tester, const Size(360, 640));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const id = '15-2026121015424410000123456789abcdef1234';
    final requests = <String>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        expect(request.url.path, endsWith('/payment/orderRecord/list'));
        final page = request.url.queryParameters['page']!;
        requests.add(page);
        if (requests.length == 3) return response([]);
        return response({
          'pages': 2,
          'records': page == '1'
              ? [
                  {
                    'orderId': id,
                    'money': 4.99,
                    'payName': 'Apple Pay',
                    'status': 1,
                    'createdAt': '2026-12-10T15:42:45',
                  },
                  {
                    'orderId': '15-20261204141327f0edcba987654321000abcd',
                    'type': 1,
                    'coin': 200,
                    'money': 5.99,
                    'payName': 'Apple Pay',
                    'status': '11',
                    'createdAt': '2026-12-04 14:13:28',
                  },
                  {
                    'orderId': '15-2026120215445100112233445566778899aa',
                    'type': 2,
                    'money': 9.99,
                    'payName': 'Stripe',
                    'status': 0,
                    'createdAt': '2026-12-02T15:45:02',
                  },
                  {
                    'orderId': 'ORD-4',
                    'name': 'Monthly membership',
                    'price': 15,
                    'currency': 'USD',
                    'status': 2,
                  },
                ]
              : [
                  {
                    'orderId': 'ORD-5',
                    'type': 1,
                    'coin': 1200,
                    'money': 4,
                    'status': -1,
                  },
                  {'status': 37},
                ],
        });
      }),
    );
    final store = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await api.setToken('test-session');
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('capture'),
        child: AccountScope(
          store: store,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: Brightness.dark,
              fontFamily: 'Commissioner',
            ),
            home: const Scaffold(body: LiveRecordsPage()),
          ),
        ),
      ),
    );
    void expectAccessibleStatus(String name, String status) {
      expect(find.text(status), findsNothing);
      final title = tester.widget<Text>(find.text(name).last);
      expect(title.semanticsLabel, '$name, $status');
    }

    await shot(tester, 'orders-live', pixelRatio: 2);
    expect(find.text('Order'), findsOneWidget);
    expect(find.text('Membership'), findsOneWidget);
    expect(find.text('200 coins'), findsOneWidget);
    expectAccessibleStatus('Order', 'Paid');
    expectAccessibleStatus('200 coins', 'Paid');
    expectAccessibleStatus('Membership', 'Pending');
    expectAccessibleStatus('Monthly membership', 'Refunded');
    expect(find.text('4.99'), findsOneWidget);
    expect(find.text('5.99'), findsOneWidget);
    expect(
      tester.getCenter(find.text('5.99')).dy,
      closeTo(tester.getCenter(find.text('200 coins')).dy, 1),
    );
    expect(find.text('USD 15.00'), findsOneWidget);
    expect(find.text('Dec 10, 2026 · 15:42'), findsOneWidget);
    expect(find.text(id), findsNothing);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      },
    );
    await tap(tester, label('Copy order ID').first);
    expect(copied, id);
    expect(find.text('Order ID copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    tester.view.physicalSize = const Size(320, 568);
    await shot(tester, 'orders-narrow', pixelRatio: 2);
    expect(
      tester.getSize(find.text('#15-20261204…00abcd')).height,
      tester.getSize(find.text('#ORD-4')).height,
    );
    expect(
      tester.getSize(find.text('Dec 2, 2026 · 15:45')).height,
      tester.getSize(find.text('Dec 10, 2026 · 15:42')).height,
    );
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.text('Load more'), findsNothing);
    expect(requests, ['1']);
    final list = find.byType(SingleChildScrollView);
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(requests, ['1', '2']);
    expect(find.text('1,200 coins'), findsOneWidget);
    expect(find.text('4.00'), findsOneWidget);
    expectAccessibleStatus('1,200 coins', 'Failed');
    expectAccessibleStatus('Order', 'Status 37');
    await tester.ensureVisible(find.text('Order').last);
    await shot(tester, 'orders-statuses', pixelRatio: 2);
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(requests, ['1', '2']);
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: const MaterialApp(home: LiveRecordsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, ['1', '2', '1']);
    expect(find.text('1,200 coins'), findsNothing);
    expect(find.text('No orders yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  test(
    'catalog prices default to dollars and respect the supplied currency',
    () {
      expect(price({'currentCost': 5.99}), r'$5.99');
      expect(price({'price': '5.99', 'currency': 'USD'}), r'$5.99');
      expect(price({'currentCost': 12, 'currency': '€'}), '€12.00');
      expect(price({'currentCost': 12, 'currency': 'CAD'}), 'CAD 12.00');
      expect(price({'currency': 'USD'}), '—');
    },
  );

  testWidgets('store preserves Apple display prices by product ID', (
    tester,
  ) async {
    await prepareScreen(tester, const Size(360, 820));
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    const channel = MethodChannel('reelmax/storefront');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'displayPrices');
      expect(call.arguments, ['points_1', 'points_2', 'points_3']);
      return {'points_2': '17,99 €', 'points_1': r'$5.99'};
    });
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient(
        (request) async => response([
          {'coin': 200, 'appleGoodsId': 'points_1', 'currentCost': 6},
          {
            'coin': 1200,
            'appleGoodsId': 'points_2',
            'currentCost': 19.99,
            'currency': 'USD',
          },
          {'coin': 9000, 'appleGoodsId': 'points_3', 'currentCost': 129.99},
        ]),
      ),
    );
    final store = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: const MaterialApp(home: LiveStorePage(coins: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(r'$5.99'), findsOneWidget);
    expect(find.text(r'Continue · $5.99'), findsOneWidget);
    expect(find.text(r'$129.99'), findsOneWidget);
    await tap(tester, find.text('1,200 coins'));
    expect(find.text('17,99 €'), findsOneWidget);
    expect(find.text('Continue · 17,99 €'), findsOneWidget);
    expect(find.textContaining('USD'), findsNothing);
    await finish(tester);
  });

  testWidgets('memberships and coins use the same single-column offer layout', (
    tester,
  ) async {
    await prepareScreen(tester, const Size(360, 640));
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPadding);
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/subscription/price/list')) {
          return response([
            {
              'name': 'Monthly Subscription Plan',
              'describe': '3,560 Points',
              'currentCost': 34.99,
            },
            {
              'name': 'Weekly Subscription Plan',
              'describe': '980 Points',
              'currentCost': 14.99,
            },
            {
              'name': 'Annual Subscription Plan',
              'describe': '28,200 Points',
              'currentCost': 129.99,
            },
          ]);
        }
        expect(request.url.path, endsWith('/coin/price/list'));
        return response([
          {
            'coin': 200,
            'isMemberSpecial': 1,
            'locked': false,
            'currentCost': 4.79,
          },
          {'coin': 200, 'awardCoin': 0, 'currentCost': 5.99},
          {
            'coin': 1200,
            'isMemberSpecial': 1,
            'locked': false,
            'currentCost': 15.99,
          },
          {
            'coin': 9000,
            'isMemberSpecial': 1,
            'locked': false,
            'currentCost': 104.99,
          },
          {'coin': 1200, 'awardCoin': 0, 'currentCost': 19.99},
          {'coin': 9000, 'awardCoin': 100, 'currentCost': 129.99},
        ]);
      }),
    );
    final store = AccountStore(api: api);
    store.user = DemoAccount(name: 'Viewer', email: '', provider: 'email')
      ..balance = 840;
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('capture'),
        child: AccountScope(
          store: store,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(),
            home: const LiveStorePage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tiles = find.byType(StoreOfferTile);
    void checkRows(int count) {
      expect(tiles, findsNWidgets(count));
      for (var i = 0; i < count; i++) {
        final rect = tester.getRect(tiles.at(i));
        expect(rect.left, 24);
        expect(rect.right, tester.view.physicalSize.width - 24);
        if (i > 0) {
          expect(
            rect.top,
            greaterThanOrEqualTo(tester.getBottomLeft(tiles.at(i - 1)).dy),
          );
        }
      }
      expect(tester.takeException(), isNull);
    }

    checkRows(3);
    expect(find.text('Annual').hitTestable(), findsOneWidget);
    expect(find.text('28,200 Points'), findsOneWidget);
    expect(find.text(r'Continue · $34.99'), findsOneWidget);
    await shot(tester, 'store-memberships', pixelRatio: 2);
    final dots = find.byKey(const ValueKey('store-offer-dot'));
    double dotWidth(int index) => tester.getRect(dots.at(index)).width;
    expect(dotWidth(0), 10);
    expect(dotWidth(1), 0);
    await tester.tap(find.text('Weekly'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    expect(dotWidth(0), inExclusiveRange(0, 10));
    expect(dotWidth(1), inExclusiveRange(0, 10));
    expect(find.textContaining('Continue ·'), findsOneWidget);
    expect(find.text(r'Continue · $14.99'), findsOneWidget);
    await tester.tap(find.text('Annual'));
    await tester.pump();
    expect(find.textContaining('Continue ·'), findsOneWidget);
    expect(find.text(r'Continue · $129.99'), findsOneWidget);
    await tester.pumpAndSettle();
    expect([dotWidth(0), dotWidth(1), dotWidth(2)], [0, 0, 10]);
    await tap(tester, find.text('Coins'));
    checkRows(6);
    expect(find.text('View plans'), findsNothing);
    expect(find.text(r'Continue · $4.79'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Premium offers')).dy,
      lessThan(tester.getTopLeft(find.text('Regular offers')).dy),
    );
    expect(find.text('+0 bonus coins'), findsNothing);
    expect(find.text('+100 bonus coins'), findsOneWidget);
    expect(find.text('1,200 coins'), findsNWidgets(2));
    await shot(tester, 'store-coins', pixelRatio: 2);
    final dispatcher = tester.platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    await tester.tap(find.text('9,000 coins').first);
    await tester.pump();
    expect([dotWidth(0), dotWidth(1), dotWidth(2)], [0, 0, 10]);
    expect(find.text(r'Continue · $104.99'), findsOneWidget);
    dispatcher.clearAccessibilityFeaturesTestValue();
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    checkRows(6);
    await tap(tester, find.text('Membership'));
    checkRows(3);
    await shot(tester, 'store-narrow', pixelRatio: 2);
    await finish(tester);
  });

  testWidgets('locked premium coins open plans and never enter checkout', (
    tester,
  ) async {
    await prepareScreen(tester, const Size(360, 960));
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetPadding);
    var onlyPremium = false;
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        expect(request.method, 'GET');
        final path = request.url.path;
        if (path.endsWith('/user/info')) {
          return response({'id': 24, 'balance': 840});
        }
        if (path.endsWith('/payWay/list')) return response(['Test']);
        if (path.endsWith('/subscription/price/list')) {
          return response([
            {'name': 'Monthly', 'price': 34.99},
          ]);
        }
        expect(path, endsWith('/coin/price/list'));
        return response([
          {
            'id': 11,
            'coin': 200,
            'isMemberSpecial': 1,
            'locked': true,
            'currentCost': 4.79,
          },
          {'id': 12, 'coin': 1200, 'isMemberSpecial': 1, 'currentCost': 15.99},
          {
            'id': 13,
            'coin': 9000,
            'isMemberSpecial': 1,
            'locked': true,
            'currentCost': 104.99,
          },
          if (!onlyPremium) ...[
            {
              'id': 1,
              'coin': 200,
              'isMemberSpecial': 0,
              'locked': false,
              'currentCost': 5.99,
            },
            {
              'id': 3,
              'coin': 1200,
              'isMemberSpecial': 0,
              'locked': false,
              'currentCost': 19.99,
            },
            {
              'id': 7,
              'coin': 9000,
              'isMemberSpecial': 0,
              'locked': false,
              'currentCost': 129.99,
            },
          ],
        ]);
      }),
    );
    await api.setToken('signed-in');
    final store = AccountStore(api: api);
    await store.initialize();
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('capture'),
        child: AccountScope(
          store: store,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(),
            home: const LiveStorePage(coins: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock_outline_rounded), findsNWidgets(3));
    expect(find.text(r'Continue · $5.99'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Regular offers')).dy,
      lessThan(tester.getTopLeft(find.text('Premium offers')).dy),
    );
    await shot(tester, 'store-coin-tiers', pixelRatio: 2);
    await tap(tester, find.text('1,200 coins').first);
    await tap(tester, find.text(r'Continue · $19.99'));
    expect(
      find.descendant(
        of: find.byType(LiveCheckout),
        matching: find.text(r'$19.99'),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<LiveCheckout>(find.byType(LiveCheckout)).offer['id'],
      3,
    );
    await back(tester);
    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    final tabPosition = tester.getTopLeft(find.text('Coins'));
    await tester.ensureVisible(find.text('9,000 coins').last);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Coins')), tabPosition);
    await shot(tester, 'store-coin-locked', pixelRatio: 2);
    final premiumY = tester.getTopLeft(find.text('Premium offers')).dy;
    final marker = find.byKey(const ValueKey('account-segment-indicator'));
    final coinsX = tester.getCenter(marker).dx;
    await tester.tap(find.text('200 coins').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final plans = find.byKey(const ValueKey('store-scroll-0'));
    expect(tester.getTopLeft(plans).dx, lessThan(0));
    expect(
      tester.getTopLeft(find.text('Premium offers')).dy,
      closeTo(premiumY, .5),
    );
    final movingX = tester.getCenter(marker).dx;
    expect(movingX, lessThan(coinsX));
    expect(find.text('Premium offers').hitTestable(), findsNothing);
    expect(find.text(r'Continue · $19.99'), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(plans).dx, 0);
    expect(tester.getCenter(marker).dx, lessThan(movingX));
    expect(find.text('Unlock coin\ndiscounts.'), findsOneWidget);
    expect(find.text('Premium offers'), findsNothing);
    expect(find.text('Monthly').hitTestable(), findsOneWidget);
    expect(find.byType(LiveCheckout), findsNothing);
    onlyPremium = true;
    await tap(tester, find.text('Coins'));
    expect(find.text('Regular offers'), findsNothing);
    expect(find.textContaining('Continue ·'), findsNothing);
    final dispatcher = tester.platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    await tester.tap(find.text('View plans'));
    await tester.pump();
    expect(tester.getTopLeft(plans).dx, 0);
    expect(find.text('Premium offers'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Monthly'), findsOneWidget);
    await finish(tester);
  });

  testWidgets(
    'store tabs stay over My during loading, fast switches and errors',
    (tester) async {
      await prepareScreen(tester, const Size(360, 640));
      final plans = Completer<List<Json>>();
      var coinLoads = 0, planLoads = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/user/info')) {
            return response({'id': 24, 'balance': 840});
          }
          if (request.url.path.endsWith('/subscription/price/list')) {
            planLoads++;
            if (planLoads == 1) return response(await plans.future);
            if (planLoads == 2) {
              return response(null, code: 500, message: 'Offline');
            }
            return response([
              {'name': 'Monthly', 'price': 9.99},
            ]);
          }
          expect(request.url.path, endsWith('/coin/price/list'));
          coinLoads++;
          return response([
            {'coin': 200, 'awardCoin': 0, 'price': 4.79},
          ]);
        }),
      );
      await api.setToken('signed-in');
      final store = AccountStore(api: api);
      await store.initialize();
      addTearDown(api.dispose);
      addTearDown(store.dispose);
      await tester.pumpWidget(
        AccountScope(
          store: store,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Builder(
              builder: (context) => ProfilePage(
                openPage: (page) async =>
                    Navigator.of(context).push(reelRoute(page)),
                openSearch: () {},
              ),
            ),
          ),
        ),
      );
      await accountTap(tester, 'profile-top-up');
      final title = find.text('Membership & coins');
      final header = tester.element(title);
      expect(find.text(r'Continue · $4.79'), findsOneWidget);
      await tester.tap(find.text('Membership'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(title, findsOneWidget);
      expect(tester.element(title), same(header));
      expect(find.text('Coins').hitTestable(), findsOneWidget);
      expect(find.text('Stay for the\nwhole story.'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.textContaining('Continue ·'), findsNothing);

      await tap(tester, find.text('Coins'));
      plans.complete([
        {'name': 'Late plan', 'price': 12.99},
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Late plan'), findsNothing);
      expect(find.text(r'Continue · $4.79'), findsOneWidget);
      await tap(tester, find.text('Coins'));
      expect(coinLoads, 2);
      await tap(tester, find.text('Membership'));
      expect(tester.element(title), same(header));
      expect(find.text('Offline'), findsOneWidget);
      expect(find.textContaining('Continue ·'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      // The placeholder must remain visible on the first frame of real prices.
      final skeleton = find.byKey(const ValueKey('store-offer-skeleton'));
      expect(find.text('Monthly'), findsOneWidget);
      expect(skeleton, findsOneWidget);
      await tester.pumpAndSettle();
      expect(skeleton, findsNothing);
      expect(find.text(r'Continue · $9.99'), findsOneWidget);
      await back(tester);
      expect(title, findsNothing);
      expect(
        find.byKey(const ValueKey('profile-top-up')).hitTestable(),
        findsOneWidget,
      );
      await finish(tester);
    },
  );

  testWidgets('live profile keeps cached details offline and expires quietly', (
    tester,
  ) async {
    await prepareScreen(tester, const Size(360, 640));
    final storage = MemorySessionStorage();
    var expired = false;
    final api = SkitApi(
      storage: storage,
      client: MockClient((request) async {
        expect(request.url.path, endsWith('/user/info'));
        if (!expired) throw const SocketException('Offline');
        return response(null, code: -401);
      }),
    );
    final store = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await api.setToken('offline-session');
    await api.saveProfile({
      'id': 42,
      'nickname': 'Viewer',
      'email': 'viewer@example.com',
      'balance': 37,
    }, 'offline-session');
    await store.initialize();
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('capture'),
        child: AccountScope(
          store: store,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(),
            home: ProfilePage(openPage: (_) async {}, openSearch: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Viewer'), findsOneWidget);
    expect(find.text('viewer@example.com'), findsOneWidget);
    expect(find.text('37'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);

    expired = true;
    await store.reloadProfile();
    await shot(tester, 'profile-expired', pixelRatio: 2);
    expect(store.signedIn, isFalse);
    expect(store.user, isNull);
    expect(find.text('viewer@example.com'), findsNothing);
    expect(find.byKey(const ValueKey('profile-sign-in')), findsOneWidget);
    expect(find.textContaining('session has expired'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    await finish(tester);
  });

  testWidgets('live profile only signs out after explicit confirmation', (
    tester,
  ) async {
    await prepareScreen(tester, const Size(360, 640));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final api = SkitApi(storage: MemorySessionStorage());
    final store = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await api.setToken('profile-session');
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('capture'),
        child: AccountScope(
          store: store,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: Brightness.dark,
              fontFamily: 'Commissioner',
              colorScheme: const ColorScheme.dark(primary: Colors.white),
            ),
            // Match _PhoneStage. The root dialog still uses system text scaling.
            home: MediaQuery.withNoTextScaling(
              child: ProfilePage(openPage: (_) async {}, openSearch: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.drag(
      find.byKey(const ValueKey('profile-scroll')),
      const Offset(0, -750),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('profile-sign-out'));
    expect(find.text('Refresh account'), findsNothing);
    expect(find.text('Sign out'), findsOneWidget);
    expect(
      tester.getTopLeft(row).dy,
      greaterThan(tester.getBottomLeft(find.text('Help & feedback')).dy),
    );
    expect(
      find.descendant(of: row, matching: find.byIcon(Icons.chevron_right)),
      findsNothing,
    );
    final icons = tester.widgetList<Glyph>(
      find.descendant(
        of: find.byType(AccountRow),
        matching: find.byType(Glyph),
      ),
    );
    expect(icons, hasLength(7));
    expect(icons.map((icon) => icon.size), everyElement(22));
    expect(icons.last.name, 'profile-sign-out');
    expect(
      icons.last.color,
      tester.widget<Text>(find.text('Sign out')).style!.color,
    );
    await shot(tester, 'profile-sign-out', pixelRatio: 2);

    await tap(tester, row);
    expect(find.text('Sign out?'), findsOneWidget);
    checkAccountActions(tester, 'profile-sign-out');
    await shot(tester, 'profile-sign-out-confirm', pixelRatio: 2);
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(
      MediaQuery.textScalerOf(tester.element(find.text('Sign out?'))).scale(14),
      21,
    );
    checkAccountActions(tester, 'profile-sign-out');
    await shot(tester, 'profile-sign-out-narrow');
    tester.view.physicalSize = const Size(360, 640);
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Cancel'));
    expect(api.token, 'profile-session');
    await tap(tester, row);
    await back(tester);
    expect(api.token, 'profile-session');
    await tap(tester, row);
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(api.token, 'profile-session');
    await signOut(tester);
    expect(api.token, isNull);
    expect(row, findsNothing);
    expect(find.byKey(const ValueKey('profile-sign-in')), findsOneWidget);
    await finish(tester);
  });

  testWidgets(
    'account forms support registration, recovery and both social previews',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byKey(const ValueKey('tab-3')));
      await shot(tester, '20-profile-guest');
      await accountTap(tester, 'profile-sign-in');
      await shot(tester, '21-auth-login');
      await accountTap(tester, 'auth-submit');
      expect(find.text('Enter a valid email address.'), findsOneWidget);
      await accountEnter(tester, 'auth-email', 'viewer@example.com');
      await accountTap(tester, 'auth-submit');
      await accountEnter(tester, 'auth-name', 'Demo Viewer');
      await accountEnter(tester, 'auth-password', 'demoPass123');
      await accountEnter(tester, 'auth-confirm', 'wrongPassword');
      await accountTap(tester, 'auth-submit');
      expect(find.text('The passwords do not match.'), findsOneWidget);
      await accountEnter(tester, 'auth-confirm', 'demoPass123');
      await shot(tester, '22-auth-register');
      await accountTap(tester, 'auth-submit');
      final store = AccountScope.of(
        tester.element(find.byKey(const ValueKey('profile-name'))),
      );
      expect(store.user?.name, 'Demo Viewer');
      expect(store.user?.balance, 100);
      expect(store.user?.orders, isEmpty);
      await signOut(tester);
      await accountTap(tester, 'profile-sign-in');
      await accountEnter(tester, 'auth-email', 'viewer@example.com');
      await accountTap(tester, 'auth-submit');
      await accountTap(tester, 'auth-forgot');
      await accountEnter(tester, 'auth-email', 'viewer@example.com');
      await shot(tester, '23-auth-recover');
      await accountTap(tester, 'auth-submit');
      expect(
        find.text('Demo code: 123456. No email was sent.'),
        findsOneWidget,
      );
      await accountEnter(tester, 'auth-code', '000000');
      await accountEnter(tester, 'auth-password', 'newDemo123');
      await accountEnter(tester, 'auth-confirm', 'newDemo123');
      await accountTap(tester, 'auth-submit');
      expect(find.text('Use the demo code 123456.'), findsOneWidget);
      await accountEnter(tester, 'auth-code', '123456');
      await shot(tester, '24-auth-reset');
      await accountTap(tester, 'auth-submit');
      await accountTap(tester, 'auth-reset-done');
      await accountTap(tester, 'auth-submit');
      await accountEnter(tester, 'auth-password', 'newDemo123');
      await accountTap(tester, 'auth-submit');
      expect(store.user?.name, 'Demo Viewer');
      for (final provider in ['google', 'facebook']) {
        await signOut(tester);
        await accountTap(tester, 'profile-sign-in');
        await accountTap(tester, 'auth-$provider');
        expect(find.text('Alex Morgan'), findsOneWidget);
        await tap(tester, find.byKey(const ValueKey('social-demo-confirm')));
        expect(store.user?.provider.toLowerCase(), provider);
      }
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'coin checkout signs in, prevents duplicate purchases and updates both records',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byKey(const ValueKey('tab-3')));
      final existing = AccountScope.of(
        tester.element(find.byKey(const ValueKey('profile-name'))),
      );
      existing.signIn('buyer@example.com');
      await existing.signOut();
      await tester.pumpAndSettle();
      await accountTap(tester, 'profile-plus');
      await tap(tester, find.text('Coins'));
      await shot(tester, '27-store-coins');
      await accountTap(tester, 'store-continue');
      await accountEnter(tester, 'auth-email', 'buyer@example.com');
      await accountTap(tester, 'auth-submit');
      await accountEnter(tester, 'auth-password', 'demoPass123');
      await accountTap(tester, 'auth-submit');
      expect(find.text('Checkout'), findsOneWidget);
      await accountTap(tester, 'checkout-method-1');
      await shot(tester, '28-checkout');
      final store = AccountScope.of(
        tester.element(find.byKey(const ValueKey('checkout-pay'))),
      );
      final previousOrders = store.user!.orders.length;
      await tester.tap(find.byKey(const ValueKey('checkout-pay')));
      await tester.tap(find.byKey(const ValueKey('checkout-pay')));
      await tester.pumpAndSettle();
      expect(store.user?.balance, 1220);
      expect(store.user!.orders.length, previousOrders + 1);
      expect(store.user!.orders.first.method, 'Google Pay');
      expect(store.user!.coins.first.balance, 1220);
      expect(store.user!.coins.first.amount, 100);
      expect(find.byKey(const ValueKey('purchase-success')), findsOneWidget);
      await shot(tester, '29-payment-success');
      await accountTap(tester, 'purchase-done');
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('store-balance'))).data,
        '1,220',
      );
      await back(tester);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('profile-balance'))).data,
        '1,220',
      );
      await accountTap(tester, 'profile-orders');
      await shot(tester, '30-orders');
      await accountTap(tester, 'order-${store.user!.orders.first.id}');
      expect(find.text('Google Pay'), findsOneWidget);
      await shot(tester, '30b-order-details');
      await back(tester);
      await tap(tester, find.text('Membership'));
      expect(find.text('No orders yet'), findsOneWidget);
      await back(tester);
      await accountTap(tester, 'profile-coin-history');
      await shot(tester, '31-coin-history');
      await tap(tester, find.text('Spent'));
      expect(find.text('Episode unlocks'), findsOneWidget);
      expect(find.text('Bonus coins'), findsNothing);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'subscription enables all episodes and the app stays in English',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byKey(const ValueKey('tab-3')));
      final store = AccountScope.of(
        tester.element(find.byKey(const ValueKey('profile-name'))),
      );
      store.signIn('member@example.com', name: 'Alex Morgan');
      await tester.pumpAndSettle();
      await shot(tester, '25-profile-signed-in');
      await accountTap(tester, 'profile-plus');
      await shot(tester, '26-store-membership');
      await accountTap(tester, 'store-continue');
      await accountTap(tester, 'checkout-pay');
      expect(store.plus, isTrue);
      expect(store.user?.subscription?.id, 'yearly');
      expect(
        store.user!.expires!.difference(DateTime.now()).inDays,
        greaterThanOrEqualTo(364),
      );
      await accountTap(tester, 'purchase-done');
      expect(find.text('Current plan'), findsOneWidget);
      await back(tester);
      expect(find.text('ACTIVE'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('tab-0')));
      await tap(tester, find.byKey(const ValueKey('hero-open')));
      await tap(tester, label('Watch Trailer'));
      await tap(tester, find.byKey(const ValueKey('player-list')));
      expect(find.byKey(const ValueKey('episode-lock-20')), findsNothing);
      await accountTap(tester, 'episode-option-20');
      expect(find.text('Episodes 20'), findsOneWidget);
      await back(tester);
      await back(tester);
      await tap(tester, find.byKey(const ValueKey('tab-3')));
      await accountTap(tester, 'profile-language');
      await shot(tester, '32-language');
      expect(find.byKey(const ValueKey('language-zh')), findsNothing);
      store.setChinese(true);
      expect(store.chinese, isFalse);
      await accountTap(tester, 'language-en');
      expect(
        find.descendant(
          of: find.byType(LanguagePage),
          matching: find.text('Language'),
        ),
        findsOneWidget,
      );
      await back(tester);
      expect(find.text('Orders'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('tab-0')));
      expect(find.text('New'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('tab-1')));
      expect(find.text('Explore Genres'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('tab-2')));
      expect(find.text('History'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('tab-3')));
      await accountTap(tester, 'profile-language');
      await accountTap(tester, 'language-en');
      await back(tester);
      await signOut(tester);
      store.signIn('another@example.com', name: 'New Account', register: true);
      expect(store.plus, isFalse);
      expect(store.user?.balance, 100);
      expect(store.user?.orders, isEmpty);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets('account forms and checkout fit a narrow phone and keyboard', (
    tester,
  ) async {
    await mount(tester, size: const Size(360, 640));
    await tap(tester, find.byKey(const ValueKey('tab-3')));
    await accountTap(tester, 'profile-sign-in');
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await accountEnter(tester, 'auth-email', 'small@example.com');
    await accountTap(tester, 'auth-submit');
    await accountEnter(tester, 'auth-confirm', 'demoPass123');
    await accountEnter(tester, 'auth-password', 'demoPass123');
    await accountTap(tester, 'auth-submit');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await accountTap(tester, 'profile-top-up');
    await accountTap(tester, 'store-continue');
    expect(
      tester.getRect(find.byKey(const ValueKey('checkout-pay'))).bottom,
      lessThanOrEqualTo(640),
    );
    await shot(tester, '33-checkout-small');
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('narrow phone and desktop layouts have no overflow', (
    tester,
  ) async {
    await mount(tester, size: const Size(360, 740));
    await shot(tester, '10-small-phone');
    for (var i = 1; i < 4; i++) {
      await tap(tester, find.byKey(ValueKey('tab-$i')));
      expect(tester.takeException(), isNull);
    }
    tester.view.physicalSize = const Size(1280, 960);
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const ValueKey('tab-0')));
    await shot(tester, '11-desktop');
    expect(tester.takeException(), isNull);
    await finish(tester);
  });
}
