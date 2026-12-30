import 'dart:async';
import 'package:reelmax/src/api.dart' show ApiException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelmax/src/data.dart';
import 'package:reelmax/src/design.dart' show Art;
import 'package:reelmax/src/home.dart';
import 'package:reelmax/src/home_video_pool.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Initialization is controlled independently of widget frames, as on a device.
class _ControlledVideoPlatform extends VideoPlayerPlatform {
  _ControlledVideoPlatform({
    this.automatic = true,
    this.failFirstCreate = false,
  });

  final bool automatic, failFirstCreate;
  final sources = <int, DataSource>{};
  final events = <int, StreamController<VideoEvent>>{};
  final playing = <int, bool>{};
  final positions = <int, Duration>{};
  final attempts = <String>[];
  int _nextId = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final source = options.dataSource;
    attempts.add(source.uri ?? source.asset!);
    if (failFirstCreate && attempts.length == 1) {
      throw PlatformException(code: 'temporary-native-create-failure');
    }
    final id = _nextId++;
    sources[id] = source;
    events[id] = StreamController<VideoEvent>();
    positions[id] = Duration.zero;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    if (automatic) scheduleMicrotask(() => initialize(playerId));
    return events[playerId]!.stream;
  }

  void initialize(int id) => events[id]?.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 30),
      size: const Size(1080, 1920),
    ),
  );

  @override
  Future<void> dispose(int playerId) async {
    unawaited(events.remove(playerId)?.close());
    playing[playerId] = false;
  }

  @override
  Future<void> play(int playerId) async {
    playing[playerId] = true;
  }

  @override
  Future<void> pause(int playerId) async {
    playing[playerId] = false;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => positions[playerId]!;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Colors.black);
}

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

