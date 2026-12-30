import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/data.dart';
import 'package:reelmax/src/design.dart';
import 'package:reelmax/src/live_catalog.dart';
import 'package:reelmax/src/live_player.dart';
import 'api_test.dart' show MemorySessionStorage, playbackRedirect, response;
import 'live_player_test.dart' show NetworkVideo;

class _DelayedVideo extends NetworkVideo {
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events[playerId]!.stream;
}

class _BrokenVariant extends NetworkVideo {
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    if (sources[playerId]!.uri!.endsWith('/720p.m3u8')) {
      return Stream.error(
        PlatformException(code: 'VideoError', message: 'Source error'),
      );
    }
    return super.videoEventsFor(playerId);
  }
}

void main() {
  setUp(() {
    // The legacy player has no native video track channel.
    for (var id = 0; id < 8; id++) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('reelmax/video_quality/$id'),
            (_) async => null,
          );
    }
  });

  Future<void> mount(
    WidgetTester tester,
    AccountStore account, {
    bool settle = true,
    int? dramaId,
  }) async {
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: LivePlayer(
            initialDramaId: dramaId,
            skit: const DramaInfo(
              serverId: 1,
              title: 'Test',
              image: 'battle-of-two-cities.png',
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> cleanUp(
    WidgetTester tester,
    AccountStore account,
    SkitApi api,
  ) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    account.dispose();
    api.dispose();
  }

  for (final paid in [false, true]) {
    testWidgets(
      'known ID resolves concurrently but waits for access (paid=$paid)',
      (tester) async {
        final platform = NetworkVideo();
        VideoPlayerPlatform.instance = platform;
        final list = Completer<http.Response>();
        var plays = 0;
        final api = SkitApi(
          storage: MemorySessionStorage(),
          client: MockClient((r) async {
            if (r.url.path.endsWith('/dramaList')) return list.future;
            if (r.url.path.endsWith('/skit/media/play')) {
              plays++;
              expect(r.url.queryParameters['dramaId'], '625');
              return playbackRedirect('https://cdn/625.m3u8');
            }
            if (r.url.host == 'cdn') return http.Response('#EXTM3U', 200);
            return response({});
          }),
        );
        final account = AccountStore(api: api);
        await mount(tester, account, settle: false, dramaId: 625);
        await tester.pump();
        expect(plays, 1);
        expect(platform.sources, isEmpty);
        expect(
          tester.widget<Art>(find.byType(Art)).name,
          'battle-of-two-cities.png',
        );
        list.complete(
          response([
            {'id': 625, 'needPay': paid ? 1 : 0, 'isUnlocked': 0},
          ]),
        );
        await tester.pumpAndSettle();
        expect(platform.sources, hasLength(paid ? 0 : 1));
        expect(plays, 1);
        await cleanUp(tester, account, api);
      },
    );
  }

  for (final scenario in [
    'free',
    'preview',
    'blocked preview',
    'restricted',
    'third redirect pending',
  ]) {
    testWidgets('detail hands off authorized episodes ($scenario)', (
      tester,
    ) async {
      final restricted =
          scenario == 'restricted' || scenario == 'blocked preview';
      final expectedPlays = restricted
          ? 0
          : scenario == 'preview'
          ? 2
          : 3;
      final pending = scenario == 'third redirect pending'
          ? Completer<http.Response>()
          : null;
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      const episode = {
        'id': 10,
        'skitId': 1,
        'status': 1,
        'isLogin': 0,
        'needPay': 0,
        'isUnlocked': 1,
      };
      var lists = 0, plays = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/skit/detail')) {
            return response({
              'dramas': [episode],
            });
          }
          if (request.url.path.endsWith('/dramaList')) {
            lists++;
            return response([
              {...episode, if (restricted) 'isLogin': 1},
              {...episode, 'id': 11},
              {...episode, 'id': 12},
              {...episode, 'id': 13, 'needPay': 1, 'isUnlocked': 0},
            ]);
          }
          if (request.url.path.endsWith('/skit/media/play')) {
            plays++;
            final id = request.url.queryParameters['dramaId'];
            if (id == '12' && pending != null) return pending.future;
            return playbackRedirect('https://cdn/$id.m3u8');
          }
          if (request.url.host == 'cdn') return http.Response('#EXTM3U', 200);
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      final font = FontLoader('Commissioner')
        ..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf'));
      await font.load();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: LiveDetail(
              preview: scenario.contains('preview')
                  ? PreviewSource(
                      1,
                      10,
                      Uri.parse('https://cdn/10.m3u8'),
                      api.catalogIdentity('skit/dramaList'),
                    )
                  : null,
              drama: const DramaInfo(
                serverId: 1,
                title: 'Test',
                image: 'battle-of-two-cities.png',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(lists, 1);
      expect(plays, expectedPlays);
      expect(
        platform.sources,
        hasLength(
          restricted
              ? 0
              : pending == null
              ? 3
              : 2,
        ),
      );
      if (!restricted && pending == null) {
        expect(platform.sources[2]!.httpHeaders['X-ReelMax-Preload'], '3');
      }
      expect(platform.playing.values, isNot(contains(true)));
      if (!restricted) {
        final tile = find.byKey(const ValueKey('detail-episode-0'));
        await tester.drag(
          find.byKey(const ValueKey('detail-scroll')),
          const Offset(0, -500),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(find.byType(LivePlayer), findsOneWidget);
        expect(plays, expectedPlays);
        expect(lists, 1);
        expect(platform.playing[0], isTrue);
        await tester.drag(find.byType(PageView), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(platform.playing[1], isTrue);
        expect(plays, expectedPlays);
        if (pending != null) {
          pending.complete(playbackRedirect('https://cdn/12.m3u8'));
          await tester.pumpAndSettle();
        }
        expect(platform.sources, hasLength(3));
        await tester.drag(find.byType(PageView), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(platform.playing[2], isTrue);
        expect(plays, expectedPlays);
        expect(platform.sources, hasLength(3));
      }
      await cleanUp(tester, account, api);
    });
  }

  testWidgets(
    'recent free history overlaps authorization but never grants access',
    (tester) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final requests = <Uri>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          requests.add(request.url);
          return playbackRedirect('https://cdn/60.m3u8');
        }),
      );
      final list = Completer<List<Json>>();
      final first = FirstEpisode(
        api,
        1,
        60,
        list.future,
        initialPosition: const Duration(seconds: 12),
        allowEarlyAuthorization: true,
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(requests.single.path, endsWith('/skit/media/play'));
      expect(requests.single.queryParameters['dramaId'], '60');
      expect(platform.sources, isEmpty);
      list.complete([
        {'id': 60, 'skitId': 1, 'status': 1, 'isLogin': 0, 'needPay': 1},
      ]);
      await first.ready;
      expect(await first.take(), isNull);
      expect(platform.sources, isEmpty);
      first.dispose();
      api.client.close();
    },
  );

  for (final status in ['free', 'locked', 'removed', 'session changed']) {
    test('resume handoff waits for revalidation when $status', () async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final api = SkitApi(storage: MemorySessionStorage());
      final rows = Completer<List<Json>>();
      const episode = {
        'skitId': 1,
        'id': 60,
        'status': 1,
        'needPay': 0,
        'isLogin': 0,
      };
      final first = FirstEpisode(
        api,
        1,
        60,
        rows.future,
        allowEarlyAuthorization: true,
        initialPosition: const Duration(seconds: 12),
        preview: PreviewSource(
          1,
          60,
          Uri.parse('https://cdn/60.m3u8'),
          api.catalogIdentity('skit/dramaList'),
          resume: (scope: 'guest', episode: episode),
        ),
      );
      var taken = false;
      final pending = first.take().whenComplete(() => taken = true);
      await Future<void>.delayed(Duration.zero);
      expect(platform.positions.values.single, const Duration(seconds: 12));
      expect(taken, isFalse);
      if (status == 'session changed') api.token = 'another-session';
      rows.complete([
        if (status != 'removed')
          {...episode, if (status == 'locked') 'needPay': 1},
      ]);
      final controller = await pending;
      expect(controller != null, status == 'free');
      expect(platform.playing.values, isNot(contains(true)));
      await controller?.dispose();
      first.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(platform.events, isEmpty);
      api.dispose();
    });
  }

  for (final status in ['available', 'locked', 'removed']) {
    testWidgets('detail resumes by episode ID when episode 6 is $status', (
      tester,
    ) async {
      final font = FontLoader('Commissioner')
        ..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf'));
      await font.load();
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final storage = MemorySessionStorage();
      storage.values['watch-history:guest'] = jsonEncode([
        {'skitId': 2, 'dramaId': 99, 'positionMs': 4000},
        {'skitId': 1, 'dramaId': 60, 'positionMs': 12000},
      ]);
      final episodes = [
        for (var i = 1; i <= 7; i++)
          {'id': i * 10, 'skitId': 1, 'status': 1, 'isLogin': 0, 'needPay': 0},
      ];
      final played = <String>[];
      var guessRequests = 0;
      final api = SkitApi(
        storage: storage,
        client: MockClient((request) async {
          final uri = request.url;
          if (uri.path.endsWith('/skit/v2/guessLike')) {
            guessRequests++;
            return response([]);
          }
          if (uri.path.endsWith('/skit/detail')) {
            return response({'dramas': episodes});
          }
          if (uri.path.endsWith('/dramaList')) {
            return response([
              for (final row in episodes)
                if (row['id'] != 60)
                  row
                else if (status != 'removed')
                  {...row, if (status == 'locked') 'needPay': 1},
            ]);
          }
          if (uri.path.endsWith('/skit/media/play')) {
            final id = uri.queryParameters['dramaId']!;
            played.add(id);
            return playbackRedirect('https://cdn/$id.m3u8');
          }
          if (uri.host == 'cdn') return http.Response('#EXTM3U', 200);
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: LiveDetail(
              preview: PreviewSource(
                1,
                10,
                Uri.parse('https://cdn/10.m3u8'),
                api.catalogIdentity('skit/dramaList'),
              ),
              drama: const DramaInfo(
                serverId: 1,
                title: 'Test',
                image: 'battle-of-two-cities.png',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      int active() => platform.playing.entries.singleWhere((e) => e.value).key;
      if (status != 'available') {
        expect(played, isEmpty);
        await tester.tap(find.text('Watch Trailer'));
        await tester.pumpAndSettle();
        if (status == 'locked') {
          expect(find.text('Episodes 06'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('episode-unlock-card')),
            findsOneWidget,
          );
          expect(platform.sources, isEmpty);
        } else {
          expect(find.text('Episodes 01'), findsOneWidget);
          expect(platform.sources[active()]!.uri, endsWith('/10.m3u8'));
          expect(platform.positions[active()], Duration.zero);
        }
        await cleanUp(tester, account, api);
        return;
      }
      expect(played, ['60']);
      for (final seconds in [12, 17]) {
        final prepared = platform.events.keys.single;
        expect(platform.playing[prepared], isNot(true));
        expect(platform.positions[prepared], Duration(seconds: seconds));
        await tester.tap(find.text('Watch Trailer'));
        await tester.pumpAndSettle();
        expect(active(), prepared);
        expect(find.text('Episodes 06'), findsOneWidget);
        expect(platform.sources[active()]!.uri, endsWith('/60.m3u8'));
        expect(
          platform.sources[active()]!.httpHeaders['X-ReelMax-Start-Ms'],
          '${seconds * 1000}',
        );
        expect(platform.seeks, isEmpty);
        expect(platform.positions[active()], Duration(seconds: seconds));
        platform.positions[active()] = const Duration(seconds: 17);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        expect(platform.events, isNot(contains(prepared)));
        expect(guessRequests, 1);
        final saved = account.watchHistory.rows('guest').first;
        expect(saved['dramaId'], 60);
        expect(saved['wasFree'], isTrue);
        // Healthy playback can also prefetch neighbouring episodes.
        expect(
          played.where((id) => id == '60'),
          hasLength(seconds == 12 ? 2 : 3),
        );
      }
      final tile = find.byKey(const ValueKey('detail-episode-0'));
      await tester.drag(
        find.byKey(const ValueKey('detail-scroll')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      final unusedResume = platform.events.keys.single;
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(seconds: 1));
      expect(platform.events.keys, isNot(contains(unusedResume)));
      expect(find.text('Episodes 01'), findsOneWidget);
      expect(platform.positions[active()], Duration.zero);
      await cleanUp(tester, account, api);
    });
  }

  testWidgets('an expired detail reservation releases its paused decoder', (
    tester,
  ) async {
    final platform = NetworkVideo();
    VideoPlayerPlatform.instance = platform;
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/dramaList')) {
          return response([
            {'id': 10, 'skitId': 1, 'status': 1, 'isLogin': 0, 'needPay': 0},
          ]);
        }
        return playbackRedirect('https://cdn/10.m3u8');
      }),
    );
    final first = FirstEpisode(api, 1, 10, api.episodeList(1, 0));
    await tester.pump();
    expect(platform.events, hasLength(1));
    await tester.pump(const Duration(seconds: 31));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(await first.take(), isNull);
    expect(platform.events, isEmpty);
    api.dispose();
  });

  for (final code in [403, 500]) {
    testWidgets('playback error $code never falls back to a catalog URL', (
      tester,
    ) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/dramaList')) {
            return response([
              for (var id = 1; id <= 2; id++)
                {
                  'id': id,
                  'skitId': 1,
                  'status': 1,
                  'isLogin': 0,
                  'isUnlocked': 1,
                  'needPay': 0,
                  'dramaSerie': 'https://cdn/$id.m3u8',
                  'cover': 'battle-of-two-cities.png',
                },
            ]);
          }
          if (request.url.path.endsWith('/skit/media/play')) {
            return http.Response(
              '{"code":$code,"msg":"Playback unavailable"}',
              200,
            );
          }
          if (request.url.host == 'cdn') return http.Response('#EXTM3U', 200);
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account);
      expect(platform.sources, isEmpty);
      expect(find.text('Retry'), findsOneWidget);
      await cleanUp(tester, account, api);
    });
  }

  group('episode transitions', () {
    late NetworkVideo platform;
    late SkitApi api;
    late AccountStore account;
    final plays = <int>[];
    final views = <int>[];
    var hls = false;
    var episodeCount = 3;
    Completer<http.Response>? next;

    setUp(() {
      plays.clear();
      views.clear();
      hls = false;
      episodeCount = 3;
      next = null;
      platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/dramaList')) {
            return response([
              for (var i = 1; i <= episodeCount; i++)
                {'id': i, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          if (request.url.path.endsWith('/skit/media/play')) {
            final id = int.parse(request.url.queryParameters['dramaId']!);
            plays.add(id);
            if (id == 2 && next != null) return next!.future;
            if (hls) return playbackRedirect('https://cdn/$id.m3u8');
            return playbackRedirect('https://cdn/$id.mp4');
          }
          if (request.url.host == 'cdn') {
            return http.Response(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=896000\n360p.m3u8',
              200,
            );
          }
          if (request.url.path.endsWith('/viewLog/record')) {
            views.add(jsonDecode(request.body)['dramaId'] as int);
          }
          return response({});
        }),
      );
      account = AccountStore(api: api);
    });

    testWidgets('forward HLS swipes recycle the oldest slot and keep rewind', (
      tester,
    ) async {
      episodeCount = 5;
      hls = true;
      platform.initialBuffer = const Duration(seconds: 3);
      await mount(tester, account);
      for (final direction in [-1, -1, -1, 1]) {
        await tester.drag(find.byType(PageView), Offset(0, 540.0 * direction));
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(platform.events.length, lessThanOrEqualTo(3));
        expect(platform.playing.values.where((value) => value), hasLength(1));
      }
      expect(plays, [1, 2, 3, 4, 5]);
      expect(platform.playing[2], isTrue);
      await cleanUp(tester, account, api);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('only a healthy buffer can start and keep a preload', (
      tester,
    ) async {
      platform.initialBuffer = const Duration(seconds: 1);
      next = Completer<http.Response>();
      await mount(tester, account);
      expect(plays, [1]);
      Future<void> buffer(int seconds) async {
        platform.events[0]!.add(
          VideoEvent(
            eventType: VideoEventType.bufferingUpdate,
            buffered: [
              DurationRange(Duration.zero, Duration(seconds: seconds)),
            ],
          ),
        );
        await tester.pumpAndSettle();
      }

      await buffer(5);
      expect(plays, [1, 2]);
      platform.events[0]!.add(
        VideoEvent(eventType: VideoEventType.bufferingUpdate, buffered: []),
      );
      await tester.pump();
      final dynamic player = tester.state(find.byType(LivePlayer));
      expect(player.preloading.containsKey(2), isTrue);
      await buffer(1);
      next!.complete(playbackRedirect('https://cdn/stale.mp4'));
      next = null;
      await buffer(3);
      expect(platform.sources, hasLength(1));
      await buffer(5);
      expect(plays, [1, 2, 2]);
      expect(platform.sources[1]!.uri, 'https://cdn/2.mp4');
      await cleanUp(tester, account, api);
    });

    testWidgets(
      'a forward swipe uses one spare slot without recording a speculative view',
      (tester) async {
        hls = true;
        next = Completer<http.Response>();
        await mount(tester, account);
        await tester.drag(find.byType(PageView), const Offset(0, -540));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(plays, [1, 2, 3]);
        expect(platform.sources, hasLength(2));
        expect(views, [1]);
        next!.complete(playbackRedirect('https://cdn/2.m3u8'));
        await tester.pumpAndSettle();
        expect(plays, [1, 2, 3]);
        expect(platform.sources[1]!.uri, 'https://cdn/3.m3u8');
        expect(platform.playing[1], isNot(true));
        expect(views, [1, 2]);
        await cleanUp(tester, account, api);
      },
    );

    testWidgets('a forward swipe shares a cold HLS request across a reversal', (
      tester,
    ) async {
      hls = true;
      platform.initialBuffer = const Duration(seconds: 3);
      next = Completer<http.Response>();
      await mount(tester, account);
      expect(plays, [1, 2]);
      expect(platform.sources, hasLength(1));
      for (final dy in [-540.0, 540.0, -540.0]) {
        await tester.drag(find.byType(PageView), Offset(0, dy));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
      }
      expect(plays, [1, 2]);
      next!.complete(playbackRedirect('https://cdn/2.m3u8'));
      await tester.pumpAndSettle();
      expect(platform.sources, hasLength(2));
      expect(platform.playing[1], isTrue);
      await cleanUp(tester, account, api);
    });

    testWidgets(
      'the two spare HLS slots yield to cold start and stay bounded',
      (tester) async {
        hls = true;
        platform = _DelayedVideo();
        VideoPlayerPlatform.instance = platform;
        final calls = <String>[];
        final second = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('reelmax/video_quality/2'),
          (call) async {
            second.add(call.method);
            return null;
          },
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('reelmax/video_quality/1'),
          (call) async {
            calls.add(call.method);
            return null;
          },
        );
        await mount(tester, account, settle: false);
        await tester.pump();
        expect(plays, [1, 2, 3]);
        expect(platform.sources, hasLength(3));
        final scope = platform.sources[0]!.httpHeaders;
        expect(scope['X-ReelMax-Cache-Scope'], isNotEmpty);
        expect(platform.sources[1]!.httpHeaders, {
          ...scope,
          'X-ReelMax-Preload': '1',
        });
        expect(platform.sources[2]!.httpHeaders, {
          ...scope,
          'X-ReelMax-Preload': '2',
        });
        final initialized = VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 30),
          size: const Size(720, 1280),
        );
        platform.events[2]!.add(initialized);
        platform.events[1]!.add(initialized);
        await tester.pump();
        expect(calls, ['park']);
        platform.events[0]!.add(initialized);
        await tester.pump();
        expect(calls, ['park']);
        platform.events[0]!.add(
          VideoEvent(
            eventType: VideoEventType.bufferingUpdate,
            buffered: [
              DurationRange(Duration.zero, const Duration(seconds: 5)),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(calls, ['park', 'resumeTransfer']);
        expect(plays, [1, 2, 3]);
        expect(platform.sources, hasLength(3));
        expect(platform.sources[1]!.uri, 'https://cdn/2.m3u8');
        expect(platform.playing[1], isNot(true));
        expect(platform.playing[2], isNot(true));
        await tester.drag(find.byType(PageView), const Offset(0, -540));
        await tester.pumpAndSettle();
        expect(platform.playing[1], isTrue);
        expect(second, ['park']);
        final dynamic player = tester.state(find.byType(LivePlayer));
        player.didHaveMemoryPressure();
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(platform.events.keys, [1]);
        await cleanUp(tester, account, api);
      },
    );

    testWidgets(
      'late HLS neighbours yield until selected, even after a swipe',
      (tester) async {
        hls = true;
        platform = _DelayedVideo();
        VideoPlayerPlatform.instance = platform;
        final calls = <String>[];
        for (final id in [1, 2]) {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            MethodChannel('reelmax/video_quality/$id'),
            (call) async {
              if (call.method == 'park' || call.method == 'resumeTransfer') {
                calls.add('$id ${call.method}');
              }
              return null;
            },
          );
        }
        await mount(tester, account, settle: false);
        await tester.pump();
        final initialized = VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 30),
          size: const Size(720, 1280),
        );
        platform.events[0]!.add(initialized);
        await tester.pump();
        platform.events[1]!.add(initialized);
        await tester.pump();
        expect(calls, ['1 park']);
        await tester.drag(find.byType(PageView), const Offset(0, -540));
        await tester.pump(const Duration(milliseconds: 400));
        platform.events[2]!.add(initialized);
        await tester.pump();
        expect(calls, ['1 park', '1 resumeTransfer', '2 park']);
        expect(platform.playing[1], isTrue);
        await tester.drag(find.byType(PageView), const Offset(0, -540));
        await tester.pumpAndSettle();
        expect(calls.last, '2 resumeTransfer');
        expect(platform.playing[2], isTrue);
        expect(plays, [1, 2, 3]);
        await cleanUp(tester, account, api);
      },
    );

    testWidgets('a starving HLS player parks and reuses the next segment', (
      tester,
    ) async {
      hls = true;
      platform = _DelayedVideo();
      VideoPlayerPlatform.instance = platform;
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('reelmax/video_quality/1'),
        (call) async {
          calls.add(call.method);
          return null;
        },
      );
      await mount(tester, account, settle: false);
      await tester.pump();
      final initialized = VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 30),
        size: const Size(720, 1280),
      );
      platform.events[0]!.add(initialized);
      await tester.pump();
      expect(platform.sources, hasLength(3));
      platform.events[0]!.add(
        VideoEvent(eventType: VideoEventType.bufferingStart),
      );
      await tester.pump();
      expect(calls, ['park']);
      await tester.drag(find.byType(PageView), const Offset(0, -540));
      await tester.pump(const Duration(milliseconds: 400));
      expect(calls, ['park', 'resumeTransfer']);
      platform.events[1]!.add(initialized);
      platform.events[2]!.add(initialized);
      await tester.pumpAndSettle();
      expect(platform.playing[1], isTrue);
      expect(plays.where((id) => id == 2), hasLength(1));
      await tester.drag(find.byType(PageView), const Offset(0, -540));
      await tester.pumpAndSettle();
      expect(platform.playing[1], isNot(true));
      expect(platform.playing[2], isTrue);
      expect(platform.sources, hasLength(3));
      expect(plays, [1, 2, 3]);
      await cleanUp(tester, account, api);
    });

    testWidgets('slow first segment is not discarded at the URL deadline', (
      tester,
    ) async {
      platform = _DelayedVideo();
      VideoPlayerPlatform.instance = platform;
      await mount(tester, account, settle: false);
      await tester.pump();
      final initialized = VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 30),
        size: const Size(720, 1280),
      );
      platform.events[0]!
        ..add(initialized)
        ..add(
          VideoEvent(
            eventType: VideoEventType.bufferingUpdate,
            buffered: [
              DurationRange(Duration.zero, const Duration(seconds: 6)),
            ],
          ),
        );
      await tester.pumpAndSettle();
      expect(plays, [1, 2]);
      await tester.drag(find.byType(PageView), const Offset(0, -540));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 4));
      expect(plays, [1, 2]);
      platform.events[1]!.add(initialized);
      await tester.pumpAndSettle();
      expect(platform.playing[1], isTrue);
      expect(views, [1, 2]);
      await cleanUp(tester, account, api);
    });

    for (final automatic in [true, false]) {
      testWidgets(
        'a prepared episode counts once on ${automatic ? "completion" : "swipe"}',
        (tester) async {
          await mount(tester, account);
          expect(plays, [1, 2]);
          expect(views, [1]);
          if (automatic) {
            platform.complete(0);
            await tester.pump();
          } else {
            await tester.drag(find.byType(PageView), const Offset(0, -540));
          }
          await tester.pumpAndSettle();
          expect(find.text('Episodes 02'), findsOneWidget);
          expect(platform.playing[1], isTrue);
          expect(views, [1, 2]);
          await tester.tap(find.byKey(const ValueKey('live-video-gesture-1')));
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('live-video-gesture-1')));
          await tester.pumpAndSettle();
          expect(views, [1, 2]);
          expect(plays, [1, 2, 3]);
          await cleanUp(tester, account, api);
        },
      );
    }

    testWidgets('completion behind More advances only after the menu closes', (
      tester,
    ) async {
      await mount(tester, account);
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      platform.complete(0);
      await tester.pumpAndSettle();
      expect(find.text('Episodes 01'), findsOneWidget);
      await tester.tapAt(const Offset(20, 400));
      await tester.pumpAndSettle();
      expect(find.text('Episodes 02'), findsOneWidget);
      expect(platform.playing[1], isTrue);
      expect(platform.playing.values.where((p) => p), hasLength(1));
      await cleanUp(tester, account, api);
    });

    testWidgets(
      'a slow next episode opens immediately and shares its pending request',
      (tester) async {
        next = Completer<http.Response>();
        await mount(tester, account);
        platform.complete(0);
        await tester.pump(); // Deliver the platform event.
        await tester.pump(); // Start the page animation.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.text('Episodes 02'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(plays, [1, 2]);
        next!.complete(playbackRedirect('https://cdn/2.mp4'));
        await tester.pumpAndSettle();
        expect(platform.playing[1], isTrue);
        expect(plays, [1, 2, 3]);
        expect(views, [1, 2]);
        await cleanUp(tester, account, api);
      },
    );

    testWidgets(
      'a slow preload is replaced once and its late response is ignored',
      (tester) async {
        final slow = next = Completer<http.Response>();
        await mount(tester, account);
        await tester.drag(find.byType(PageView), const Offset(0, -540));
        await tester.pump(const Duration(milliseconds: 600));
        next = null;
        await tester.pump(const Duration(seconds: 4));
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.text('Retry'), findsNothing);
        slow.complete(playbackRedirect('https://cdn/stale.mp4'));
        await tester.pumpAndSettle();
        expect(plays, [1, 2, 2, 3]);
        expect(views, [1, 2]);
        expect(platform.sources[1]!.uri, 'https://cdn/2.mp4');
        expect(platform.playing[1], isTrue);
        await cleanUp(tester, account, api);
      },
    );

    testWidgets(
      'a buffered stall rebuilds only the stuck decoder at its position',
      (tester) async {
        await mount(tester, account);
        platform.positions[0] = const Duration(seconds: 7);
        await tester.pump(const Duration(milliseconds: 250));
        platform.events[0]!
          ..add(
            VideoEvent(
              eventType: VideoEventType.bufferingUpdate,
              buffered: [
                DurationRange(Duration.zero, const Duration(seconds: 15)),
              ],
            ),
          )
          ..add(VideoEvent(eventType: VideoEventType.bufferingStart));
        await tester.pump();
        await tester.pump(const Duration(seconds: 4));
        expect(platform.positions[0], const Duration(milliseconds: 7001));
        await tester.pump(const Duration(seconds: 4));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(platform.playing[2], isTrue);
        expect(platform.positions[2], const Duration(milliseconds: 7001));
        expect(platform.events.keys, [1, 2]);
        // A separate stall after sustained playback gets its own recovery.
        for (var second = 8; second <= 17; second++) {
          platform.positions[2] = Duration(seconds: second);
          await tester.pump(const Duration(seconds: 1));
        }
        platform.events[2]!
          ..add(
            VideoEvent(
              eventType: VideoEventType.bufferingUpdate,
              buffered: [
                DurationRange(Duration.zero, const Duration(seconds: 25)),
              ],
            ),
          )
          ..add(VideoEvent(eventType: VideoEventType.bufferingStart));
        await tester.pump();
        await tester.pump(const Duration(seconds: 10));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(platform.playing[3], isTrue);
        expect(platform.positions[3], const Duration(milliseconds: 17001));
        expect(find.text('Retry'), findsNothing);
        expect(plays, [1, 2]);
        expect(views, [1]);
        await cleanUp(tester, account, api);
      },
    );

    for (final delay in [30, 300]) {
      testWidgets(
        'swiping back ${delay}ms into auto-advance keeps the original episode playing',
        (tester) async {
          next = Completer<http.Response>();
          await mount(tester, account);
          platform.complete(0);
          await tester.pump();
          await tester.pump();
          await tester.pump(Duration(milliseconds: delay));
          await tester.pump();
          if (delay == 300) expect(find.text('Episodes 02'), findsOneWidget);
          await tester.drag(find.byType(PageView), const Offset(0, 540));
          await tester.pumpAndSettle();
          next!.complete(playbackRedirect('https://cdn/2.mp4'));
          await tester.pumpAndSettle();
          expect(find.text('Episodes 01'), findsOneWidget);
          expect(platform.playing[0], isTrue);
          expect(platform.playing.values.where((p) => p), hasLength(1));
          expect(plays, [1, 2]);
          expect(views, [1]);
          await cleanUp(tester, account, api);
        },
      );
    }
  });

  testWidgets(
    'initial source error refreshes the URL once and counts only successful playback',
    (tester) async {
      final platform = _DelayedVideo();
      VideoPlayerPlatform.instance = platform;
      var plays = 0, views = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/dramaList')) {
            return response([
              {'id': 1, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          if (request.url.path.endsWith('/skit/media/play')) {
            return playbackRedirect('https://cdn/${++plays}.mp4');
          }
          if (request.url.path.endsWith('/viewLog/record')) views++;
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account, settle: false);
      await tester.pump();
      final failure = PlatformException(
        code: 'VideoError',
        message: 'Source error',
      );
      platform.events[0]!.addError(failure);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(plays, 2);
      expect(views, 0);
      expect(platform.sources[1]?.uri, 'https://cdn/2.mp4');
      platform.events[1]!.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 30),
          size: const Size(720, 1280),
        ),
      );
      await tester.pumpAndSettle();
      expect(platform.playing[1], isTrue);
      expect(views, 1);
      platform.events[1]!.addError(failure);
      await tester.pumpAndSettle();
      expect(plays, 2);
      expect(find.text('Retry'), findsOneWidget);
      await cleanUp(tester, account, api);
    },
  );

  testWidgets(
    'rapid cold switches release unfinished decoders before their timeout',
    (tester) async {
      final platform = _DelayedVideo();
      VideoPlayerPlatform.instance = platform;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/dramaList')) {
            return response([
              for (var id = 1; id <= 3; id++)
                {'id': id, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          return playbackRedirect('https://cdn/video.mp4');
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account, settle: false);
      await tester.pump();
      final dynamic player = tester.state(find.byType(LivePlayer));
      player.didHaveMemoryPressure();
      for (final page in [1, 2]) {
        player.pages.jumpToPage(page);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(platform.events.keys, [page]);
      }
      platform.events[2]!.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 30),
          size: const Size(720, 1280),
        ),
      );
      await tester.pumpAndSettle();
      expect(platform.playing[2], isTrue);
      expect(player.activeEpisodeId, 3);
      await cleanUp(tester, account, api);
    },
  );

  testWidgets(
    'missing initialization event releases the decoder and allows retry',
    (tester) async {
      final platform = _DelayedVideo();
      VideoPlayerPlatform.instance = platform;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/dramaList')) {
            return response([
              {'id': 1, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          return playbackRedirect('https://cdn/1.mp4');
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account, settle: false);
      await tester.pump();
      expect(platform.events, hasLength(1));
      await tester.pump(const Duration(seconds: 17));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(platform.events, isEmpty);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('TimeoutException'), findsNothing);
      await cleanUp(tester, account, api);
    },
  );

  testWidgets(
    'a source failure renews playback once at the last position without counting another view',
    (tester) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      var plays = 0, views = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/dramaList')) {
            return response([
              {'id': 1, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          if (request.url.path.endsWith('/skit/media/play')) {
            return playbackRedirect('https://cdn/${++plays}.mp4');
          }
          if (request.url.path.endsWith('/viewLog/record')) views++;
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account);
      platform.positions[0] = const Duration(seconds: 12);
      await tester.pump(const Duration(milliseconds: 200));
      final failure = PlatformException(
        code: 'VideoError',
        message: 'Source error',
      );
      platform.events[0]!.addError(failure);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(platform.sources[1]!.uri, 'https://cdn/2.mp4');
      expect(platform.positions[1], const Duration(seconds: 12));
      expect(platform.playing[1], isTrue);
      platform.events[1]!.addError(failure);
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(plays, 2);
      expect(views, 1);
      await cleanUp(tester, account, api);
    },
  );

  testWidgets(
    'a long empty buffer retries the same stream once, without extra views or unlocks',
    (tester) async {
      final platform = NetworkVideo()..initialBuffer = Duration.zero;
      VideoPlayerPlatform.instance = platform;
      final requests = <String>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          requests.add(request.url.path);
          if (request.url.path.endsWith('/dramaList')) {
            return response([
              {'id': 1, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          if (request.url.path.endsWith('/skit/media/play')) {
            return playbackRedirect('https://cdn/1.mp4');
          }
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account);
      final initialRequests = List.of(requests);
      platform.positions[0] = const Duration(seconds: 9);
      await tester.pump(const Duration(milliseconds: 200));
      platform.events[0]!.add(
        VideoEvent(eventType: VideoEventType.bufferingStart),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('live-video-gesture-0')));
      await tester.pump(const Duration(seconds: 22));
      expect(platform.playing[0], isFalse);
      expect(platform.sources, hasLength(1));
      await tester.tap(find.byKey(const ValueKey('live-video-gesture-0')));
      for (var i = 1; i <= 6; i++) {
        platform.events[0]!.add(
          VideoEvent(
            eventType: VideoEventType.bufferingUpdate,
            buffered: [
              DurationRange(
                Duration.zero,
                Duration(milliseconds: 9000 + i * 100),
              ),
            ],
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(platform.sources, hasLength(1));
      expect(platform.positions[0], const Duration(seconds: 9));
      await tester.pump(const Duration(seconds: 4));
      expect(platform.sources, hasLength(1));
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(platform.sources, hasLength(2));
      expect(platform.sources[1]!.uri, platform.sources[0]!.uri);
      expect(platform.positions[1], const Duration(seconds: 9));
      expect(platform.playing[1], isTrue);
      platform.events[1]!.add(
        VideoEvent(eventType: VideoEventType.bufferingStart),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 40));
      expect(platform.sources, hasLength(2));
      expect(find.text('Retry'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(platform.playing[2], isTrue);
      expect(platform.positions[2], const Duration(seconds: 9));
      expect(requests, initialRequests);
      await cleanUp(tester, account, api);
    },
  );

  for (final extension in ['mp4', 'm3u8']) {
    testWidgets(
      '$extension quality lookup never downloads MP4 or repeats cached HLS',
      (tester) async {
        final platform = NetworkVideo();
        VideoPlayerPlatform.instance = platform;
        final mediaReads = <String>[];
        final api = SkitApi(
          baseUrl: 'http://server/skit-planet/',
          storage: MemorySessionStorage(),
          client: MockClient((request) async {
            if (request.url.path.endsWith('/dramaList')) {
              return response([
                for (var id = 1; id <= 2; id++)
                  {'id': id, 'cover': 'battle-of-two-cities.png'},
              ]);
            }
            if (request.url.path.endsWith('/skit/media/play')) {
              final id = request.url.queryParameters['dramaId']!;
              return playbackRedirect('https://cdn/$id.$extension');
            }
            if (request.url.host == 'cdn') {
              mediaReads.add(request.url.path);
              return http.Response('#EXTM3U\n#EXT-X-TARGETDURATION:4', 200);
            }
            return response({});
          }),
        );
        final account = AccountStore(api: api);
        await mount(tester, account);
        await tester.drag(find.byType(PageView), const Offset(0, -650));
        await tester.pumpAndSettle();
        expect(find.text('Episodes 02'), findsOneWidget);
        await tester.drag(find.byType(PageView), const Offset(0, 650));
        await tester.pumpAndSettle();
        expect(find.text('Episodes 01'), findsOneWidget);
        expect(
          mediaReads,
          extension == 'mp4' ? isEmpty : ['/1.m3u8', '/2.m3u8'],
        );
        expect(platform.sources, hasLength(2));
        expect(
          platform.playing.values.where((playing) => playing),
          hasLength(1),
        );
        await cleanUp(tester, account, api);
      },
    );
  }

  testWidgets('background releases neighbours and resumes the current decoder', (
    tester,
  ) async {
    final platform = NetworkVideo()
      ..initialBuffer = const Duration(seconds: 10);
    VideoPlayerPlatform.instance = platform;
    final played = <int>[];
    final api = SkitApi(
      baseUrl: 'http://server/skit-planet/',
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/dramaList')) {
          return response([
            for (var id = 1; id <= 3; id++)
              {'id': id, 'cover': 'battle-of-two-cities.png'},
          ]);
        }
        if (request.url.path.endsWith('/skit/media/play')) {
          final id = int.parse(request.url.queryParameters['dramaId']!);
          played.add(id);
          return playbackRedirect('https://cdn/$id.mp4');
        }
        return response({});
      }),
    );
    final account = AccountStore(api: api);
    await mount(tester, account);
    platform.positions[0] = const Duration(seconds: 9);
    await tester.pump(const Duration(milliseconds: 600));
    expect(platform.events, hasLength(2));
    // A transient interruption, such as the notification shade, retains cache.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(platform.events, hasLength(2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    final dynamic player = tester.state(find.byType(LivePlayer));
    expect(player.cachedEpisodes.length, 1);
    // VideoPlayerController waits for subscription cancellation before calling
    // the fake platform's dispose. Flush that real async completion as well as
    // widget frames (the seek-bar disposal test uses the same lifecycle).
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(platform.events.keys, [0]);
    expect(platform.playing.values.where((playing) => playing), isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(platform.events, hasLength(1));
    platform.events[0]!.add(
      VideoEvent(
        eventType: VideoEventType.bufferingUpdate,
        buffered: [DurationRange(Duration.zero, const Duration(seconds: 15))],
      ),
    );
    await tester.pumpAndSettle();
    expect(platform.events, hasLength(2));
    expect(platform.playing[0], isTrue);
    expect(platform.positions[0], const Duration(seconds: 9));
    expect(played, [1, 2, 2]);
    await cleanUp(tester, account, api);
  });

  testWidgets(
    'a pre-background preload cannot allocate a decoder after resume',
    (tester) async {
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final pending = Completer<http.Response>();
      var neighbourRequests = 0;
      final api = SkitApi(
        baseUrl: 'http://server/skit-planet/',
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/dramaList')) {
            return response([
              for (var id = 1; id <= 2; id++)
                {'id': id, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          if (request.url.path.endsWith('/skit/media/play')) {
            final id = int.parse(request.url.queryParameters['dramaId']!);
            if (id == 2 && ++neighbourRequests == 1) return pending.future;
            return playbackRedirect('https://cdn/$id.mp4');
          }
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account);
      expect(platform.sources, hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      pending.complete(playbackRedirect('https://cdn/stale.mp4'));
      await tester.pumpAndSettle();
      expect(neighbourRequests, 2);
      expect(platform.sources.values.map((source) => source.uri), [
        'https://cdn/1.mp4',
        'https://cdn/2.mp4',
      ]);
      await cleanUp(tester, account, api);
    },
  );

  testWidgets(
    'Android keeps the decoder and applies the chosen quality across episodes',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final platform = NetworkVideo();
      VideoPlayerPlatform.instance = platform;
      final choices = <int, String?>{};
      final parked = <int>[];
      var rejectSelection = false;
      final messenger = tester.binding.defaultBinaryMessenger;
      for (var id = 0; id < 8; id++) {
        final channel = MethodChannel('reelmax/video_quality/$id');
        messenger.setMockMethodCallHandler(channel, (call) async {
          final url = Uri.parse(platform.sources[id]!.uri!);
          final episode = int.parse(url.pathSegments.first);
          if (call.method == 'park') {
            parked.add(episode);
            return null;
          }
          if (call.method == 'variants') {
            return {
              for (final size in [1080, if (episode != 3) 720, 360, 480])
                url.resolve('${size}p.m3u8').toString(): -1,
            };
          }
          if (call.arguments != null) {
            if (rejectSelection && episode == 1) return false;
            expect(call.method, episode == 2 ? 'preselect' : 'select');
          }
          choices[episode] = call.arguments as String?;
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          final uri = request.url;
          if (uri.path.endsWith('/dramaList')) {
            return response([
              for (var i = 1; i <= 4; i++)
                {'id': i, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          if (uri.path.endsWith('/skit/media/play')) {
            return playbackRedirect(
              'https://cdn/${uri.queryParameters['dramaId']}/master.m3u8',
            );
          }
          expect(uri.host, isNot('cdn'));
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account);
      Finder control(String label) =>
          find.byWidgetPredicate((w) => w is CircleControl && w.label == label);
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> episode(int n) async {
        await tester.tap(control('List'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.byKey(ValueKey('episode-option-$n')));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
      }

      platform.positions[0] = const Duration(seconds: 7);
      await tester.pump(const Duration(milliseconds: 600));
      await tap(control('Auto'));
      expect(platform.playing[0], true);
      final options = tester
          .widgetList<Pressable>(
            find.byWidgetPredicate(
              (w) =>
                  w is Pressable && (w.label?.startsWith('Select ') ?? false),
            ),
          )
          .map((w) => w.label);
      expect(options, [
        'Select Auto',
        'Select 360p',
        'Select 480p',
        'Select 720p',
        'Select 1080p',
      ]);
      await tap(find.byKey(const ValueKey('quality-option-720p')));
      expect(platform.sources, hasLength(2));
      expect(platform.playing[0], true);
      expect(platform.positions[0], const Duration(seconds: 7));
      expect(choices[1], 'https://cdn/1/720p.m3u8');
      expect(choices[2], 'https://cdn/2/720p.m3u8');
      expect(control('720p'), findsOneWidget);
      rejectSelection = true;
      await tap(control('720p'));
      await tap(find.byKey(const ValueKey('quality-option-480p')));
      expect(control('Auto'), findsOneWidget);
      expect(choices[1], isNull);
      expect(platform.playing[0], true);
      await tap(control('Auto'));
      await tap(find.byKey(const ValueKey('quality-option-720p')));
      expect(control('Auto'), findsOneWidget);
      rejectSelection = false;
      await episode(2);
      expect(parked, contains(1));
      expect(control('720p'), findsOneWidget);
      await episode(3);
      expect(control('Auto'), findsOneWidget);
      expect(choices[3], isNull);
      await episode(4);
      final fourth = platform.sources.values.firstWhere(
        (source) => source.uri == 'https://cdn/4/master.m3u8',
      );
      expect(fourth.httpHeaders['X-ReelMax-Initial-Quality'], '720');
      expect(choices[4], 'https://cdn/4/720p.m3u8');
      expect(control('720p'), findsOneWidget);
      await tap(control('720p'));
      await tap(find.byKey(const ValueKey('quality-option-Auto')));
      expect(choices[4], isNull);
      expect(control('Auto'), findsOneWidget);
      await episode(2);
      expect(control('Auto'), findsOneWidget);
      await cleanUp(tester, account, api);
    },
  );

  testWidgets(
    'failed variant restores the master without losing the preference',
    (tester) async {
      final platform = _BrokenVariant();
      VideoPlayerPlatform.instance = platform;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.url.path.endsWith('/dramaList')) {
            return response([
              {'id': 1, 'cover': 'battle-of-two-cities.png'},
            ]);
          }
          if (r.url.path.endsWith('/skit/media/play')) {
            return playbackRedirect('https://cdn/master.m3u8');
          }
          if (r.url.host == 'cdn') {
            return http.Response(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=1280x720\n720p.m3u8\n',
              200,
            );
          }
          return response({});
        }),
      );
      final account = AccountStore(api: api);
      await mount(tester, account);
      final dynamic player = tester.state(find.byType(LivePlayer));
      platform.positions[0] = const Duration(seconds: 4);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.byWidgetPredicate((w) => w is CircleControl && w.label == 'Auto'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quality-option-720p')));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
      await tester.pumpAndSettle();
      expect(player.quality, 'Auto');
      expect(player.preferredQuality, '720p');
      expect(platform.sources[2]?.uri, 'https://cdn/master.m3u8');
      expect(platform.positions[2], const Duration(seconds: 4));
      expect(platform.playing[2], isTrue);
      await cleanUp(tester, account, api);
    },
  );

  testWidgets('failed quality lookup retries and updates an already open panel', (
    tester,
  ) async {
    final platform = NetworkVideo();
    VideoPlayerPlatform.instance = platform;
    final retry = Completer<http.Response>();
    var lookups = 0;
    final api = SkitApi(
      baseUrl: 'http://server/skit-planet/',
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/dramaList')) {
          return response([
            {'id': 1, 'cover': 'battle-of-two-cities.png'},
          ]);
        }
        if (request.url.path.endsWith('/skit/media/play')) {
          return playbackRedirect('https://cdn/master.m3u8');
        }
        if (request.url.host == 'cdn') {
          if (++lookups == 1) return http.Response('Unavailable', 503);
          return retry.future;
        }
        return response({});
      }),
    );
    final account = AccountStore(api: api);
    await mount(tester, account);
    // Complete cancellation of the failed streamed response before retrying.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.tap(
      find.byWidgetPredicate((w) => w is CircleControl && w.label == 'Auto'),
    );
    await tester.pumpAndSettle();
    expect(lookups, 2);
    final option = find.byKey(const ValueKey('quality-option-720p'));
    expect(option, findsNothing);
    retry.complete(
      http.Response(
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=1280x720\n720p.m3u8\n',
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Pressable>(option).onTap, isNotNull);
    await tester.tap(option);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(platform.sources[1]?.uri, 'https://cdn/720p.m3u8');
    expect(lookups, 2);
    await cleanUp(tester, account, api);
  });
}
