import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/startup.dart';
import 'package:reelmax/src/live_category.dart';
import 'package:reelmax/src/live_catalog.dart' show LiveHome;
import 'api_test.dart' show MemorySessionStorage, response;

void main() {
  testWidgets('pending home artwork does not block player startup', (
    tester,
  ) async {
    const cover = NetworkImage('https://example.test/pending.jpg');
    final image = Completer<ImageInfo>();
    imageCache.putIfAbsent(
      cover,
      () => OneFrameImageStreamCompleter(image.future),
    );
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient(
        (request) async => response({
          'tabs': [
            {
              'dramas': [
                {'skitId': 1, 'cover': cover.url},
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
        child: const MaterialApp(home: StartupGate(child: Text('Home ready'))),
      ),
    );
    await tester.pump();
    expect(imageCache.statusForKey(cover).pending, isTrue);
    expect(find.text('Home ready'), findsOneWidget);
    image.complete(ImageInfo(image: (await tester.runAsync(createTestImage))!));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    imageCache.evict(cover);
    account.dispose();
    api.dispose();
  });

  for (final slowPath in ['skit/show', 'skit/init']) {
    testWidgets(
      'startup prioritizes home with $slowPath pending and shares category preload',
      (tester) async {
        final pending = Completer<http.Response>();
        final requests = <String, int>{};
        final categoryData = {
          'init': [
            {'id': 1, 'title': 'Prepared genres', 'module': []},
          ],
        };
        final api = SkitApi(
          storage: MemorySessionStorage(),
          client: MockClient((request) async {
            final path = request.url.path.endsWith('/show')
                ? 'skit/show'
                : 'skit/init';
            requests[path] = (requests[path] ?? 0) + 1;
            if (path == slowPath) return pending.future;
            return response(path == 'skit/show' ? {'tabs': []} : categoryData);
          }),
        );
        final account = AccountStore(api: api);
        var categoryOpen = false;
        late StateSetter switchPage;
        await tester.pumpWidget(
          AccountScope(
            store: account,
            child: MaterialApp(
              home: StartupGate(
                child: StatefulBuilder(
                  builder: (context, setPage) {
                    switchPage = setPage;
                    return categoryOpen
                        ? Scaffold(body: LiveCategory(openDetail: (_) {}))
                        : const Text('Home ready');
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 12));
        expect(requests, {'skit/show': 1, 'skit/init': 1});
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
        expect(find.text('Home ready'), findsOneWidget);
        switchPage(() => categoryOpen = true);
        await tester.pump();
        expect(
          find.byType(CircularProgressIndicator),
          slowPath == 'skit/init' ? findsOneWidget : findsNothing,
        );
        expect(requests, {'skit/show': 1, 'skit/init': 1});
        pending.complete(
          response(slowPath == 'skit/show' ? {'tabs': []} : categoryData),
        );
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
        switchPage(() => categoryOpen = true);
        await tester.pump();
        expect(find.text('Prepared genres'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(requests, {'skit/show': 1, 'skit/init': 1});
        await tester.pumpWidget(const SizedBox());
        account.dispose();
        api.dispose();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'failed background category preload does not block home and remains retriable',
    (tester) async {
      var categoryRequests = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/show')) return response({'tabs': []});
          categoryRequests++;
          return categoryRequests == 1
              ? response(null, code: 500, message: 'Unavailable')
              : response({
                  'init': [
                    {'id': 1, 'title': 'Recovered category', 'module': []},
                  ],
                });
        }),
      );
      final account = AccountStore(api: api);
      var categoryOpen = false;
      late StateSetter switchPage;
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: StartupGate(
              child: StatefulBuilder(
                builder: (context, setPage) {
                  switchPage = setPage;
                  return categoryOpen
                      ? Scaffold(body: LiveCategory(openDetail: (_) {}))
                      : const Text('Home ready');
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      expect(find.text('Home ready'), findsOneWidget);
      expect(categoryRequests, 1);
      switchPage(() => categoryOpen = true);
      await tester.pumpAndSettle();
      expect(categoryRequests, 2);
      expect(find.text('Recovered category'), findsOneWidget);
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'public preload starts before local session restoration finishes',
    (tester) async {
      final storage = (await tester.runAsync(
        () async => _DelayedSessionStorage(),
      ))!;
      var requests = 0;
      final api = SkitApi(
        storage: storage,
        client: MockClient((request) async {
          expectSync(request.headers['Authorization'], isNull);
          requests++;
          return response(
            request.url.path.endsWith('/skit/show')
                ? {'tabs': []}
                : {'init': []},
          );
        }),
      );
      final account = AccountStore(api: api);
      late BuildContext startupContext;
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                startupContext = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        final preparation = prepareStartup(startupContext);
        await Future<void>.delayed(Duration.zero);
        expect(storage.ready.isCompleted, false);
        expect(requests, 2);
        storage.ready.complete();
        await preparation.timeout(const Duration(seconds: 3));
      });
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('slow profile cannot delay startup category preload', (
    tester,
  ) async {
    final storage = MemorySessionStorage();
    final seed = SkitApi(storage: storage);
    await seed.setToken('saved-session');
    await seed.saveProfile({'id': 24, 'nickname': 'Viewer'}, 'saved-session');
    seed.dispose();
    final profile = Completer<http.Response>();
    var categoryRequests = 0;
    final api = SkitApi(
      storage: storage,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/user/info')) {
          expect(request.headers['Authorization'], 'saved-session');
          return profile.future;
        }
        expect(request.headers['Authorization'], isNull);
        if (request.url.path.endsWith('/skit/show')) {
          return response({'tabs': []});
        }
        expect(request.url.path, endsWith('/skit/init'));
        categoryRequests++;
        return response({
          'init': [
            {
              'id': 1,
              'title': 'Fresh',
              'module': [
                {
                  'id': 1,
                  'title': 'Ready on first visit',
                  'style': 3,
                  'skits': [
                    {
                      'id': 1,
                      'name': 'Drama A',
                      'cover': 'poster-obsession.png',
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
    late BuildContext startupContext;
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              startupContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => prepareStartup(startupContext).timeout(const Duration(seconds: 3)),
    );
    expect(profile.isCompleted, false);
    expect(account.restoring, true);
    expect(categoryRequests, 1);
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: Scaffold(body: LiveCategory(openDetail: (_) {})),
        ),
      ),
    );
    expect(find.text('Fresh'), findsOneWidget);
    expect(find.text('Ready on first visit'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(categoryRequests, 1);
    profile.complete(response({'id': 24, 'nickname': 'Viewer'}));
    await tester.runAsync(account.initialize);
    await tester.pumpWidget(const SizedBox());
    account.dispose();
    api.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('startup prepares home, history and category data', (
    tester,
  ) async {
    final storage = MemorySessionStorage();
    await storage.write(
      'watch-history:guest',
      jsonEncode([
        {'skitId': 1, 'cover': 'history-fashion.png'},
      ]),
    );
    var categoryRequests = 0;
    var homeRequests = 0;
    final api = SkitApi(
      storage: storage,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/skit/show')) {
          homeRequests++;
          return response({
            'tabs': [
              {
                'status': 1,
                'sort': 1,
                'dramas': [
                  {'skitId': 1, 'cover': 'battle-of-two-cities.png'},
                  {'skitId': 2, 'cover': 'euphoria-cover.png'},
                ],
              },
            ],
          });
        }
        expect(request.url.path, endsWith('/skit/init'));
        categoryRequests++;
        return response({
          'init': [
            {
              'id': 1,
              'module': [
                {
                  'style': 3,
                  'skits': [
                    {'id': 1, 'cover': 'poster-obsession.png'},
                  ],
                },
              ],
            },
          ],
        });
      }),
    );
    final account = AccountStore(api: api);
    late BuildContext startupContext;
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              startupContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.runAsync(() => prepareStartup(startupContext));
    expect(account.watchHistory.rows('guest'), hasLength(1));
    expect(categoryRequests, 1);
    expect(homeRequests, 1);
    await api.cachedGet('skit/init', {'language': 'en', 'device': 'apple'});
    await api.cachedGet('skit/show');
    expect(categoryRequests, 1);
    expect(homeRequests, 1);
    await tester.pumpWidget(const SizedBox());
    account.dispose();
    api.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'startup stops waiting after two seconds even while preparation is pending',
    (tester) async {
      final api = SkitApi(storage: MemorySessionStorage());
      final account = AccountStore(api: api);
      final preparation = Completer<void>();
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: StartupGate(
              prepare: (_) => preparation.future,
              child: const Text('Home ready'),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1900));
      expect(find.byKey(const ValueKey('startup-screen')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      expect(find.text('Home ready'), findsOneWidget);
      preparation.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'offline home exits startup, shares preload and retries on the home page',
    (tester) async {
      final pending = Completer<http.Response>();
      var homeRequests = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/init')) return response({'init': []});
          homeRequests++;
          return homeRequests == 1 ? pending.future : response({'tabs': []});
        }),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: StartupGate(
              child: Scaffold(
                body: LiveHome(
                  active: true,
                  openDetail: (_) {},
                  openSearch: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      expect(find.byType(LiveHome), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(homeRequests, 1);
      pending.complete(response(null, code: 500, message: 'Server offline'));
      await tester.pumpAndSettle();
      expect(find.text('Server offline'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(homeRequests, 2);
      expect(find.text('No videos available yet.'), findsOneWidget);
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'startup waits for preparation, blocks input and keeps home mounted',
    (tester) async {
      final prepared = Completer<void>();
      final home = GlobalKey<_HomeProbeState>();
      var preparations = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StartupGate(
            prepare: (_) {
              preparations++;
              return prepared.future;
            },
            child: _HomeProbe(key: home),
          ),
        ),
      );
      expect(home.currentState, isNull);
      expect(find.byKey(const ValueKey('startup-screen')), findsOneWidget);
      expect(find.text('Open home'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1100));
      expect(find.byKey(const ValueKey('startup-screen')), findsOneWidget);
      prepared.complete();
      await tester.pump();
      final state = home.currentState!;
      await tester.tap(find.text('Open home'), warnIfMissed: false);
      expect(state.taps, 0);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      expect(home.currentState, same(state));
      await tester.tap(find.text('Open home'));
      expect(state.taps, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(preparations, 1);
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('prewarming the shell keeps it inert until the wipe finishes', (
    tester,
  ) async {
    final ready = Completer<void>();
    final home = GlobalKey<_HomeProbeState>();
    await tester.pumpWidget(
      MaterialApp(
        home: StartupGate(
          preloadChild: true,
          prepare: (_) => ready.future,
          child: _HomeProbe(key: home),
        ),
      ),
    );
    final state = home.currentState!;
    var revealed = false;
    StartupGate.revealed(state.context).then((_) => revealed = true);
    await tester.tap(find.text('Open home'), warnIfMissed: false);
    expect(state.taps, 0);
    ready.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(revealed, isFalse);
    await tester.pumpAndSettle();
    expect(revealed, isTrue);
    expect(home.currentState, same(state));
    await tester.tap(find.text('Open home'));
    expect(state.taps, 1);
  });

  testWidgets('ready home opens during the end of the logo motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StartupGate(
          prepare: (_) async {},
          child: const Text('Home ready'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 810));
    expect(find.byType(StartupArtwork), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump(const Duration(milliseconds: 380));
    expect(find.byType(StartupArtwork), findsNothing);
    expect(find.text('Home ready'), findsOneWidget);
  });

  testWidgets('tapping the mark shortens the intro without tapping home', (
    tester,
  ) async {
    final home = GlobalKey<_HomeProbeState>();
    await tester.pumpWidget(
      MaterialApp(
        home: StartupGate(
          prepare: (_) async {},
          child: _HomeProbe(key: home),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(ReelLaunchMark));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 210));
    await tester.pump(const Duration(milliseconds: 370));
    expect(find.byType(StartupArtwork), findsNothing);
    expect(home.currentState!.taps, 0);
  });

  testWidgets('skipping does not bypass pending home preparation', (
    tester,
  ) async {
    final prepared = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: StartupGate(
          prepare: (_) => prepared.future,
          child: const Text('Home ready'),
        ),
      ),
    );
    await tester.tap(find.byType(ReelLaunchMark));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Home ready'), findsNothing);
    expect(find.byType(StartupArtwork), findsOneWidget);
    prepared.complete();
    await tester.pumpAndSettle();
    expect(find.byType(StartupArtwork), findsNothing);
    expect(find.text('Home ready'), findsOneWidget);
  });

  testWidgets('startup keeps moving while waiting for preparation', (
    tester,
  ) async {
    final prepared = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: StartupGate(
          prepare: (_) => prepared.future,
          child: const Text('Home ready'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1100));
    final artwork = tester.widget<StartupArtwork>(find.byType(StartupArtwork));
    expect(artwork.animation.value, 1);
    final phase = artwork.ambience.value;
    await tester.pump(const Duration(milliseconds: 400));
    expect(artwork.ambience.value, isNot(phase));
    expect(find.byKey(const ValueKey('startup-screen')), findsOneWidget);
    prepared.complete();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(StartupArtwork), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final stalled in [false, true]) {
    testWidgets(
      'startup ${stalled ? 'timeout' : 'failure'} releases the shell without retrying preload',
      (tester) async {
        final pending = Completer<void>();
        var attempts = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: StartupGate(
              prepare: (_) {
                attempts++;
                return stalled
                    ? pending.future
                    : Future.error(StateError('offline'));
              },
              child: const Text('Home ready'),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(attempts, 1);
        expect(find.byKey(const ValueKey('startup-retry')), findsNothing);
        expect(find.text('Home ready'), findsOneWidget);
        if (stalled) pending.completeError(StateError('late network failure'));
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
        expect(find.text('Home ready'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'reduced motion skips the brand animation and early disposal is safe',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: StartupGate(
              prepare: (_) async {},
              child: const Text('Home ready'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('startup-screen')), findsNothing);
      final prepared = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: StartupGate(
            prepare: (_) => prepared.future,
            child: const Text('Home ready'),
          ),
        ),
      );
      await tester.pumpWidget(const SizedBox());
      prepared.complete();
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('startup artwork fits phone sizes and exports visual previews', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final font = FontLoader('Commissioner')
      ..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf'));
    await font.load();
    for (final size in [const Size(390, 844), const Size(360, 640)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        const MaterialApp(
          home: RepaintBoundary(
            key: ValueKey('startup-capture'),
            child: StartupArtwork(),
          ),
        ),
      );
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('startup-capture')),
      );
      await tester.runAsync(() async {
        final picture = await boundary.toImage(pixelRatio: 1);
        final data = await picture.toByteData(format: ui.ImageByteFormat.png);
        final file = File(
          'build/verification/startup-${size.width.toInt()}.png',
        );
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
        picture.dispose();
      });
      expect(tester.takeException(), isNull);
    }
  });
}

class _HomeProbe extends StatefulWidget {
  const _HomeProbe({super.key});
  @override
  State<_HomeProbe> createState() => _HomeProbeState();
}

class _HomeProbeState extends State<_HomeProbe> {
  int taps = 0;
  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: () => setState(() => taps++),
      child: const Text('Open home'),
    ),
  );
}

class _DelayedSessionStorage extends MemorySessionStorage {
  final ready = Completer<void>();
  @override
  Future<String?> read(String key) async {
    if (key.startsWith('session:')) await ready.future;
    return super.read(key);
  }
}