void main() {
  test('preview stagger follows the video frame period', () {
    for (final entry in {
      41667: 20834,
      40000: 20000,
      33333: 16667,
      16667: 8334,
      0: 16667,
    }.entries) {
      expect(previewOffsetUs(entry.key, 0), entry.value);
    }
    expect(previewOffsetUs(40000, 21000), 39000);
  });
  testWidgets('denied previews do not retry automatically', (tester) async {
    final pool = HomeVideoPool();
    var requests = 0, prompts = 0;
    pool.onLoginRequired = () => prompts++;
    pool.resolveSource = (s, c) async {
      requests++;
      throw ApiException('Denied', code: s == 'a' ? 401 : 403);
    };
    pool.configure(['a', 'b'], {'a', 'b'});
    await _flush(tester);
    await tester.pump(const Duration(seconds: 10));
    expect(requests, 2);
    expect(prompts, 1);
    pool.dispose();
  });

  const first = 'https://example.test/first.mp4';
  const second = 'https://example.test/second.mp4';
  for (final period in [40000, 16667]) {
    testWidgets('only Next adjusts after sustained overlap ($period us)', (
      tester,
    ) async {
      final platform = _ControlledVideoPlatform();
      VideoPlayerPlatform.instance = platform;
      final pool = HomeVideoPool();
      final messenger = tester.binding.defaultBinaryMessenger;
      for (final i in [0, 1]) {
        final channel = MethodChannel('reelmax/video_quality/$i');
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => [i == 0 ? 40000 : period, 1000000],
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      pool.resolveSource = (source, _) async => Uri.parse(source);
      pool.configure([first, second], {first, second});
      await _flush(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(platform.playing[1], true);
      await tester.pump(const Duration(seconds: 3));
      expect(platform.playing[0], true);
      expect(platform.playing[1], period != 40000);
      await tester.pump(const Duration(milliseconds: 22));
      expect(platform.playing[1], true);
      pool.dispose();
      await _flush(tester);
    });
  }

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('live Android previews stagger playback and cancel on exit', (
    tester,
  ) async {
    final platform = _ControlledVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    final pool = HomeVideoPool()
      ..resolveSource = (source, _) async => Uri.parse(source);
    pool.configure([first, second], {first, second});
    await _flush(tester);
    expect(platform.sources[0]!.httpHeaders['X-ReelMax-Muted-Preview'], '1');
    expect(pool.controllerFor(first)!.value.isPlaying, isTrue);
    expect(pool.controllerFor(second)!.value.isPlaying, isFalse);
    await tester.pump(const Duration(milliseconds: 60));
    expect(pool.controllerFor(second)!.value.isPlaying, isTrue);
    pool.configure([], {}, releaseDelay: const Duration(milliseconds: 300));
    await _flush(tester);
    pool.configure([first, second], {first, second});
    await _flush(tester);
    expect(pool.controllerFor(second)!.value.isPlaying, isFalse);
    pool.configure([], {}, releaseDelay: const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 80));
    expect(platform.playing.values, everyElement(isFalse));
    pool.dispose();
    await _flush(tester);
  });

  testWidgets('a slow hidden source cannot block the current preview', (
    tester,
  ) async {
    final platform = _ControlledVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    final pool = HomeVideoPool();
    final delayed = Completer<Uri>();
    var aborted = false;
    pool.resolveSource = (source, cancelled) async {
      if (source != first) return Uri.parse(source);
      unawaited(
        cancelled.then((_) {
          aborted = true;
        }),
      );
      return delayed.future;
    };
    pool.configure([first], {first});
    await _flush(tester);
    pool.configure([second, first], {second});
    await _flush(tester);
    expect(pool.controllerFor(second)!.value.isPlaying, isTrue);
    pool.configure([second], {second});
    await _flush(tester);
    expect(aborted, isTrue);
    delayed.complete(Uri.parse(first));
    await _flush(tester);
    expect(platform.attempts, [second]);
    pool.dispose();
    await _flush(tester);
  });

  testWidgets('silent freeze recovers without a buffering event', (
    tester,
  ) async {
    final platform = _ControlledVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    final pool = HomeVideoPool();
    pool.configure([first], {first});
    await _flush(tester);
    await tester.pump(const Duration(seconds: 20));
    await _flush(tester);
    expect(platform.attempts, [first, first]);
    expect(platform.playing[1], isTrue);
    pool.dispose();
    await _flush(tester);
  });

  testWidgets('visible preview recovers after four failures', (tester) async {
    VideoPlayerPlatform.instance = _ControlledVideoPlatform();
    final pool = HomeVideoPool();
    var attempts = 0;
    pool.resolveSource = (source, _) async {
      if (++attempts <= 4) throw TimeoutException('offline');
      return Uri.parse(source);
    };
    pool.configure([first], {first});
    await _flush(tester);
    for (final seconds in [1, 2, 3, 15]) {
      await tester.pump(Duration(seconds: seconds));
      await _flush(tester);
    }
    expect(pool.controllerFor(first)!.value.isPlaying, isTrue);
    pool.dispose();
    await _flush(tester);
  });

  testWidgets(
    'stuck buffered preview resumes without restarting Next or idle video',
    (tester) async {
      final platform = _ControlledVideoPlatform();
      VideoPlayerPlatform.instance = platform;
      final pool = HomeVideoPool();
      const idle = 'https://example.test/idle.mp4';
      pool.configure([first, second, idle], {first, second});
      await _flush(tester);
      final hero = pool.controllerFor(first)!;
      await hero.seekTo(const Duration(seconds: 9));
      for (final id in [0, 2]) {
        platform.events[id]!.add(
          VideoEvent(
            eventType: VideoEventType.bufferingUpdate,
            buffered: [
              DurationRange(Duration.zero, const Duration(seconds: 15)),
            ],
          ),
        );
        platform.events[id]!.add(
          VideoEvent(eventType: VideoEventType.bufferingStart),
        );
        platform.events[id]!.add(
          VideoEvent(
            eventType: VideoEventType.isPlayingStateUpdate,
            isPlaying: false,
          ),
        );
      }
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(hero.value.position, const Duration(seconds: 9));
      expect(hero.value.isPlaying, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(platform.positions[0], const Duration(milliseconds: 9001));
      expect(hero.value.isPlaying, isTrue);
      platform.events[0]!.add(
        VideoEvent(eventType: VideoEventType.bufferingEnd),
      );
      for (var second = 10; second <= 20; second++) {
        platform.positions[0] = Duration(seconds: second);
        await tester.pump(const Duration(seconds: 1));
      }
      expect(pool.controllerFor(first), same(hero));
      expect(platform.attempts, [first, second, idle]);
      expect(platform.playing[1], isTrue);
      expect(platform.playing[2], isFalse);
      expect(platform.positions[2], Duration.zero);
      pool.dispose();
      await _flush(tester);
    },
  );

  testWidgets(
    'a seek alone is not progress and the stuck decoder is replaced at its position',
    (tester) async {
      final platform = _ControlledVideoPlatform();
      VideoPlayerPlatform.instance = platform;
      final pool = HomeVideoPool();
      pool.configure([first, second], {first, second});
      await _flush(tester);
      final next = pool.controllerFor(second);
      await pool.controllerFor(first)!.seekTo(const Duration(seconds: 7));
      platform.events[0]!.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [DurationRange(Duration.zero, const Duration(seconds: 12))],
        ),
      );
      platform.events[0]!.add(
        VideoEvent(eventType: VideoEventType.bufferingStart),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(platform.positions[0], const Duration(milliseconds: 7001));
      await tester.pump(const Duration(seconds: 10));
      await _flush(tester);
      expect(platform.attempts, [first, second, first]);
      expect(platform.positions[2], const Duration(milliseconds: 7001));
      expect(platform.playing[2], isTrue);
      expect(pool.controllerFor(second), same(next));
      expect(platform.events.containsKey(0), isFalse);
      pool.dispose();
      await _flush(tester);
    },
  );

  testWidgets('native create failure neither blocks Next nor needs navigation '
      'to recover the current video', (tester) async {
    final platform = _ControlledVideoPlatform(failFirstCreate: true);
    VideoPlayerPlatform.instance = platform;
    final pool = HomeVideoPool();
    pool.configure([first, second], {first, second});
    await _flush(tester);
    await tester.pump(const Duration(seconds: 2));
    await _flush(tester);

    final next = pool.controllerFor(second);
    expect(
      next,
      isNotNull,
      reason:
          'Failed native creation must not stall '
          'the serial pool in VideoPlayerController.dispose().',
    );
    expect(next!.value.isPlaying, isTrue);

    // Do not call configure again: retry must also work on an untouched screen.
    for (var i = 0; i < 8 && pool.controllerFor(first) == null; i++) {
      await tester.pump(const Duration(seconds: 1));
      await _flush(tester);
    }
    expect(pool.controllerFor(first), isNotNull);
    expect(pool.controllerFor(first)!.value.isPlaying, isTrue);
    expect(platform.attempts.where((source) => source == first).length, 2);
    expect(identical(next, pool.controllerFor(second)), isTrue);
    pool.dispose();
    await _flush(tester);
    expect(platform.events, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delayed initialization starts playback when the native event '
      'arrives without another configure call', (tester) async {
    final platform = _ControlledVideoPlatform(automatic: false);
    VideoPlayerPlatform.instance = platform;
    final pool = HomeVideoPool();
    pool.configure([first], {first});
    await _flush(tester);
    expect(platform.events.length, 1);
    expect(pool.controllerFor(first), isNull);
    await tester.pump(const Duration(seconds: 3));
    expect(pool.controllerFor(first), isNull);

    platform.initialize(platform.events.keys.single);
    await _flush(tester);
    expect(pool.controllerFor(first), isNotNull);
    expect(pool.controllerFor(first)!.value.isPlaying, isTrue);
    expect(platform.attempts, [first]);
    pool.dispose();
    await _flush(tester);
    expect(platform.events, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'visible initial inactive home plays without waiting for a resume event',
    (tester) async {
      final platform = _ControlledVideoPlatform();
      VideoPlayerPlatform.instance = platform;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final pool = HomeVideoPool();
      pool.configure([first], {first});
      await _flush(tester);
      expect(pool.controllerFor(first), isNotNull);
      expect(pool.controllerFor(first)!.value.isPlaying, isTrue);
      // This is the exact retained state produced by the old constructor.
      pool.foreground = false;
      pool.configure([first], {first});
      await _flush(tester);
      expect(pool.foreground, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await _flush(tester);
      expect(pool.controllerFor(first)!.value.isPlaying, isFalse);
      pool.configure([first], {first});
      await _flush(tester);
      expect(pool.controllerFor(first)!.value.isPlaying, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _flush(tester);
      expect(pool.controllerFor(first), isNotNull);
      expect(pool.controllerFor(first)!.value.isPlaying, isTrue);
      expect(platform.attempts, [first]);
      pool.dispose();
      await _flush(tester);
      expect(platform.events, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('home created in background waits for resume', (tester) async {
    final platform = _ControlledVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final pool = HomeVideoPool();
    pool.configure([first], {first});
    await _flush(tester);
    expect(platform.attempts, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _flush(tester);
    expect(pool.controllerFor(first)!.value.isPlaying, isTrue);
    pool.dispose();
    await _flush(tester);
  });

  testWidgets('home prepares the previous preview only when swipes unlock', (
    tester,
  ) async {
    const previous = 'https://example.test/previous.mp4';
    final platform = _ControlledVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(
            active: true,
            openDetail: (_) {},
            openSearch: () {},
            items: [
              for (final url in [first, second, previous])
                Feature(
                  'Test',
                  'Drama',
                  '',
                  '',
                  'battle-of-two-cities.png',
                  url,
                ),
            ],
          ),
        ),
      ),
    );
    await _flush(tester);
    expect(platform.attempts, [first, second]);
    await tester.tap(find.byKey(const ValueKey('next-collapse')));
    await _flush(tester);
    expect(platform.attempts, [first, second, previous]);
    await tester.pumpWidget(const SizedBox());
    await _flush(tester);
    expect(platform.events, isEmpty);
  });

  testWidgets('home replaces the poster with an actual VideoPlayer after '
      'asynchronous native initialization', (tester) async {
    final platform = _ControlledVideoPlatform(automatic: false);
    VideoPlayerPlatform.instance = platform;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(
            active: true,
            openDetail: (_) {},
            openSearch: () {},
            items: const [
              Feature(
                'Test drama',
                'Drama',
                '',
                '',
                'battle-of-two-cities.png',
                first,
              ),
            ],
          ),
        ),
      ),
    );
    await _flush(tester);
    final heroPlayer = find.descendant(
      of: find.byKey(const ValueKey('home-video-0')),
      matching: find.byType(VideoPlayer),
    );
    final poster = find.descendant(
      of: find.byKey(const ValueKey('home-video-0')),
      matching: find.byType(Art),
    );
    expect(poster, findsOneWidget);
    expect(tester.widget<Art>(poster).placeholderColor, Colors.transparent);
    expect(heroPlayer, findsNothing);
    expect(platform.events.length, 1);
    // Several frames with identical constraints should not affect readiness.
    await tester.pump(const Duration(milliseconds: 350));
    platform.initialize(platform.events.keys.single);
    await _flush(tester);

    expect(heroPlayer, findsNWidgets(3));
    expect(poster, findsNothing);
    final controllers = tester
        .widgetList<VideoPlayer>(heroPlayer)
        .map((player) => player.controller)
        .toSet();
    expect(
      controllers,
      hasLength(1),
      reason: 'The preview and both blurred edges must share one controller.',
    );
    expect(controllers.single.value.isPlaying, isTrue);
    expect(platform.attempts, [first]);
    await tester.pumpWidget(const SizedBox());
    await _flush(tester);
    expect(platform.events, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
