import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/design.dart';
import 'package:reelmax/src/live_category.dart';
import 'api_test.dart' show MemorySessionStorage, response;
import 'support/poppins.dart';

void main() {
  testWidgets('styles 1 to 5 render by style and preserve the selected drama', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 2100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await loadPoppins();
    await (FontLoader('Commissioner')
          ..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf')))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    Json drama(int id, String name, String poster, [String genre = 'Drama']) =>
        {
          'id': id,
          'name': name,
          'cover': 'poster-$poster.png',
          'genres': [
            {'genre': genre},
          ],
        };
    final hot = [
      drama(21, 'Dokja Was An Average Office Worker', 'obsession'),
      drama(22, 'Then You Run', 'then-you-run'),
      drama(23, 'Dokja Was An Average Office Worker', 'horror'),
    ];
    final popular = [
      drama(31, 'How to Film', 'film-yourself', 'Comedy'),
      drama(32, 'My Secret Agent Husband', 'agent-husband', 'Romance'),
      drama(33, 'John Wick', 'john-wick', 'Action'),
    ];
    Json section(int style, String title, List<Json> skits) => {
      'id': style,
      'order': style,
      'style': style,
      'title': title,
      'more': 1,
      'skits': skits,
    };
    final modules = [
      section(1, '', [
        drama(11, 'A Lagos Love Story', 'love-scout'),
        drama(12, 'One of Them Days', 'one-of-them-days'),
        drama(13, 'Steve', 'steve'),
      ]),
      section(2, 'Hot New', [...hot, popular.first]),
      section(3, 'Popular Today', [...popular, hot.first]),
      section(4, 'Today In Cinemas', [
        drama(41, 'The Chosen One', 'chosen-one'),
        drama(42, 'Greendale', 'greendale'),
      ]),
      section(5, 'Today In Cinemas', [
        drama(51, 'Unlimited Drama', 'john-wick'),
        hot.first,
        popular[1],
      ]),
    ];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient(
        (_) async => response({
          'init': [
            {
              'id': 1,
              'title': 'Short Drama',
              'module': modules.reversed.toList(),
            },
          ],
        }),
      ),
    );
    final account = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(account.dispose);
    final opened = <int?>[];
    final flights = <Object>[];
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('styles'),
        child: AccountScope(
          store: account,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(),
            home: Scaffold(
              body: LiveCategory(
                openDetail: (d) => opened.add(d.serverId),
                openPoster: (d, tag) {
                  opened.add(d.serverId);
                  flights.add(tag);
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      final context = tester.element(find.byType(LiveCategory));
      for (final poster
          in modules
              .expand((m) => objects(m['skits']))
              .map((r) => r['cover'])
              .toSet()) {
        await precacheImage(AssetImage('assets/$poster'), context);
      }
    });
    await tester.pumpAndSettle();
    Finder sectionAt(int style) =>
        find.byKey(ValueKey('module-$style-style-$style'));
    Finder inSection(int style, Finder child) =>
        find.descendant(of: sectionAt(style), matching: child);
    final cards = [for (int i = 1; i <= 5; i++) tester.getRect(sectionAt(i))];
    for (int i = 1; i < 5; i++) {
      expect(cards[i].top, greaterThanOrEqualTo(cards[i - 1].bottom));
    }
    final tiles = inSection(2, find.byType(ImageFiltered));
    expect(tiles, findsNWidgets(3));
    expect(tester.getSize(tiles.first).height, closeTo(246, .1));
    expect(tester.getSize(tiles.last).height, closeTo(118, .1));
    expect(
      inSection(
        2,
        find.byWidgetPredicate(
          (w) => w is ShaderMask && w.blendMode == BlendMode.dstIn,
        ),
      ),
      findsNWidgets(3),
    );
    expect(inSection(3, find.text('Romance')), findsOneWidget);
    expect(inSection(5, find.byType(Art)), findsNWidgets(3));
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('styles')),
    );
    await tester.runAsync(() async {
      Future<void> capture(String name, Rect bounds, {double scale = 2}) async {
        final image = await (boundary.debugLayer! as OffsetLayer).toImage(
          bounds,
          pixelRatio: scale,
        );
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/verification/$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      }

      await capture(
        'category-glass',
        Rect.fromLTRB(
          cards[1].left,
          cards[1].bottom - 154,
          cards[1].right,
          cards[1].bottom - 28,
        ),
        scale: 4.59,
      );
      await capture(
        'category-five',
        Rect.fromLTRB(0, cards.first.top - 16, 375, cards.last.bottom),
      );
      for (int i = 0; i < 5; i++) {
        await capture(
          'category-style-${i + 1}',
          Rect.fromLTRB(0, cards[i].top - 12, 375, cards[i].bottom),
        );
      }
    });
    await tester.tap(inSection(2, find.text('Then You Run')));
    await tester.drag(sectionAt(2), const Offset(-300, 0));
    await tester.pumpAndSettle();
    await tester.tap(inSection(2, find.text('How to Film')));
    final sameSeries = inSection(3, find.text('How to Film'));
    await tester.tap(sameSeries);
    expect(flights, hasLength(3));
    expect(flights[1], isNot(flights[2]));
    await tester.tap(inSection(3, find.text('John Wick')));
    await tester.tap(inSection(5, find.text('Play')));
    await tester.drag(sectionAt(5), const Offset(-290, 0));
    await tester.pumpAndSettle();
    await tester.tap(inSection(5, find.text('Play')));
    expect(opened, [22, 31, 31, 33, 51, 21]);
    for (final section in modules) {
      final entry = find.byWidgetPredicate(
        (w) => w is Pressable && w.label == 'More ${section['title']}',
      );
      await tester.tap(inSection(integer(section['style']), entry));
      final page = find.byKey(const ValueKey('module-scroll'));
      if (section['style'] == 3) {
        double posterY(String title) => tester
            .getTopLeft(
              find.descendant(
                of: page,
                matching: find.byWidgetPredicate(
                  (w) => w is Pressable && w.label == title,
                ),
              ),
            )
            .dy;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 95));
        expect(
          posterY('How to Film'),
          lessThan(posterY('My Secret Agent Husband')),
        );
        await tester.pumpAndSettle();
        expect(
          posterY('How to Film'),
          closeTo(posterY('My Secret Agent Husband'), .01),
        );
      } else {
        await tester.pumpAndSettle();
      }
      final cards = tester.widgetList<Pressable>(
        find.descendant(of: page, matching: find.byType(Pressable)),
      );
      expect(
        cards.map((w) => w.label).where((label) => label != 'Back'),
        objects(section['skits']).map((row) => row['name']),
      );
      expect(
        find.descendant(of: page, matching: find.byType(Hero)),
        findsNWidgets(objects(section['skits']).length),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'catalog uses reference poster proportions and one recommendation title',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await loadPoppins();
      await (FontLoader(
            'Commissioner',
          )..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf')))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      final rows = [
        {'id': 1, 'name': 'Love Scout', 'cover': 'poster-love-scout.png'},
        {
          'id': 2,
          'name': 'One of Them Days',
          'cover': 'poster-one-of-them-days.png',
        },
        {'id': 3, 'name': 'Steve', 'cover': 'poster-steve.png'},
      ];
      final opened = <int?>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient(
          (r) async => response({
            'init': [
              {
                'id': 1,
                'title': 'Recommended',
                'module': [
                  {
                    'id': 1,
                    'style': 1,
                    'title': 'Drama Library',
                    'subtitle': 'Drama Library',
                    'more': 1,
                    'skits': rows,
                  },
                  {'id': 2, 'style': 2, 'title': 'Watchlist', 'skits': rows},
                  {
                    'id': 3,
                    'style': 4,
                    'title': 'Today In Cinemas',
                    'skits': [...rows, rows.first],
                  },
                  {
                    'id': 4,
                    'style': 5,
                    'title': 'Discover',
                    'skits': [rows.first],
                  },
                ],
              },
            ],
          }),
        ),
      );
      final account = AccountStore(api: api);
      for (final r in rows) {
        await account.watchHistory.record('guest', {
          'skitId': r['id'],
          'dramaId': r['id'],
          'skitName': r['name'],
          'cover': r['cover'],
          'episodeTitle': 'Episode 2',
          'positionMs': 77000,
          'durationMs': 155000,
        });
      }
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('capture'),
          child: AccountScope(
            store: account,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData.dark(),
              home: Scaffold(
                body: LiveCategory(
                  openDetail: (drama) => opened.add(drama.serverId),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        final context = tester.element(find.byType(LiveCategory));
        for (final row in rows) {
          await precacheImage(AssetImage('assets/${row['cover']}'), context);
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Drama Library'), findsOneWidget);
      // The last banner should only be built as the user approaches it.
      expect(find.byKey(const ValueKey('module-4-style-5')), findsNothing);
      final recommendation = find.byKey(const ValueKey('module-1-style-1'));
      final posters = find.descendant(
        of: recommendation,
        matching: find.byType(Art),
      );
      expect(posters, findsNWidgets(3));
      final unit = tester.getSize(recommendation).width / 335;
      final first = tester.getRect(posters.first);
      expect(
        first.top - tester.getTopLeft(recommendation).dy,
        closeTo(69 * unit, .1),
      );
      expect(first.height / first.width, closeTo(133 / 89, .001));
      expect(
        tester.getTopLeft(posters.at(1)).dx - first.right,
        closeTo(10 * unit, .1),
      );
      final history = find.byKey(const ValueKey('history-3-3'));
      final cover = tester.getSize(
        find.descendant(of: history, matching: find.byType(Art)),
      );
      expect(cover.height / cover.width, closeTo(151 / 104, .001));
      expect(find.text('1:17 / 2:35'), findsNothing);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('capture')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.5);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/verification/category-layout.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is CircleControl && w.label == 'More History',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GridView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GridView),
          matching: find.byKey(const ValueKey('history-1-1')),
        ),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      final cinemaArrow = find.byWidgetPredicate(
        (w) => w is CircleControl && w.label == 'More Today In Cinemas',
      );
      await tester.scrollUntilVisible(
        cinemaArrow,
        300,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('category-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      final cinemaModule = find.byKey(const ValueKey('module-3-style-4'));
      final cinemaList = find.descendant(
        of: cinemaModule,
        matching: find.byType(ListView),
      );
      final controller = tester.widget<ListView>(cinemaList).controller!;
      expect(controller.offset, 0);
      await tester.tap(cinemaArrow);
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(370 * .69014 + 15, .01));
      expect(find.byType(GridView), findsNothing);
      final scroller = find.descendant(
        of: cinemaList,
        matching: find.byType(Scrollable),
      );
      await tester.drag(scroller, const Offset(-70, 0));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.tap(cinemaArrow);
      await tester.pumpAndSettle();
      expect(controller.offset, 0);
      await tester.tap(
        find.descendant(of: cinemaList, matching: find.byType(Pressable)).first,
      );
      await tester.pumpAndSettle();
      expect(opened, [1]);
      for (final size in [const Size(390, 844), const Size(360, 640)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final banner = find.byKey(const ValueKey('module-4-style-5'));
        await tester.ensureVisible(banner);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: banner, matching: find.text('Play')),
          findsOneWidget,
        );
        await tester.tap(
          find.descendant(
            of: banner,
            matching: find.byWidgetPredicate(
              (w) => w is Pressable && w.label == 'Love Scout',
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('capture')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'build/verification/category-lower-${size.width.toInt()}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
        expect(tester.takeException(), isNull);
      }
      expect(opened, [1, 1, 1]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );
}
