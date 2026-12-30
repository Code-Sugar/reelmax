import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/data.dart';
import 'package:reelmax/src/live_player.dart';
import 'package:reelmax/src/player_panels.dart';
import 'package:reelmax/src/design.dart';
import 'package:reelmax/src/media.dart';
import 'package:reelmax/src/auth.dart';
import 'package:reelmax/src/account_ui.dart';
import 'package:reelmax/src/live_store.dart';
import 'api_test.dart' show MemorySessionStorage, playbackRedirect, response;
import 'support/fake_video.dart';

class NetworkVideo extends FakeVideoPlatform {
  Duration initialBuffer = const Duration(seconds: 20);
  final seeks = <int>[];

  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    final id = (await super.createWithOptions(options))!;
    final start = options.dataSource.httpHeaders['X-ReelMax-Start-Ms'];
    if (start != null) positions[id] = Duration(milliseconds: int.parse(start));
    return id;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) {
    seeks.add(playerId);
    return super.seekTo(playerId, position);
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final stream = super.videoEventsFor(playerId);
    scheduleMicrotask(
      () => events[playerId]?.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [DurationRange(Duration.zero, initialBuffer)],
        ),
      ),
    );
    return stream;
  }

  final speeds = <int, double>{};
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    speeds[playerId] = speed;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Colors.black);
}

