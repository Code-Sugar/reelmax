import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/data.dart';
import 'package:reelmax/src/design.dart';
import 'package:reelmax/src/live_catalog.dart';
import 'package:reelmax/src/live_player.dart';
import 'package:reelmax/src/watch_history.dart';
import 'package:reelmax/src/library_guest.dart';
import 'api_test.dart' show MemorySessionStorage, response;
import 'support/poppins.dart';

class _HistoryStorage extends MemorySessionStorage {
  final deletion = Completer<void>();

  @override
  Future<void> write(String key, String? value) async {
    if (key.startsWith('watch-history:') && value == '[]') {
      await deletion.future;
    }
    await super.write(key, value);
  }
}

void main() {
  testWidgets(
    'History uses actual local progress, resumes playback and persists removal',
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
      final storage = _HistoryStorage();
      var requests = 0;
      final api = SkitApi(
        storage: storage,
        client: MockClient((r) async {
          requests++;
          return response([]);
        }),
      );
      final account = AccountStore(api: api);
      final record = <String, dynamic>{
        'skitId': 7,
        'dramaId': 73,
        'skitName': 'The Last Signal',
        'cover': 'list-love-story.png',
        'genre': 'Romance',
        'episodeTitle': 'Episodes 3',
        'positionMs': 75000,
        'durationMs': 100000,
      };
      await account.watchHistory.record('guest', record);
      Widget screen(int request) => AccountScope(
        store: account,
        child: MaterialApp(
          theme: ThemeData.dark(),
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(
            key: const ValueKey('history-capture'),
            child: LiveListPage(
              title: 'List',
              path: 'skit/myCollectList',
              library: true,
              historyRequest: request,
              openDetail: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpWidget(screen(0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(requests, 0);
      expect(find.text('The Last Signal'), findsOneWidget);
      expect(find.text('75% \u00b7 Episode 3'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .75,
      );
      expect(find.text('Last viewed just now'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 350));
      final providers = tester
          .widgetList<Image>(find.byType(Image))
          .map((w) => w.image)
          .toList();
      await tester.runAsync(() async {
        for (final provider in providers) {
          await precacheImage(
            provider,
            tester.element(find.byType(LiveListPage)),
          );
        }
      });
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('history-capture')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          'build/verification/live-list-history.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.tap(find.text('The Last Signal'));
      await tester.pumpAndSettle();
      final player = tester.widget<LivePlayer>(find.byType(LivePlayer));
      expect(player.initialDramaId, 73);
      expect(player.initialPosition, const Duration(seconds: 75));
      tester
          .element(find.byType(LivePlayer))
          .findAncestorStateOfType<NavigatorState>()!
          .pop();
      await tester.pumpAndSettle();
      await account.watchHistory.record('guest', {
        ...record,
        'positionMs': 80000,
      });
      await tester.pumpAndSettle();
      expect(find.text('80% \u00b7 Episode 3'), findsOneWidget);
      for (final request in [1, 2]) {
        await tester.tap(find.text('Collect'));
        await tester.pumpAndSettle();
        expect(find.text('The Last Signal'), findsNothing);
        await tester.pumpWidget(screen(request));
        await tester.pumpAndSettle();
        expect(find.text('The Last Signal'), findsOneWidget);
      }

      await tester.tap(find.byKey(const ValueKey('list-edit')));
      await tester.pumpAndSettle();
      final remove = find.byWidgetPredicate(
        (w) => w is Pressable && w.label == 'Remove The Last Signal',
      );
      final center = tester.getCenter(remove);
      await tester.tap(remove);
      await tester.pump();
      expect(tester.getCenter(find.byType(CircularProgressIndicator)), center);
      storage.deletion.complete();
      await tester.pumpAndSettle();
      expect(find.text('The Last Signal'), findsNothing);
      expect(find.text('No watch history yet'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is Glyph && w.name == 'list-history'),
        findsOneWidget,
      );
      final restored = WatchHistory(storage);
      await restored.load('guest');
      expect(restored.rows('guest'), isEmpty);
      await account.watchHistory.record('user-24', record);
      await tester.pumpAndSettle();
      expect(find.text('The Last Signal'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      restored.dispose();
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'live library uses design rows, edit controls and swipe deletion with real endpoints',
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
      final collected = {1, 2}, liked = {1};
      final deleteLike = Completer<void>();
      final refreshLikes = Completer<void>();
      final mutations = <Json>[];
      var rejectNextLike = true;
      final loads = <String>[];
      DramaInfo? opened;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/skit/detail')) {
            final id = int.parse(r.url.queryParameters['id']!);
            return response({
              'id': id,
              'isCollected': 1,
              'isLiked': 0,
              'dramas': [
                if (id == 1) {'id': 557, 'skitId': 1, 'isLiked': 1},
                {'id': 23, 'skitId': id, 'isLiked': 0},
              ],
            });
          }
          if (r.method == 'POST') {
            final body = jsonDecode(r.body) as Json;
            mutations.add(body);
            if (r.url.path.endsWith('/skit/batchCancelCollectLike')) {
              return response(collected.remove((body['ids'] as List).single));
            }
            if (!r.url.path.endsWith('/skit/likeDrama')) {
              return response(null, code: 400);
            }
            if (rejectNextLike) {
              rejectNextLike = false;
              return response(false);
            }
            await deleteLike.future;
            return response(liked.remove(1));
          }
          if (r.url.path.endsWith('/user/info')) {
            return response({'id': 24, 'email': 'test@example.com'});
          }
          loads.add(r.url.path);
          final items = r.url.path.endsWith('/myLikeList') ? liked : collected;
          if (items == liked && liked.isEmpty) await refreshLikes.future;
          return response({
            'pages': 1,
            'records': [
              for (final i in items)
                {
                  'id': i,
                  'name': i == 1
                      ? 'A Killer Hiding in Plain Sight'
                      : 'The Last Signal',
                  'cover': i == 1 ? 'list-love-story.png' : 'list-euphoria.png',
                  if (i == 2)
                    'genres': [
                      {'genre': 'Romance'},
                    ],
                  'workIntroduction':
                      'A story caught between family ambition and a dangerous secret.',
                  'likeTimes': 42,
                  'collectTimes': 18,
                },
            ],
          });
        }),
      );
      await api.setToken('test-session');
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            theme: ThemeData.dark(),
            debugShowCheckedModeBanner: false,
            home: RepaintBoundary(
              key: const ValueKey('capture'),
              child: LiveListPage(
                title: 'List',
                path: 'skit/myCollectList',
                library: true,
                openDetail: (d) => opened = d,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('list'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('Remove selected (1)'), findsNothing);
      final title = tester.widget<Text>(
        find.text('A Killer Hiding in Plain Sight'),
      );
      expect(title.maxLines, 2);
      expect(title.overflow, TextOverflow.ellipsis);
      expect(find.text('2 short dramas'), findsOneWidget);
      expect(
        tester.getCenter(find.text('2 short dramas')).dy,
        closeTo(
          tester.getCenter(find.byKey(const ValueKey('list-edit'))).dy,
          1,
        ),
      );
      final cover = find.byWidgetPredicate(
        (w) => w is Art && w.name == 'list-love-story.png',
      );
      expect(tester.getSize(cover.first), const Size(112, 169));
      expect(tester.getTopLeft(cover.first).dx, 16);
      expect(
        tester.getTopLeft(find.text('A Killer Hiding in Plain Sight')).dx,
        146,
      );
      final intro = find.textContaining('A story caught').first;
      expect(
        tester.getTopLeft(intro).dy -
            tester
                .getBottomLeft(find.text('A Killer Hiding in Plain Sight'))
                .dy,
        lessThan(14),
      );
      Future<void> capture(String name) async {
        await tester.pump(const Duration(milliseconds: 350));
        final providers = tester
            .widgetList<Image>(find.byType(Image))
            .map((image) => image.image)
            .toList();
        await tester.runAsync(() async {
          for (final provider in providers) {
            await precacheImage(
              provider,
              tester.element(find.byType(LiveListPage)),
            );
          }
        });
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('capture')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('build/verification/$name.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await capture('live-list-design');
      await tester.tap(find.text('A Killer Hiding in Plain Sight'));
      await tester.pumpAndSettle();
      expect(opened?.serverId, 1);
      final first = find.text('A Killer Hiding in Plain Sight');
      final second = find.text('The Last Signal');
      final firstX = tester.getTopLeft(first).dx;
      final secondX = tester.getTopLeft(second).dx;
      await tester.drag(first, const Offset(-85, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(first).dx, lessThan(firstX));
      await tester.drag(second, const Offset(-85, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(first).dx, firstX);
      expect(tester.getTopLeft(second).dx, lessThan(secondX));
      await tester.tap(find.byKey(const ValueKey('list-edit')));
      await tester.pumpAndSettle();
      await capture('live-list-design-edit');
      tester.view.physicalSize = const Size(320, 568);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      Finder label(String text) =>
          find.byWidgetPredicate((w) => w is Pressable && w.label == text);
      expect(label('Remove A Killer Hiding in Plain Sight'), findsOneWidget);
      opened = null;
      await tester.tap(find.text('A Killer Hiding in Plain Sight'));
      expect(opened, isNull);
      await tester.tap(label('Remove The Last Signal'));
      await tester.pumpAndSettle();
      expect(mutations.single, {
        'targetType': 1,
        'actionType': 1,
        'ids': [2],
      });
      expect(find.text('1 short drama'), findsOneWidget);
      expect(find.text('The Last Signal'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('list-edit')));
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpAndSettle();
      await capture('live-list-single');
      await tester.tap(find.text('Liked'));
      await tester.pumpAndSettle();
      expect(loads.any((p) => p.endsWith('/myLikeList')), isTrue);
      await tester.drag(
        find.text('A Killer Hiding in Plain Sight'),
        const Offset(-85, 0),
      );
      await tester.pumpAndSettle();
      final delete = label('Delete A Killer Hiding in Plain Sight');
      final center = tester.getCenter(delete);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(
        find.text('Couldn’t remove this series. Try again.'),
        findsOneWidget,
      );
      expect(first, findsOneWidget);
      await tester.tap(delete);
      await tester.pump();
      final loader = find.byType(CircularProgressIndicator);
      expect(tester.getCenter(loader), center);
      deleteLike.complete();
      await tester.pump();
      expect(tester.getCenter(loader), center);
      refreshLikes.complete();
      await tester.pumpAndSettle();
      expect(mutations, hasLength(3));
      expect(mutations.last, {'dramaId': 557, 'status': 0});
      expect(find.text('No liked stories yet'), findsOneWidget);
      expect(find.byType(LibraryStatus), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );
}
