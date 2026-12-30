import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/category.dart';
import 'package:reelmax/src/data.dart';
import 'package:reelmax/src/design.dart';
import 'package:reelmax/src/detail.dart';
import 'package:reelmax/src/live_catalog.dart';
import 'package:reelmax/src/live_player.dart';
import 'package:reelmax/src/home.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'live_player_test.dart' show NetworkVideo;
import 'api_test.dart' show MemorySessionStorage, playbackRedirect, response;
import 'support/poppins.dart';

void main() {
  setUp(() async {
    await loadPoppins();
    final font = FontLoader('Commissioner')
      ..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf'));
    await font.load();
  });
  testWidgets('search uses skeletons for initial load, pagination and typing', (
    tester,
  ) async {
    final requests = <Completer<http.Response>>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) {
        final pending = Completer<http.Response>();
        requests.add(pending);
        return pending.future;
      }),
    );
    final account = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(account.dispose);
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: LiveListPage(
            title: 'Search',
            path: 'skit/search',
            search: true,
            openDetail: (_) {},
          ),
        ),
      ),
    );
    final skeleton = find.byKey(const ValueKey('search-skeleton'));
    expect(skeleton, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pump();
    requests.single.complete(
      response({
        'pages': 2,
        'records': [
          {'id': 1, 'name': 'First story', 'cover': 'list-love-story.png'},
        ],
      }),
    );
    await tester.pumpAndSettle();
    expect(skeleton, findsNothing);
    await tester.tap(find.text('Load more'));
    await tester.pump();
    expect(skeleton, findsOneWidget);
    expect(find.text('First story'), findsOneWidget);
    requests.last.complete(response([]));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('live-search-input')),
      'new',
    );
    await tester.pump(const Duration(milliseconds: 360));
    expect(skeleton, findsOneWidget);
    expect(find.text('First story'), findsNothing);
    requests.last.complete(response([]));
    await tester.pumpAndSettle();
    expect(skeleton, findsNothing);
    expect(find.text('No results yet.'), findsOneWidget);
  });

  testWidgets(
    'home uses the single Max tab returned by show and renders videos',
    (tester) async {
      VideoPlayerPlatform.instance = NetworkVideo();
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          expect(r.url.path, endsWith('/skit/show'));
          return response({
            'tabs': [
              {
                'id': 4,
                'tabName': 'Max',
                'sort': 1,
                'status': 1,
                'dramas': [
                  {
                    'id': 8,
                    'dramaId': 557,
                    'skitId': 1,
                    'skitName': 'A Killer Hiding in Plain Sight',
                    'cover': 'battle-of-two-cities.png',
                    'dramaSerie': 'https://video.example/master.m3u8',
                    'skitGenres': [],
                  },
                ],
              },
            ],
          });
        }),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: Scaffold(
              body: LiveHome(
                active: false,
                openDetail: (_) {},
                openSearch: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Max'), findsOneWidget);
      for (final label in [
        'New',
        'Top',
        'Exclusive',
        'No videos available yet.',
      ]) {
        expect(find.text(label), findsNothing);
      }
      final home = tester.widget<HomePage>(find.byType(HomePage));
      expect(home.selectedFilter, 'Max');
      expect(home.items!.single.serverId, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      account.dispose();
      api.dispose();
    },
  );

  for (final current in [7, 8]) {
    testWidgets('only the confirmed home preview can play (episode $current)', (
      tester,
    ) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final plays = <String>[];
      final feed = Completer<http.Response>();
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/skit/show')) return feed.future;
          expect(request.url.path, endsWith('/skit/media/play'));
          final id = request.url.queryParameters['dramaId']!;
          plays.add(id);
          return playbackRedirect('https://cdn/$id.m3u8');
        }),
      );
      await api.rememberPreview(1, 7, 'https://cdn/cover?token=private');
      expect(await api.recentPreview(), isNot(contains('cover')));
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: Scaffold(
              body: LiveHome(
                active: true,
                openDetail: (_) {},
                openSearch: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(plays, ['7']);
      expect(platform.playing.values, isNot(contains(true)));
      expect(find.byType(HomePage), findsNothing);
      feed.complete(
        response({
          'tabs': [
            {
              'tabName': 'New',
              'dramas': [
                {
                  'skitId': 1,
                  'dramaId': current,
                  'isLogin': 0,
                  'cover': 'battle-of-two-cities.png',
                },
              ],
            },
          ],
        }),
      );
      await tester.pumpAndSettle();
      expect(plays, ['7', if (current != 7) '8']);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(platform.events, hasLength(1));
      final player = platform.events.keys.single;
      expect(platform.sources[player]!.uri, 'https://cdn/$current.m3u8');
      expect(platform.playing[player], isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(platform.events, isEmpty);
      account.dispose();
      api.dispose();
    });
  }

  for (final id in [7, 60]) {
    testWidgets('settled home prepares only metadata for saved episode $id', (
      tester,
    ) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final plays = <String>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          final url = request.url;
          if (url.path.endsWith('/skit/media/play')) {
            final episode = url.queryParameters['dramaId']!;
            plays.add(episode);
            return playbackRedirect('https://cdn/$episode.m3u8');
          }
          if (url.path.endsWith('/dramaList')) {
            return response([
              {'skitId': 1, 'id': id, 'status': 1, 'isLogin': 0, 'needPay': 0},
            ]);
          }
          return response({
            'tabs': [
              {
                'tabName': 'Max',
                'dramas': [
                  {
                    'skitId': 1,
                    'dramaId': 7,
                    'isLogin': 0,
                    'needPay': 0,
                    'cover': 'battle-of-two-cities.png',
                  },
                ],
              },
            ],
          });
        }),
      );
      final account = AccountStore(api: api);
      await account.watchHistory.record('guest', {
        'skitId': 1,
        'dramaId': id,
        'positionMs': 12000,
        'wasFree': true,
      });
      PreviewSource? prepared;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: Scaffold(
              body: LiveHome(
                active: true,
                openDetail: (_) {},
                openPreview: (_, link) => prepared = link,
                openSearch: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      final home = tester.widget<HomePage>(find.byType(HomePage));
      home.openDetail(
        const DramaInfo(
          serverId: 1,
          title: 'Test',
          image: 'battle-of-two-cities.png',
        ),
      );
      expect(prepared?.resume?.episode['id'], id);
      expect(prepared?.uri.toString(), 'https://cdn/$id.m3u8');
      expect(plays, ['7', if (id != 7) '$id']);
      expect(platform.sources.values.single.uri, 'https://cdn/7.m3u8');
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      account.dispose();
      api.dispose();
    });
  }

  testWidgets(
    'expired home stream refreshes the same episode and keeps its position',
    (tester) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      var fetches = 0;
      final sessions = <String>{};
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/skit/media/play')) {
            expect(request.url.queryParameters, {
              'skitId': '1',
              'dramaId': '7',
            });
            sessions.add(request.headers['X-Playback-Session-Id']!);
            return playbackRedirect('https://cdn/7/${sessions.length}.m3u8');
          }
          expect(request.url.path, endsWith('/skit/show'));
          fetches++;
          return response({
            'tabs': [
              {
                'tabName': 'Max',
                'dramas': [
                  {
                    'skitId': 1,
                    'dramaId': 7,
                    'cover': 'battle-of-two-cities.png',
                    'dramaSerie': 'https://cdn/obsolete.m3u8',
                  },
                ],
              },
            ],
          });
        }),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: Scaffold(
              body: LiveHome(
                active: true,
                openDetail: (_) {},
                openSearch: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      platform.positions[0] = const Duration(seconds: 11);
      await tester.pump(const Duration(milliseconds: 200));
      api.invalidateCatalog(includePublic: true);
      platform.events[0]!.addError(
        PlatformException(code: 'VideoError', message: 'Source error'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(fetches, 1);
      expect(sessions, hasLength(2));
      expect(platform.sources[0]!.uri, 'https://cdn/7/1.m3u8');
      expect(platform.sources[1]!.uri, 'https://cdn/7/2.m3u8');
      expect(platform.positions[1], const Duration(seconds: 11));
      expect(platform.playing[1], isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      account.dispose();
      api.dispose();
    },
  );

  testWidgets('home prompts only for the current login-only preview', (
    tester,
  ) async {
    final platform = NetworkVideo();
    VideoPlayerPlatform.instance = platform;
    final visits = <String>[];
    final delayed = Completer<http.Response>();
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/skit/show')) {
          return response({
            'tabs': [
              {
                'tabName': 'New',
                'dramas': [
                  for (final id in [9, 625, 628, 629])
                    {
                      'skitId': id == 9 ? 2 : 84,
                      'dramaId': id,
                      'skitName': 'Preview $id',
                      'cover': 'battle-of-two-cities.png',
                      if (id == 625) 'dramaSerie': 'https://cdn/625.mp4',
                      if (id == 629) 'isLogin': 0,
                    },
                ],
              },
            ],
          });
        }
        if (request.url.path.endsWith('/skit/media/play')) {
          final episode = request.url.queryParameters['dramaId'];
          expect(episode, anyOf('625', '629'));
          return playbackRedirect('https://cdn/$episode.mp4');
        }
        expect(request.url.path, endsWith('/skit/dramaList'));
        final id = request.url.queryParameters['id']!;
        visits.add(id);
        if (id == '84' && visits.length == 2) return delayed.future;
        return response([
          {'id': 625, 'isLogin': 0},
          {'id': 9, 'isLogin': 1, 'needPay': 1},
          {'id': 628, 'isLogin': 1},
        ]);
      }),
    );
    final account = AccountStore(api: api);
    Widget home(bool active) => AccountScope(
      store: account,
      child: MaterialApp(
        home: Scaffold(
          body: LiveHome(active: active, openDetail: (_) {}, openSearch: () {}),
        ),
      ),
    );
    final sheet = find.byKey(const ValueKey('login-drawer'));
    Future<void> next() async {
      await tester.tap(find.byKey(const ValueKey('next-teaser')));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(home(false));
    await tester.pumpAndSettle();
    expect(visits, isEmpty);
    await tester.pumpWidget(home(true));
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(visits, ['2']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pumpWidget(home(true));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    await next();
    expect(visits, ['2']);
    await next();
    expect(visits, ['2', '84']);
    await next();
    delayed.complete(
      response([
        {'id': 628, 'isLogin': 1},
      ]),
    );
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    await tester.tap(find.byKey(const ValueKey('next-collapse')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('home-swipe')),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
    expect(visits, ['2', '84', '2']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    account.dispose();
    api.dispose();
  });

  testWidgets(
    'first restricted recommendation reloads its own preview after login',
    (tester) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final viewers = <String>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/skit/show')) {
            return response({
              'tabs': [
                {
                  'tabName': 'New',
                  'dramas': [
                    {
                      'skitId': 84,
                      'dramaId': 628,
                      'skitName': 'Test',
                      'cover': 'battle-of-two-cities.png',
                    },
                  ],
                },
              ],
            });
          }
          if (r.url.path.endsWith('/register')) {
            return response({
              'authorization': 'test-token',
              'info': {'id': 24},
            });
          }
          if (r.url.path.endsWith('/skit/media/play')) {
            expect(r.headers['Authorization'], 'test-token');
            expect(r.url.queryParameters['dramaId'], '628');
            return playbackRedirect('https://cdn/628.mp4');
          }
          expect(r.url.path, endsWith('/skit/dramaList'));
          viewers.add(r.url.queryParameters['userId']!);
          return response([
            {'id': 625, 'isLogin': 0, 'dramaSerie': 'https://cdn/625.mp4'},
            {
              'id': 628,
              'isLogin': 1,
              'needPay': 0,
              if (r.headers['Authorization'] == 'test-token')
                'dramaSerie': 'https://cdn/628.mp4',
            },
          ]);
        }),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: Scaffold(
              body: LiveHome(
                active: true,
                openDetail: (_) {},
                openSearch: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('login-drawer'));
      expect(sheet, findsOneWidget);
      expect(platform.sources, isEmpty);
      await account.loginEmail('test@example.com', 'test-password');
      Navigator.of(tester.element(sheet)).pop();
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(viewers, ['0', '24']);
      expect(platform.sources.values.single.uri, 'https://cdn/628.mp4');
      expect(platform.playing.values.single, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'live catalog displays server titles and modules in the original shell',
    (tester) async {
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient(
          (r) async => response({
            'init': [
              {
                'title': 'test',
                'module': [
                  {
                    'title': 'unknown section',
                    'skits': [
                      {'id': 7, 'name': 'unmapped'},
                    ],
                  },
                ],
              },
            ],
          }),
        ),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: Scaffold(body: LiveCategory(openDetail: (_) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CategoryPage), findsOneWidget);
      expect(find.text('History'), findsNothing);
      expect(find.text('No watch history yet.'), findsNothing);
      expect(find.text('Explore Genres'), findsOneWidget);
      expect(find.text('test'), findsOneWidget);
      expect(find.text('unknown section'), findsOneWidget);
      expect(find.text('unmapped'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'preloaded category renders on its first frame without refetching',
    (tester) async {
      var requests = 0;
      final payload = {
        'init': [
          {
            'id': 1,
            'title': 'Fresh',
            'module': [
              {
                'id': 11,
                'title': 'First module',
                'style': 3,
                'skits': [
                  {
                    'id': 1,
                    'name': 'Drama A',
                    'cover': 'battle-of-two-cities.png',
                  },
                ],
              },
            ],
          },
          {
            'id': 2,
            'title': 'Trending',
            'module': [
              {
                'id': 12,
                'title': 'Second module',
                'style': 4,
                'skits': [
                  {
                    'id': 2,
                    'name': 'Drama B',
                    'cover': 'battle-of-two-cities.png',
                  },
                ],
              },
              {'id': 13, 'style': 5, 'title': 'Empty banner', 'skits': []},
            ],
          },
        ],
      };
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          expect(r.url.path, endsWith('/skit/init'));
          requests++;
          return response(payload);
        }),
      );
      await api.cachedGet('skit/init', {'language': 'en', 'device': 'apple'});
      expect(requests, 1);
      final account = AccountStore(api: api);
      await api.setToken('restored-after-public-preload');
      api.language = 'zh';
      final preview = SnapshotController(allowSnapshotting: true);
      addTearDown(preview.dispose);
      var invalidations = 0;
      preview.addListener(() => invalidations++);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: Scaffold(
              body: SnapshotWidget(
                controller: preview,
                child: LiveCategory(preview: preview, openDetail: (_) {}),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Fresh'), findsOneWidget);
      expect(find.text('First module'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(requests, 1);
      invalidations = 0;
      await api.setToken(null);
      account.notifyListeners();
      await tester.pump();
      expect(invalidations, greaterThan(0));
      preview.allowSnapshotting = false;
      expect(find.text('First module'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(requests, 1);
      await tester.tap(find.text('Trending'));
      await tester.pumpAndSettle();
      expect(find.text('Second module'), findsOneWidget);
      expect(find.text('Empty banner'), findsNothing);
      final last = find.byKey(const ValueKey('module-12-style-4'));
      await tester.drag(
        find.byKey(const ValueKey('category-scroll')),
        const Offset(0, -1800),
      );
      await tester.pumpAndSettle();
      final bottom = tester
          .getBottomLeft(find.byKey(const ValueKey('category-scroll')))
          .dy;
      expect(bottom - tester.getBottomLeft(last).dy, closeTo(80, 1));
      expect(find.text('First module'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(requests, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );

  testWidgets('category waits with a spinner and has no pull to refresh', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((_) => pending.future),
    );
    final account = AccountStore(api: api);
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: Scaffold(body: LiveCategory(openDetail: (_) {})),
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(RefreshIndicator), findsNothing);
    pending.complete(response({'init': []}));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    account.dispose();
    api.dispose();
  });

  testWidgets('more uses only the enabled module and preserves the drama IDs', (
    tester,
  ) async {
    const summary =
        'A long introduction should stay clear of the poster even on a narrow phone.';
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var requests = 0;
    final opened = <int?>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        requests++;
        expect(request.url.path, endsWith('/skit/init'));
        return response({
          'init': [
            {
              'title': 'Featured',
              'module': [
                for (final enabled in [1, 0])
                  {
                    'id': enabled + 1,
                    'order': 1 - enabled,
                    'title': enabled == 1 ? 'Watchlist' : 'Hidden',
                    'style': 4,
                    'more': enabled,
                    'skits': [
                      for (final id
                          in (enabled == 1 ? [0, 8, 5, 8, 6, 2, 9] : [12]))
                        {
                          'id': id,
                          'name': 'Show $id',
                          'workIntroduction': id == 8 ? summary : 'Intro $id',
                        },
                    ],
                  },
              ],
            },
          ],
        });
      }),
    );
    final account = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(account.dispose);
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: Scaffold(
            body: LiveCategory(openDetail: (d) => opened.add(d.serverId)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder arrow(String name) => find.byWidgetPredicate(
      (w) => w is CircleControl && w.label == 'More $name',
    );
    expect(find.text('Hidden'), findsOneWidget);
    expect(arrow('Hidden'), findsNothing);
    await tester.tap(arrow('Watchlist'));
    await tester.pumpAndSettle();
    final page = find.byKey(const ValueKey('module-scroll'));
    Finder onPage(String text) =>
        find.descendant(of: page, matching: find.text(text));
    final intro = onPage(summary);
    final portrait = find.descendant(
      of: find.ancestor(of: intro, matching: find.byType(Row)),
      matching: find.byType(Art),
    );
    expect(
      tester.getRect(intro).right,
      lessThan(tester.getRect(portrait).left),
    );
    expect(onPage('Show 8'), findsOneWidget);
    expect(onPage('Show 0'), findsNothing);
    expect(onPage('Show 12'), findsNothing);
    await tester.tap(onPage('Details'));
    await tester.drag(page, const Offset(0, -310));
    await tester.pumpAndSettle();
    await tester.tap(onPage('Show 9'));
    expect(opened, [8, 9]);
    await tester.tap(
      find.descendant(
        of: page,
        matching: find.byWidgetPredicate(
          (w) => w is CircleControl && w.label == 'Back',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(arrow('Watchlist'), findsOneWidget);
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('category more page title matches the section typography', (
    tester,
  ) async {
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient(
        (_) async => response({
          'init': [
            {
              'id': 1,
              'title': 'Featured',
              'module': [
                {
                  'id': 10,
                  'style': 3,
                  'title': '🎁 Task Center',
                  'more': 1,
                  'skits': [
                    {'id': 5, 'name': 'Drama A', 'cover': 'euphoria-cover.png'},
                  ],
                },
              ],
            },
          ],
        }),
      ),
    );
    final account = AccountStore(api: api);
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: Scaffold(body: LiveCategory(openDetail: (_) {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final outer = tester.widget<Text>(find.text('🎁 Task Center'));
    final more = find.byWidgetPredicate(
      (widget) =>
          widget is CircleControl && widget.label == 'More 🎁 Task Center',
    );
    await tester.drag(
      find.byKey(const ValueKey('category-scroll')),
      const Offset(0, -100),
    );
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    final inner = tester.widget<Text>(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('🎁 Task Center'),
      ),
    );
    expect(inner.data, outer.data);
    expect(inner.style, outer.style);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    account.dispose();
    api.dispose();
  });

  testWidgets('history opens the exact episode ID and saved position', (
    tester,
  ) async {
    final platform = NetworkVideo();
    VideoPlayerPlatform.instance = platform;
    final played = <int>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((r) async {
        if (r.url.path.endsWith('/init')) return response({'init': []});
        if (r.url.path.endsWith('/dramaList')) {
          return response([
            {'id': 10, 'episodeTitle': 'First'},
            {'id': 30, 'episodeTitle': 'Second'},
          ]);
        }
        if (r.url.path.endsWith('/skit/media/play')) {
          played.add(int.parse(r.url.queryParameters['dramaId']!));
          return playbackRedirect('https://video.example/episode.m3u8');
        }
        if (r.url.path.endsWith('.m3u8')) return http.Response('#EXTM3U', 200);
        return response({});
      }),
    );
    final account = AccountStore(api: api);
    await account.watchHistory.record('guest', {
      'skitId': 7,
      'dramaId': 30,
      'skitName': 'Watched show',
      'episodeTitle': 'Second',
      'cover': 'battle-of-two-cities.png',
      'positionMs': 12000,
      'durationMs': 30000,
    });
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: Scaffold(body: LiveCategory(openDetail: (_) {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Watched show'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('0:12 / 0:30'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('history-7-30')));
    await tester.pumpAndSettle();
    expect(find.byType(LivePlayer), findsOneWidget);
    expect(find.text('Episodes 02'), findsOneWidget);
    expect(played.first, 30);
    expect(platform.positions[0], const Duration(seconds: 12));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    account.dispose();
    api.dispose();
  });

  testWidgets(
    'live detail keeps a zero series score when episodes have ratings',
    (tester) async {
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/guessLike')) return response([]);
          expect(r.url.path, endsWith('/skit/detail'));
          return response({
            'score': 0.0,
            'dramas': [
              for (var id = 7; id <= 10; id++) {'id': id, 'score': 5.0},
            ],
          });
        }),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: const MaterialApp(
            home: LiveDetail(
              drama: DramaInfo(
                serverId: 2,
                title: 'Last Thanksgiving',
                image: 'battle-of-two-cities.png',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0.0/10'), findsOneWidget);
      expect(find.text('5.0/10'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );

  testWidgets('an unrated title opens without a demo score on a small phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: DetailPage(
          drama: const DramaInfo(
            serverId: 7,
            title: 'The Journal He Stole',
            image: 'battle-of-two-cities.png',
          ),
          initialLiked: true,
          onLiked: (_) => fail('Viewing a rating must not toggle a like'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('0.0/10'));
    await tester.pumpAndSettle();
    final stars = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.bySemanticsLabel(RegExp(r'^[1-5] stars?$')),
    );
    expect(stars, findsNWidgets(5));
    await tester.tap(stars.last);
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      tester.widget<LikeFeedback>(find.byType(LikeFeedback)).active,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail counts my like once when the total lags behind', (
    tester,
  ) async {
    final statuses = <int>[];
    var total = 0;
    Completer<http.Response>? pending;
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((r) async {
        if (r.url.path.endsWith('/user/info')) return response({'id': 24});
        if (r.url.path.endsWith('/skit/like')) {
          final body = jsonDecode(r.body) as Map;
          expect(body['skitId'], 7);
          statuses.add(body['status'] as int);
          if (pending != null) return pending.future;
          return response({});
        }
        if (r.url.path.endsWith('/guessLike')) return response([]);
        expect(r.url.path, endsWith('/skit/detail'));
        return response({
          'isLiked': statuses.lastOrNull ?? 0,
          'likeCount': total,
        });
      }),
    );
    await api.setToken('test-session');
    final account = AccountStore(api: api);
    await account.initialize();
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: const MaterialApp(
          home: LiveDetail(
            drama: DramaInfo(
              serverId: 7,
              title: 'Test',
              image: 'battle-of-two-cities.png',
            ),
          ),
        ),
      ),
    );
    final heart = find.byType(LikeFeedback);
    Future<void> check(bool liked, int count) async {
      await tester.pumpAndSettle();
      expect(tester.widget<LikeFeedback>(heart).active, liked);
      final label = find.descendant(of: heart, matching: find.byType(Text));
      expect(tester.widget<Text>(label).data, '$count');
    }

    await check(false, 0);
    await tester.tap(heart);
    await check(true, 1);
    await account.refreshProfile();
    await check(true, 1);
    await tester.tap(heart);
    await check(false, 0);
    total = -1;
    await account.refreshProfile();
    await check(false, 0);
    await tester.tap(heart);
    await check(true, 1);
    total = 42;
    await account.refreshProfile();
    await check(true, 42);
    await tester.tap(heart);
    await check(false, 41);
    expect(statuses, [1, 0, 1, 0]);
    pending = Completer<http.Response>();
    await tester.tap(heart);
    await tester.pump();
    expect(tester.widget<LikeFeedback>(heart).active, isTrue);
    await tester.tap(heart);
    await tester.pump();
    expect(statuses, [1, 0, 1, 0, 1]);
    pending.complete(response(null, code: 500, message: 'Failed'));
    await check(false, 41);
    await tester.pumpWidget(const SizedBox());
    account.dispose();
    api.dispose();
  });

  testWidgets(
    'rating submits stars, refreshes the series score and never stores a vote',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final storage = MemorySessionStorage();
      storage.values['rating:user-24:7'] = '4';
      final votes = <Json>[];
      final api = SkitApi(
        storage: storage,
        channelId: '',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/user/info')) return response({'id': 24});
          if (r.url.path.endsWith('/guessLike')) return response([]);
          if (r.url.path.endsWith('/skit/detail')) {
            return response({
              'score': votes.length >= 2 ? 8.3 : 8.5,
              'dramas': [
                {'id': 509},
              ],
            });
          }
          expect(r.url.path, '/skit-planet/skit/v2/score');
          expect(r.method, 'POST');
          expect(r.headers['Authorization'], 'test-session');
          votes.add(jsonDecode(r.body) as Json);
          return switch (votes.length) {
            1 => response(null, code: 500, message: 'Please try again.'),
            2 => response(null),
            _ => response(null, code: 401),
          };
        }),
      );
      await api.setToken('test-session');
      final account = AccountStore(api: api);
      await account.initialize();
      Finder star(int index) => find.byKey(ValueKey('rating-star-$index'));
      bool selected(int index) =>
          tester.widget<Pressable>(star(index)).selected!;
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: const MaterialApp(
            home: LiveDetail(
              drama: DramaInfo(
                serverId: 7,
                title: 'Test',
                image: 'battle-of-two-cities.png',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.text('8.5/10'));
      expect(star(6), findsNothing);
      expect(selected(5), isTrue);
      expect(selected(4), isFalse);
      expect(find.text('Your rating stays on this device.'), findsNothing);
      expect(votes, isEmpty);
      await tap(star(4));
      expect(selected(4), isTrue);
      await tap(star(2));
      expect(selected(4), isFalse);
      expect(selected(2), isTrue);
      await tap(find.text('Save'));
      expect(votes.single, {
        'itemType': 2,
        'itemKey': '7',
        'score': 2,
        'language': 'en',
      });
      expect(find.text('Please try again.'), findsOneWidget);
      expect(selected(2), isTrue);
      await tap(find.text('Save'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('8.3/10'), findsOneWidget);
      expect(storage.values['rating:user-24:7'], '4');
      await tap(find.text('8.3/10'));
      expect(selected(2), isFalse);
      expect(selected(4), isFalse);
      expect(selected(5), isTrue);
      await tap(star(1));
      await tap(find.text('Cancel'));
      expect(votes, hasLength(2));
      await tap(find.text('8.3/10'));
      expect(selected(5), isTrue);
      await tap(find.text('Save'));
      expect(votes.last['score'], 5);
      expect(account.signedIn, isFalse);
      expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await tap(find.text('8.3/10'));
      expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(votes, hasLength(3));
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'detail uses ordered series actors and clears them on title change',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const actors = [
        {
          'name': ' Lin ',
          'avatar': 'https://cdn.example.com/12.jpg',
          'roleName': ' Doctor ',
          'sort': 1,
        },
        {'name': 'Yue', 'avatar': null, 'roleName': '  ', 'sort': 1},
        {'name': 'Jin', 'avatar': '  '},
        {'name': '  '},
      ];
      final paths = <String>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          paths.add(r.url.path);
          if (r.url.path.endsWith('/dramaList') ||
              r.url.path.endsWith('/guessLike')) {
            return response([]);
          }
          return response(switch (r.url.queryParameters['id']) {
            '1' => {'actors': actors},
            '2' => {'actors': []},
            '3' => {'actors': null},
            '4' => {'itemType': 3, 'actors': actors},
            '5' => {'itemType': 4, 'actors': actors},
            '6' => {'itemType': 2, 'actors': actors},
            _ => {},
          });
        }),
      );
      final account = AccountStore(api: api);
      addTearDown(account.dispose);
      addTearDown(api.dispose);
      Future<void> show(int id) async {
        await tester.pumpWidget(
          AccountScope(
            store: account,
            child: MaterialApp(
              home: LiveDetail(
                drama: DramaInfo(
                  serverId: id,
                  title: 'Series',
                  image: 'battle-of-two-cities.png',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final strip = find.byKey(const ValueKey('detail-cast'));
      await show(1);
      expect(find.text('Cast'), findsOneWidget);
      expect(find.text('Brad Pitt'), findsNothing);
      expect(
        tester.getCenter(find.text('Lin')).dx,
        lessThan(tester.getCenter(find.text('Yue')).dx),
      );
      expect(find.text('as Doctor'), findsOneWidget);
      expect(find.textContaining('as '), findsOneWidget);
      expect(
        tester.widget<DetailPage>(find.byType(DetailPage)).cast,
        hasLength(3),
      );
      expect(
        find.descendant(
          of: strip,
          matching: find.byIcon(Icons.person_outline_rounded),
        ),
        findsNWidgets(3),
      );
      for (final id in [2, 3, 4, 5, 7]) {
        await show(id);
        expect(strip, findsNothing);
        expect(find.text('Cast'), findsNothing);
        expect(find.text('Lin'), findsNothing);
        expect(find.text('Episodes'), findsOneWidget);
      }
      await show(6);
      expect(find.text('as Doctor'), findsOneWidget);
      expect(
        paths.where((p) => !p.endsWith('/dramaList')),
        everyElement(
          anyOf(endsWith('/skit/detail'), endsWith('/skit/v2/guessLike')),
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('guessLike shows ordered pairs and opens the selected series', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1250);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <http.Request>[];
    final first = Completer<http.Response>();
    final api = SkitApi(
      storage: MemorySessionStorage(),
      channelId: 'cinema',
      client: MockClient((r) async {
        if (r.url.path.endsWith('/guessLike')) {
          requests.add(r);
          return requests.length == 1 ? first.future : response([]);
        }
        if (r.url.path.endsWith('/dramaList')) return response([]);
        expect(r.url.queryParameters['channelId'], 'cinema');
        return response({
          'name': 'Series ${r.url.queryParameters['id']}',
          'dramas': [
            {'id': 509},
          ],
        });
      }),
    )..deviceId = 'installation';
    final account = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(account.dispose);
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: const MaterialApp(
          home: LiveDetail(
            drama: DramaInfo(serverId: 19, title: 'Original', image: ''),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Series 19'), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-episode-0')), findsOneWidget);
    expect(find.text('You Might Like'), findsNothing);
    final r = requests.single;
    expect(r.method, 'GET');
    expect(r.url.path, '/skit-planet/skit/v2/guessLike');
    expect(r.url.queryParameters, {
      'itemType': '2',
      'itemKey': '19',
      'language': 'en',
      'channelId': 'cinema',
      'limit': '6',
    });
    expect(r.headers['X-Package-Name'], 'com.cinera');
    expect(r.headers['device'], 'apple');
    expect(r.headers['channelId'], 'cinema');
    expect(r.headers['deviceUuid'], 'installation');
    expect(r.headers['Authorization'], isNull);
    expect(r.headers['X-Playback-Session-Id'], isNull);
    first.complete(
      response([
        {
          'itemType': 2,
          'itemKey': '26',
          'title': 'Signal',
          'cover': 'https://cdn.example.com/26.jpg',
          'tags': [' Drama ', '', 'Romance', 'Other'],
        },
        {'itemType': 2, 'itemKey': '19', 'title': 'Self'},
        {'itemType': 4, 'itemKey': '12', 'title': 'Wrong type'},
        {'itemType': 2, 'itemKey': 'bad', 'title': 'Invalid'},
        {'itemType': 2, 'itemKey': '13', 'title': 'Sunset', 'tags': []},
        {
          'itemType': 2,
          'itemKey': '17',
          'title': 'Moon',
          'tags': ['Mystery'],
        },
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('You Might Like'), findsOneWidget);
    expect(find.text('Drama · Romance'), findsOneWidget);
    expect(find.text('Mystery'), findsOneWidget);
    final cards = tester
        .widget<DetailPage>(find.byType(DetailPage))
        .recommendations;
    expect(cards.map((d) => d.serverId), [26, 13, 17]);
    expect(cards.first.image, 'https://cdn.example.com/26.jpg');
    expect(cards[1].genre, isEmpty);
    final one = tester.getTopLeft(find.text('Signal'));
    final two = tester.getTopLeft(find.text('Sunset'));
    final three = tester.getTopLeft(find.text('Moon'));
    expect(one.dy, two.dy);
    expect(one.dx, lessThan(two.dx));
    expect(three.dx, one.dx);
    expect(three.dy, greaterThan(one.dy));
    await tester.tap(find.text('Sunset'));
    await tester.pumpAndSettle();
    expect(find.text('Series 13'), findsOneWidget);
    expect(find.text('You Might Like'), findsNothing);
    expect(requests.last.url.queryParameters['itemKey'], '13');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Sunset'), findsOneWidget);
    expect(requests, hasLength(2));
  });

  testWidgets('guessLike ignores late responses from a previous session', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = <Completer<http.Response>>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      channelId: '',
      client: MockClient((r) async {
        if (r.url.path.endsWith('/user/info')) return response({'id': 24});
        if (!r.url.path.endsWith('/guessLike')) return response({});
        expect(
          r.headers['Authorization'],
          pending.length == 1 ? 'raw-token' : null,
        );
        expect(r.headers['channelId'], isNull);
        expect(r.url.queryParameters['channelId'], isNull);
        pending.add(Completer<http.Response>());
        return pending.last.future;
      }),
    );
    final account = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(account.dispose);
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: const MaterialApp(
          home: LiveDetail(
            drama: DramaInfo(serverId: 19, title: 'Original', image: ''),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await api.setToken('raw-token');
    await account.refreshProfile();
    await tester.pumpAndSettle();
    pending[1].complete(
      response([
        {'itemType': 2, 'itemKey': '52', 'title': 'Personal'},
      ]),
    );
    pending[0].complete(
      response([
        {'itemType': 2, 'itemKey': '71', 'title': 'Stale'},
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Personal'), findsOneWidget);
    expect(find.text('Stale'), findsNothing);
    await account.signOut();
    await tester.pumpAndSettle();
    expect(find.text('Personal'), findsNothing);
    expect(pending, hasLength(3));
    pending.last.complete(response([], code: -1));
    await tester.pumpAndSettle();
    expect(find.text('You Might Like'), findsNothing);
    expect(find.text('Episodes'), findsOneWidget);
  });

  testWidgets(
    'live detail caches the series but reloads recommendations on re-entry',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      var requests = 0;
      var guesses = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/user/info')) return response({'id': 24});
          if (r.url.path.endsWith('/guessLike')) {
            guesses++;
            return response([], code: guesses == 1 ? -404 : 0);
          }
          requests++;
          return response({
            'id': 7,
            'name': 'API title',
            'cover': 'euphoria-cover.png',
            'likeCount': 42,
            'score': 8.5,
            'dramas': [
              for (var i = 0; i < 6; i++)
                {'id': i + 1, 'needPay': i > 2 ? 1 : 0},
            ],
          });
        }),
      );
      await api.setToken('test-session');
      final account = AccountStore(api: api);
      await account.initialize();
      Widget page(int key) => AccountScope(
        store: account,
        child: MaterialApp(
          home: LiveDetail(
            key: ValueKey(key),
            drama: const DramaInfo(
              serverId: 7,
              title: 'Fallback title',
              image: 'battle-of-two-cities.png',
              genre: 'Fantasy',
            ),
          ),
        ),
      );
      await tester.pumpWidget(page(1));
      expect(find.text('0.0/10'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(DetailPage), findsOneWidget);
      expect(find.text('API title'), findsOneWidget);
      expect(
        tester.widget<Art>(find.byKey(const ValueKey('detail-poster'))).name,
        'battle-of-two-cities.png',
      );
      expect(find.text('42'), findsOneWidget);
      expect(find.text('8.5/10'), findsOneWidget);
      await tester.tap(find.text('8.5/10'));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('API title')),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(find.text('8.5/10'), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('Watch Trailer'), findsOneWidget);
      expect(find.text(detailSynopsis), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('detail-scroll')),
        const Offset(0, -460),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail-cast')), findsNothing);
      expect(find.byKey(const ValueKey('detail-episodes')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('detail-recommendations')),
        findsNothing,
      );
      expect(find.text('The Last Signal'), findsNothing);
      expect(find.text('Afterlight'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(page(2));
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(guesses, 2);
      expect(find.text('You Might Like'), findsNothing);
      expect(find.text('API title'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );
}