void main() {
  for (final scenario in [
    'local balance',
    'server balance',
    'server translated balance',
    'successful unlock',
  ]) {
    testWidgets(
      'locked episode handles $scenario with opaque unlock and product drawer',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        VideoPlayerPlatform.instance = NetworkVideo();
        var buys = 0, productLoads = 0;
        var unlocked = false;
        final api = SkitApi(
          storage: MemorySessionStorage(),
          client: MockClient((r) async {
            if (r.url.path.endsWith('/dramaList')) {
              return response([
                {
                  'id': 3,
                  'cover': 'battle-of-two-cities.png',
                  'needPay': 1,
                  'isUnlocked': unlocked ? 1 : 0,
                  'coin': 50,
                },
              ]);
            }
            if (r.url.path.endsWith('/buyDrama')) {
              buys++;
              if (scenario == 'successful unlock') {
                unlocked = true;
                return response('Purchase successful');
              }
              return response(
                null,
                code: 500,
                message: scenario == 'server translated balance'
                    ? '\u4f59\u989d\u4e0d\u8db3'
                    : 'Insufficient balance',
              );
            }
            if (r.url.path.endsWith('/coin/price/list')) {
              fail('Player drawer must not request coin products');
            }
            if (r.url.path.endsWith('/subscription/price/list')) {
              productLoads++;
              return response([
                {
                  'id': 1,
                  'name': 'Monthly membership',
                  'describe': 'Watch all episodes',
                  'currentCost': 2.99,
                  'currency': 'USD',
                  'status': 1,
                },
              ]);
            }
            if (r.url.path.endsWith('/user/info')) {
              return response({
                'id': 24,
                'email': 'viewer@example.com',
                'balance': scenario == 'local balance' ? 10 : 100,
              });
            }
            if (r.url.path.endsWith('/skit/media/play')) {
              return playbackRedirect('https://cdn.example/movie.mp4');
            }
            return response({});
          }),
        );
        await api.setToken('test-session');
        final account = AccountStore(api: api);
        account.user =
            DemoAccount(
                name: 'Viewer',
                email: 'viewer@example.com',
                provider: 'email',
              )
              ..id = 24
              ..balance = scenario == 'local balance' ? 10 : 100;
        await tester.pumpWidget(
          AccountScope(
            store: account,
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: LivePlayer(
                skit: const DramaInfo(
                  serverId: 1,
                  title: 'Test',
                  image: 'battle-of-two-cities.png',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final card = find.byKey(const ValueKey('episode-unlock-card'));
        final surface =
            tester
                    .widget<Container>(
                      find
                          .descendant(
                            of: card,
                            matching: find.byType(Container),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration;
        expect(surface.color, const Color(0xff1b1e20));
        expect(surface.gradient, isNull);
        await tester.tap(
          find.descendant(of: card, matching: find.byType(AccountButton)),
        );
        await tester.pumpAndSettle();
        expect(buys, scenario == 'local balance' ? 0 : 1);
        expect(find.text('Insufficient balance'), findsNothing);
        expect(find.text('Retry'), findsNothing);
        if (scenario == 'successful unlock') {
          expect(card, findsNothing);
          expect(productLoads, 0);
        } else {
          expect(find.byType(LiveStorePage), findsOneWidget);
          expect(find.byKey(const ValueKey('store-drawer')), findsOneWidget);
          expect(find.text('Monthly membership'), findsOneWidget);
          expect(find.text('Coins'), findsNothing);
          expect(find.text('Available balance'), findsNothing);
          expect(find.byType(AccountSegments), findsNothing);
          expect(productLoads, 1);
          await tester.tap(
            find.byWidgetPredicate(
              (w) => w is CircleControl && w.label == 'Close products',
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(LiveStorePage), findsNothing);
          expect(card, findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        account.dispose();
        api.dispose();
      },
    );
  }

  test('extensionless signed backend URL explicitly selects HLS', () {
    expect(
      videoFormatHint(
        Uri.parse('http://server/skit-planet/skit/media/play?token=secret'),
      ),
      VideoFormat.hls,
    );
    expect(
      videoFormatHint(Uri.parse('https://cdn/movie.m3u8?sig=test')),
      VideoFormat.hls,
    );
    expect(videoFormatHint(Uri.parse('https://cdn/movie.mp4')), isNull);
  });

  testWidgets('a locked guest episode requires sign-in before unlocking', (
    tester,
  ) async {
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/register')) {
          return response({
            'authorization': 'test-token',
            'info': {'id': 24},
          });
        }
        expect(request.url.path, endsWith('/dramaList'));
        return response([
          {'id': 9, 'isLogin': 1, 'needPay': 1, 'isUnlocked': 0, 'coin': 15},
        ]);
      }),
    );
    final account = AccountStore(api: api);
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: const MaterialApp(
          home: LivePlayer(
            skit: DramaInfo(
              serverId: 2,
              title: 'Test',
              image: 'battle-of-two-cities.png',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('episode-unlock-card'));
    expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
    expect(card, findsNothing);
    await account.loginEmail('test@example.com', 'test-password');
    Navigator.of(tester.element(find.byType(AuthPage))).pop();
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    final cover = tester.widget<Art>(
      find.descendant(
        of: find.byKey(const ValueKey('live-video-gesture-0')),
        matching: find.byType(Art),
      ),
    );
    expect(cover.name, 'battle-of-two-cities.png');
    expect(cover.placeholderColor, Colors.black);
    expect(cover.previewFromCache, isTrue);
    expect(find.byType(AuthPage), findsNothing);
    await tester.pumpWidget(const SizedBox());
    account.dispose();
    api.dispose();
  });

  testWidgets(
    'login-only episode opens one login drawer, cancels cleanly and resumes after login',
    (tester) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      var plays = 0;
      final api = SkitApi(
        baseUrl: 'http://server/skit-planet/',
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/dramaList')) {
            return response([
              if (r.url.queryParameters['userId'] == '24')
                {'id': 556, 'needPay': 1, 'isUnlocked': 0},
              {
                'id': 557,
                'isLogin': 1,
                'needPay': 0,
                'cover': 'battle-of-two-cities.png',
              },
            ]);
          }
          if (r.url.path.endsWith('/checkEmailExists')) {
            return response({'status': 1});
          }
          if (r.url.path.endsWith('/register')) {
            return response({
              'authorization': 'test-token',
              'info': {'id': 24, 'email': 'test@example.com'},
            });
          }
          if (r.url.path.endsWith('/skit/media/play')) {
            plays++;
            return playbackRedirect('https://cdn.example/master.m3u8');
          }
          if (r.url.host == 'cdn.example') {
            return http.Response('#EXTM3U', 200);
          }
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: LivePlayer(
              skit: const DramaInfo(
                serverId: 1,
                title: 'Test',
                image: 'battle-of-two-cities.png',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(plays, 0);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(
        find.byWidgetPredicate((w) => w is CircleControl && w.label == 'Close'),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('login-drawer')), findsNothing);
      expect(find.text('Retry'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('login-drawer')), findsNothing);
      await tester.tapAt(tester.getCenter(find.byType(PageView)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
      expect(find.byType(AuthPage), findsOneWidget);
      await account.loginEmail('test@example.com', 'test-password');
      tester
          .element(find.byType(AuthPage))
          .findAncestorStateOfType<NavigatorState>()!
          .pop();
      await tester.pumpAndSettle();
      expect(find.byType(AuthPage), findsNothing);
      expect(find.byKey(const ValueKey('login-drawer')), findsNothing);
      expect(plays, 1);
      expect(find.text('Episodes 02'), findsOneWidget);
      expect(platform.playing.values.where((v) => v), hasLength(1));
      expect(account.watchHistory.rows('user-24').single['dramaId'], 557);
      expect(account.watchHistory.rows('guest'), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'only an authentication failure opens the login sheet on playback',
    (tester) async {
      var requests = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/dramaList')) {
            return response([
              {'id': 625},
            ]);
          }
          expect(r.url.path, endsWith('/skit/media/play'));
          return response(
            null,
            code: ++requests == 1 ? 500 : 401,
            message: 'Unavailable',
          );
        }),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: const MaterialApp(
            home: LivePlayer(
              skit: DramaInfo(
                serverId: 84,
                title: 'Test',
                image: 'battle-of-two-cities.png',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AuthPage), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AuthPage), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(requests, 2);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'live playback uses HLS and original panels preserve position and server locks',
    (tester) async {
      final font = FontLoader('Commissioner')
        ..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf'));
      await font.load();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final played = <int>[];
      var reaction = Completer<http.Response>();
      const playUrl = 'https://cdn.example/master.m3u8?token=signed';
      const variant = 'https://cdn.example/720p.m3u8?playlistSig=test';
      final selections = <int, String?>{};
      for (var id = 0; id < 10; id++) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel('reelmax/video_quality/$id'),
          (call) async {
            if (call.method == 'variants') return {variant: 720};
            if (call.method == 'park') return null;
            selections[id] = call.arguments as String?;
            return true;
          },
        );
      }
      final api = SkitApi(
        baseUrl: 'http://server/skit-planet/',
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/likeDrama') ||
              r.url.path.endsWith('/collectDrama')) {
            return reaction.future;
          }
          if (r.url.path.endsWith('/dramaList')) {
            return response([
              for (var i = 1; i <= 6; i++)
                {
                  'id': i,
                  'cover': 'battle-of-two-cities.png',
                  'needPay': i == 3 ? 1 : 0,
                  'isUnlocked': 0,
                  'coin': 50,
                },
            ]);
          }
          if (r.url.path.endsWith('/skit/media/play')) {
            expect(r.headers['Authorization'], 'app-session-test');
            expect(r.method, 'GET');
            expect(r.bodyBytes, isEmpty);
            played.add(int.parse(r.url.queryParameters['dramaId']!));
            return playbackRedirect(playUrl);
          }
          if (r.url.host == 'cdn.example') {
            expect(r.headers.containsKey('Authorization'), isFalse);
            expect(r.headers.containsKey('X-Playback-Session-Id'), isFalse);
            return http.Response(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=1280x720\n?token=signed&playlist=720p.m3u8&playlistSig=test\n',
              200,
            );
          }
          return response({});
        }),
      );
      await api.setToken('app-session-test');
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: LivePlayer(
              skit: const DramaInfo(
                serverId: 1,
                title: 'Test',
                image: 'battle-of-two-cities.png',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(platform.sources.values.first.formatHint, VideoFormat.hls);
      expect(platform.sources.values.first.uri, playUrl);
      expect(platform.sources.values.first.httpHeaders, {
        'X-ReelMax-Cache-Scope': matches(RegExp(r'^\d+$')),
      });
      expect(played, [1, 2]); // Next episode is ready before any swipe.
      expect(platform.playing[1], isNot(true));
      platform.positions[0] = const Duration(seconds: 8);
      await tester.pump(const Duration(milliseconds: 600));
      Finder control(String label) =>
          find.byWidgetPredicate((w) => w is CircleControl && w.label == label);
      LikeFeedback feedback(String label) => tester.widget<LikeFeedback>(
        find.ancestor(of: control(label), matching: find.byType(LikeFeedback)),
      );
      await tester.tap(control('Like'));
      await tester.pump();
      expect(reaction.isCompleted, isFalse);
      expect(feedback('Like').active, isTrue);
      reaction.complete(response({}));
      await tester.pumpAndSettle();
      expect(feedback('Like').active, isTrue);

      reaction = Completer<http.Response>();
      await tester.tap(control('Collect'));
      await tester.pump();
      expect(reaction.isCompleted, isFalse);
      expect(feedback('Saved').active, isTrue);
      reaction.complete(http.Response('{"code":500,"msg":"Failed"}', 200));
      await tester.pumpAndSettle();
      expect(feedback('Collect').active, isFalse);
      final panelSnapshot = find.descendant(
        of: find.byType(PlayerPanel),
        matching: find.byType(TransitionSnapshot),
      );
      await tester.tap(control('Auto'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(tester.widget<TransitionSnapshot>(panelSnapshot).active, isTrue);
      expect(platform.playing[0], true);
      await tester.pumpAndSettle();
      expect(tester.widget<TransitionSnapshot>(panelSnapshot).active, isFalse);
      expect(find.byType(QualityPanel), findsOneWidget);
      expect(find.byType(PlayerPanel), findsOneWidget);
      expect(platform.playing[0], true);
      expect(find.byKey(const ValueKey('quality-option-4K')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('quality-option-720p')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(selections[0], variant);
      expect(platform.sources, hasLength(2));
      expect(platform.positions[0], const Duration(seconds: 8));
      expect(platform.playing[0], true);
      await tester.tap(control('List'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.byKey(const ValueKey('episode-playing-bars')),
        findsOneWidget,
      );
      expect(find.byType(EpisodePanel), findsOneWidget);
      expect(find.byType(PlayerPanel), findsOneWidget);
      expect(find.byKey(const ValueKey('episode-lock-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('episode-lock-4')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('episode-option-2')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(played, [1, 2]);
      expect(find.text('Episodes 02'), findsOneWidget);
      expect(control('720p'), findsOneWidget);
      Future<void> selectEpisode(int number) async {
        await tester.tap(control('List'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.byKey(ValueKey('episode-option-$number')));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
      }

      platform.positions[1] = const Duration(seconds: 12);
      await tester.pump(const Duration(milliseconds: 600));
      await selectEpisode(1);
      // Reuse the same decoder, buffered data, resolution and last position.
      expect(played, [1, 2]);
      expect(platform.sources, hasLength(2));
      expect(platform.positions[0], const Duration(seconds: 8));
      expect(
        find.byWidgetPredicate((w) => w is CircleControl && w.label == '720p'),
        findsOneWidget,
      );
      expect(platform.playing[0], true);
      expect(platform.playing[1], false);
      await selectEpisode(2);
      expect(platform.positions[1], const Duration(seconds: 12));
      expect(played, [1, 2]);
      await selectEpisode(4);
      await selectEpisode(5);
      expect(platform.events.length, 3);
      expect(platform.events.containsKey(0), false);
      await selectEpisode(2);
      // The evicted previous episode is prepared again before navigating back.
      expect(played, [1, 2, 4, 5, 6, 2, 1]);
      await selectEpisode(1);
      expect(played, [1, 2, 4, 5, 6, 2, 1]);
      expect(
        platform.positions[platform.playing.entries
            .singleWhere((e) => e.value)
            .key],
        const Duration(seconds: 8),
      );
      expect(platform.events.length, 3);
      expect(platform.playing.values.where((v) => v), hasLength(1));
      final gestureArea = find.byKey(const ValueKey('live-video-gesture-0'));
      final center = tester.getCenter(gestureArea);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 300));
      AnimatedOpacity chromeState() => tester.widget<AnimatedOpacity>(
        find
            .ancestor(
              of: control('List'),
              matching: find.byType(AnimatedOpacity),
            )
            .first,
      );
      expect(chromeState().opacity, 0);
      final hiddenX = tester.getCenter(control('List')).dx;
      // The first tap reveals controls without interrupting playback.
      await tester.tapAt(center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 85));
      final enteringX = tester.getCenter(control('List')).dx;
      await tester.pumpAndSettle();
      expect(chromeState().opacity, 1);
      expect(
        enteringX,
        inExclusiveRange(tester.getCenter(control('List')).dx, hiddenX),
      );
      expect(platform.playing.values.where((v) => v), hasLength(1));
      // With controls visible, a second tap pauses.
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(platform.playing.values.where((v) => v), isEmpty);
      await tester.pump(const Duration(seconds: 3));
      expect(chromeState().opacity, 1);
      await tester.tap(control('List'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('episode-playing-bars')), findsNothing);
      expect(find.byIcon(Icons.pause_rounded), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(EpisodePanel), findsNothing);
      expect(platform.playing.values.where((v) => v), isEmpty);
      await tester.tap(control('720p'));
      await tester.pumpAndSettle();
      final sheet = find.byType(PlayerPanel);
      await tester.dragFrom(
        tester.getTopLeft(sheet) + const Offset(60, 14),
        const Offset(0, 550),
      );
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(platform.playing.values.where((v) => v), isEmpty);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 1900));
      expect(chromeState().opacity, 1);
      await tester.pump(const Duration(milliseconds: 500));
      expect(chromeState().opacity, 0);
      final activeId = platform.playing.entries.singleWhere((e) => e.value).key;
      for (var cycle = 0; cycle < 2; cycle++) {
        // A short rebuffer exhausts the queue, then playback advances again.
        platform.events[activeId]!.add(
          VideoEvent(eventType: VideoEventType.bufferingUpdate, buffered: []),
        );
        platform.events[activeId]!.add(
          VideoEvent(eventType: VideoEventType.bufferingStart),
        );
        platform.events[activeId]!.add(
          VideoEvent(
            eventType: VideoEventType.isPlayingStateUpdate,
            isPlaying: false,
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(chromeState().opacity, 0);
        platform.events[activeId]!.add(
          VideoEvent(eventType: VideoEventType.bufferingEnd),
        );
        platform.events[activeId]!.add(
          VideoEvent(
            eventType: VideoEventType.isPlayingStateUpdate,
            isPlaying: true,
          ),
        );
        platform.positions[activeId] =
            platform.positions[activeId]! + const Duration(seconds: 3);
        await tester.pump(const Duration(seconds: 3));
        expect(chromeState().opacity, 0);
      }
      for (final x in [20.0, 370.0]) {
        final hold = await tester.startGesture(Offset(x, 340));
        await tester.pump(const Duration(milliseconds: 650));
        expect(platform.speeds[activeId], 2);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey('double-speed-indicator')),
              )
              .opacity,
          1,
        );
        await hold.up();
        await tester.pump(const Duration(milliseconds: 250));
        expect(platform.speeds[activeId], 1);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey('double-speed-indicator')),
              )
              .opacity,
          0,
        );
      }
      final requestsBeforeCompletion = played.length;
      final outgoing = tester
          .widget<VideoCover>(find.byType(VideoCover).first)
          .controller;
      platform.complete(activeId);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      // Both textures stay mounted while the page transition crosses its midpoint.
      expect(
        find.byWidgetPredicate(
          (w) => w is VideoCover && identical(w.controller, outgoing),
        ),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Episodes 02'), findsOneWidget);
      expect(played.length, requestsBeforeCompletion);
      expect(platform.playing.values.where((v) => v), hasLength(1));
      // Returning once to a completed episode restarts it, without bouncing ahead.
      await tester.drag(find.byType(PageView), const Offset(0, 650));
      await tester.pumpAndSettle();
      expect(find.text('Episodes 01'), findsOneWidget);
      expect(platform.positions[activeId], Duration.zero);
      expect(platform.playing[activeId], true);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Episodes 01'), findsOneWidget);
      expect(played.length, requestsBeforeCompletion);
      tester.binding.handleMemoryPressure();
      final dynamic playerState = tester.state(find.byType(LivePlayer));
      expect(playerState.memoryConstrained, isTrue);
      expect(playerState.cachedEpisodes.length, 1);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(platform.events, hasLength(1));
      expect(platform.playing.values.where((v) => v), hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      account.dispose();
      api.dispose();
    },
  );
}
