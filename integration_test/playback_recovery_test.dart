import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/data.dart';
import 'package:reelmax/src/home.dart';
import 'package:reelmax/src/live_player.dart';
import 'package:video_player/video_player.dart';

class _Storage implements SessionStorage {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String? value) async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android continuous swipes and real decoder starvation', (
    tester,
  ) async {
    final bytes = (await rootBundle.load(
      'assets/episode-04.mp4',
    )).buffer.asUint8List();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = 'http://127.0.0.1:${server.port}';
    final api = SkitApi(baseUrl: base, storage: _Storage());
    final account = AccountStore(api: api);
    final clock = Stopwatch()..start();
    void log(String s) =>
        debugPrint('RMProbe ${clock.elapsedMilliseconds}ms $s');
    addTearDown(() async {
      account.dispose();
      api.dispose();
      await server.close(force: true);
    });
    var starts = 0;
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      try {
        if (path.endsWith('.mp4')) {
          final range = request.headers.value('range');
          final start = int.parse(
            range?.split('=').last.split('-').first ?? '0',
          );
          response.headers.contentType = ContentType('video', 'mp4');
          response.headers.set('Accept-Ranges', 'bytes');
          if (range != null) {
            response.statusCode = 206;
            response.headers.set(
              'Content-Range',
              'bytes $start-${bytes.length - 1}/${bytes.length}',
            );
          }
          response.contentLength = bytes.length - start;
          if (path == '/7.mp4' && start == 0) starts++;
          if (path == '/7.mp4' && starts == 1) {
            log('throttling episode 7 offset=$start');
            response.bufferOutput = false;
            // Keep the connection alive without delivering another frame.
            if (start < 2500000) response.add(bytes.sublist(start, 2500000));
            final from = start < 2500000 ? 2500000 : start;
            for (var i = from; i < from + 25 && i < bytes.length; i++) {
              if (starts > 1) return;
              response.add([bytes[i]]);
              await response.flush();
              await Future<void>.delayed(const Duration(seconds: 1));
            }
          } else {
            log('serving $path offset=$start');
            response.add(bytes.sublist(start));
          }
        } else {
          final id = request.uri.queryParameters['dramaId'];
          response.write(
            jsonEncode({
              'code': 200,
              'data': switch (path) {
                '/skit/dramaList' => [
                  for (var i = 1; i <= 7; i++)
                    {'id': i, 'cover': 'battle-of-two-cities.png'},
                ],
                '/skit/media/play' => '$base/$id.mp4',
                _ => {},
              },
            }),
          );
        }
        await response.close();
      } on IOException {
        // A cancelled preload or a discarded stalled decoder closes its socket.
      }
    });
    Future<void> waitFor(
      bool Function() ready,
      String event, {
      int seconds = 12,
    }) async {
      final until = clock.elapsed + Duration(seconds: seconds);
      while (!ready() && clock.elapsed < until) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(ready(), isTrue, reason: event);
      log(event);
    }

    Widget screen(Widget child) => AccountScope(
      store: account,
      child: MaterialApp(home: Scaffold(body: child)),
    );
    await tester.pumpWidget(
      screen(HomePage(active: true, openDetail: (_) {}, openSearch: () {})),
    );
    await waitFor(
      () =>
          tester
              .widgetList<VideoPlayer>(find.byType(VideoPlayer))
              .where((w) => w.controller.value.position.inMilliseconds > 300)
              .length >=
          2,
      'home and Next advancing',
    );
    await tester.pumpWidget(
      screen(
        const LivePlayer(
          skit: DramaInfo(
            serverId: 1,
            title: 'Test',
            image: 'battle-of-two-cities.png',
          ),
        ),
      ),
    );
    final dynamic player = tester.state(find.byType(LivePlayer));
    VideoPlayerController? current() => player.video as VideoPlayerController?;
    bool moving(int id) =>
        player.activeEpisodeId == id &&
        current()?.value.isPlaying == true &&
        current()!.value.position.inMilliseconds > 150;
    await waitFor(() => moving(1), 'episode 1 advancing');
    for (final id in [2, 3, 4, 3, 4, 5, 6, 7]) {
      final page = find.byType(PageView);
      final distance = tester.getSize(page).height * .72;
      await tester.drag(
        page,
        Offset(0, id < player.index + 1 ? distance : -distance),
      );
      await tester.pump(const Duration(milliseconds: 330));
      await waitFor(() => player.index == id - 1, 'selected $id', seconds: 2);
      expect(player.cachedEpisodes.length, lessThanOrEqualTo(3));
    }
    await waitFor(() => moving(7), 'episode 7 advancing');
    final stalled = current()!;
    await waitFor(
      () =>
          stalled.value.isBuffering &&
          stalled.value.position.inMilliseconds > 500,
      'starvation observed',
    );
    final at = stalled.value.position;
    final stalledAt = clock.elapsed;
    log('stalled at $at');
    await waitFor(
      () => current() != null && current() != stalled && moving(7),
      'replacement advancing',
      seconds: 7,
    );
    log('resumed at ${current()!.value.position}');
    expect(
      current()!.value.position,
      greaterThanOrEqualTo(at - const Duration(milliseconds: 250)),
    );
    await waitFor(
      () =>
          current() != stalled &&
          moving(7) &&
          current()!.value.position > at + const Duration(milliseconds: 400),
      'recovered at saved position',
      seconds: 7,
    );
    log(
      'confirmed progress after ${(clock.elapsed - stalledAt).inMilliseconds}ms',
    );
    expect(player.cachedEpisodes.length, lessThanOrEqualTo(3));
    expect(
      tester
          .widgetList<VideoPlayer>(find.byType(VideoPlayer))
          .where((w) => w.controller.value.isPlaying),
      hasLength(1),
    );
    log(
      'PASS episode=7 position=${current()!.value.position} cached=${player.cachedEpisodes.length}',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 500));
  });
}
