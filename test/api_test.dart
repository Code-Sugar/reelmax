import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/hls.dart';

class MemorySessionStorage implements SessionStorage {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

http.Response playbackRedirect(String url) =>
    http.Response('', 302, headers: {'location': url});

http.Response response(
  dynamic data, {
  int code = 0,
  String message = 'success',
}) => http.Response(
  jsonEncode({'code': code, 'message': message, 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test(
    'library removes the selected reaction at series and episode level',
    () async {
      final writes = <List<dynamic>>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.method == 'GET') {
            expect(r.url.path, endsWith('/skit/detail'));
            expect(r.url.queryParameters['id'], '7');
            expect(r.url.queryParameters['userId'], '24');
            return response({
              'id': 7,
              'isLiked': 1,
              'isCollected': 0,
              'dramas': [
                {'id': 21, 'skitId': 7, 'isLiked': 1},
                {'id': 22, 'skitId': 7, 'isCollected': 1},
                {'id': 23, 'skitId': 7, 'isLiked': '1'},
                {'id': 23, 'skitId': 7, 'isLiked': '1'},
                {'id': 24, 'skitId': 8, 'isLiked': 1},
              ],
            });
          }
          writes.add([r.url.pathSegments.last, jsonDecode(r.body)]);
          return response(true);
        }),
      );
      addTearDown(api.dispose);
      await api.setToken('test-session');
      await api.removeLibraryItem(7, 24, liked: true);
      expect(writes, [
        [
          'batchCancelCollectLike',
          {
            'targetType': 1,
            'actionType': 2,
            'ids': [7],
          },
        ],
        [
          'likeDrama',
          {'dramaId': 21, 'status': 0},
        ],
        [
          'likeDrama',
          {'dramaId': 23, 'status': 0},
        ],
      ]);
      writes.clear();
      await api.removeLibraryItem(7, 24, liked: false);
      expect(writes, [
        [
          'collectDrama',
          {'dramaId': 22, 'status': 0},
        ],
      ]);
    },
  );

  test(
    'changing accounts during library removal cancels pending writes',
    () async {
      late final SkitApi api;
      api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          expect(r.method, 'GET');
          await api.setToken('different-session');
          return response({'id': 7, 'isLiked': 1});
        }),
      );
      addTearDown(api.dispose);
      await api.setToken('test-session');
      await expectLater(
        api.removeLibraryItem(7, 24, liked: true),
        throwsA(isA<ApiException>()),
      );
    },
  );

  test('short drama ratings use type 2 and the configured channel', () async {
    final requests = <http.Request>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      channelId: 'cinema',
      client: MockClient((request) async {
        requests.add(request);
        return response(true);
      }),
    );
    addTearDown(api.dispose);
    await expectLater(api.submitRating(8, 5), throwsA(isA<ApiException>()));
    await api.setToken('raw-session');
    await expectLater(api.submitRating(0, 5), throwsA(isA<ApiException>()));
    await expectLater(api.submitRating(8, 0), throwsA(isA<ApiException>()));
    await expectLater(api.submitRating(8, 6), throwsA(isA<ApiException>()));
    await api.submitRating(84, 5);
    final r = requests.single;
    expect(r.method, 'POST');
    expect(r.url, api.base.resolve('skit/v2/score'));
    expect(r.headers['Content-Type'], startsWith('application/json'));
    expect(r.headers['X-Package-Name'], 'com.cinera');
    expect(r.headers['Authorization'], 'raw-session');
    expect(r.headers['device'], 'apple');
    expect(r.headers['language'], 'en');
    expect(jsonDecode(r.body), {
      'itemType': 2,
      'itemKey': '84',
      'score': 5,
      'language': 'en',
      'channelId': 'cinema',
    });
  });

  test(
    'playback sends a configured channel and rejects insecure redirects',
    () async {
      final api = SkitApi(
        storage: MemorySessionStorage(),
        channelId: 'cinema',
        client: MockClient((r) async {
          expect(r.headers['channelId'], 'cinema');
          return playbackRedirect('http://cdn.example/insecure.m3u8');
        }),
      );
      addTearDown(api.dispose);
      await expectLater(api.playbackUri(74, 509), throwsA(isA<ApiException>()));
    },
  );

  test('playback resolves a redirect with a new session for each GET', () async {
    final requests = <http.Request>[];
    const target = 'https://cdn.example/master.m3u8?key=abc%2Fdef';
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((r) async {
        requests.add(r);
        return playbackRedirect(target);
      }),
    );
    addTearDown(api.dispose);
    expect(await api.playbackUri(74, 509), Uri.parse(target));
    await api.restore();
    await api.setToken('raw-session');
    expect(await api.playbackUri(74, 509), Uri.parse(target));
    expect(requests, hasLength(2));
    for (final r in requests) {
      expect(r.method, 'GET');
      expect(r.url, api.base.resolve('skit/media/play?skitId=74&dramaId=509'));
      expect(r.bodyBytes, isEmpty);
      expect(r.followRedirects, isFalse);
      expect(r.headers['X-Package-Name'], 'com.cinera');
      expect(r.headers['device'], 'apple');
      expect(r.headers['language'], 'en');
      expect(r.headers.containsKey('R-18'), isFalse);
      expect(r.headers.containsKey('channelId'), isFalse);
      expect(
        r.headers['X-Playback-Session-Id'],
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
    }
    expect(requests.first.headers['Authorization'], isNull);
    expect(requests.first.headers['deviceUuid'], isNull);
    expect(requests.last.headers['Authorization'], 'raw-session');
    expect(requests.last.headers['deviceUuid'], api.deviceId);
    expect(
      requests.last.headers['X-Playback-Session-Id'],
      isNot(requests.first.headers['X-Playback-Session-Id']),
    );
  });

  test('playback can start at redirect headers before the body ends', () async {
    final body = StreamController<List<int>>();
    final target = Uri.parse('https://cdn.example/master.m3u8?key=abc%2Fdef');
    final api = SkitApi(
      client: MockClient.streaming((request, bytes) async {
        return http.StreamedResponse(
          body.stream,
          302,
          headers: {'location': '$target'},
        );
      }),
    );
    addTearDown(api.dispose);
    final pending = api.playbackUri(84, 625);
    try {
      expect(await pending.timeout(const Duration(seconds: 1)), target);
      expect(body.hasListener, isTrue);
    } finally {
      await body.close();
    }
  });

  test('episode list shares in-flight reads only within the session', () async {
    var calls = 0;
    final gate = Completer<void>();
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((r) async {
        calls++;
        await gate.future;
        return response([
          {'id': 625},
        ]);
      }),
    );
    addTearDown(api.dispose);
    final first = api.episodeList(84, 0);
    expect(api.episodeList(84, 0), same(first));
    await api.setToken('new-session');
    final changed = api.episodeList(84, 0);
    expect(changed, isNot(same(first)));
    gate.complete();
    await Future.wait([first, changed]);
    await api.episodeList(84, 0);
    expect(calls, 3);
  });

  testWidgets(
    'featured catalog accepts a response after the old 25-second timeout',
    (tester) async {
      final pending = Completer<http.Response>();
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((_) => pending.future),
      );
      final request = api.cachedGet('skit/init', {
        'language': 'en',
        'device': 'apple',
      });
      final result = expectLater(request, completion({'init': []}));
      await tester.pump(const Duration(seconds: 35));
      pending.complete(response({'init': []}));
      await tester.pump();
      await result;
      expect(
        api.peekCachedGet('skit/init', {'language': 'en', 'device': 'apple'}),
        {'init': []},
      );
      api.dispose();
    },
  );

  test(
    'public catalogs remain anonymous and survive session changes in flight',
    () async {
      final pending = Completer<void>();
      var reads = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.method == 'POST') return response({});
          expect(request.headers['Authorization'], isNull);
          reads++;
          await pending.future;
          return response({'init': []});
        }),
      );
      final first = api.cachedGet('skit/init', {
        'language': 'en',
        'device': 'apple',
      });
      await api.setToken('restored-session');
      api.language = 'zh';
      final duplicate = api.cachedGet('skit/init', {
        'device': 'apple',
        'language': 'en',
      });
      pending.complete();
      await Future.wait([first, duplicate]);
      expect(reads, 1);
      await api.post('skit/like', {'skitId': 1});
      await api.setToken(null);
      expect(
        api.peekCachedGet('skit/init', {'language': 'en', 'device': 'apple'}),
        isNotNull,
      );
      await api.cachedGet('skit/init', {'language': 'en', 'device': 'apple'});
      expect(reads, 1);
      await api.cachedGet('skit/show');
      await api.setToken('another-session');
      await api.cachedGet('skit/show');
      expect(reads, 2);
      api.invalidateCatalog(includePublic: true);
      await api.cachedGet('skit/init', {'language': 'en', 'device': 'apple'});
      expect(reads, 3);
      api.dispose();
    },
  );

  test(
    'restored session survives profile 500 and keeps cached account, real expiry clears it',
    () async {
      final storage = MemorySessionStorage();
      final initial = SkitApi(storage: storage);
      await initial.setToken('persisted-session');
      await initial.saveProfile({
        'id': 24,
        'nickname': 'Viewer',
        'email': 'viewer@example.com',
        'balance': 37,
        'password': 'must-not-store',
      }, 'persisted-session');
      expect(
        storage.values.values.any((v) => v.contains('must-not-store')),
        false,
      );
      initial.dispose();
      var expired = false;
      final restored = SkitApi(
        storage: storage,
        client: MockClient(
          (r) async => response(
            null,
            code: expired ? -401 : 500,
            message: 'System error',
          ),
        ),
      );
      final account = AccountStore(api: restored);
      await account.initialize();
      expect(account.signedIn, true);
      expect(restored.token, 'persisted-session');
      expect(account.user!.email, 'viewer@example.com');
      expect(account.user!.balance, 37);
      expect(account.historyScope, 'user-24');
      await account.reloadProfile();
      expect(account.signedIn, true);
      expired = true;
      await account.reloadProfile();
      expect(account.signedIn, false);
      expect(account.user, isNull);
      expect(account.historyScope, 'guest');
      expect(await restored.readProfile(), isNull);
      expect(
        storage.values.values.any((v) => v.contains('persisted-session')),
        false,
      );
      account.dispose();
      restored.dispose();
    },
  );

  test('an empty HTTP 401 clears the cached account during startup', () async {
    final storage = MemorySessionStorage();
    final api = SkitApi(
      storage: storage,
      client: MockClient((_) async => http.Response('', 401)),
    );
    final account = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(account.dispose);
    await api.setToken('stale');
    await api.saveProfile({'id': 24, 'nickname': 'Viewer'}, 'stale');
    await api.savePhoto(24, 'https://example.com/avatar.jpg', Uint8List(8));
    await account.initialize();
    expect(account.signedIn, isFalse);
    expect(account.user, isNull);
    expect(storage.values.keys.where((k) => k.startsWith('session:')), isEmpty);
  });

  test(
    'legacy token without cached profile stays signed in on server failure and signs out explicitly',
    () async {
      final storage = MemorySessionStorage();
      final initial = SkitApi(storage: storage);
      await initial.setToken('legacy-session');
      initial.dispose();
      final restored = SkitApi(
        storage: storage,
        client: MockClient((r) async => response(null, code: 500)),
      );
      final account = AccountStore(api: restored);
      await account.initialize();
      expect(account.signedIn, true);
      expect(account.user, isNull);
      var signedInDuringNotification = true;
      account.addListener(() => signedInDuringNotification = account.signedIn);
      await account.signOut();
      expect(account.signedIn, false);
      expect(signedInDuringNotification, false);
      account.dispose();
      restored.dispose();
    },
  );

  test(
    'catalog cache deduplicates, isolates sessions and invalidates after mutations',
    () async {
      var reads = 0;
      final gate = Completer<void>();
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          if (r.method == 'POST') return response({});
          reads++;
          if (reads == 1) await gate.future;
          return response({'version': reads});
        }),
      );
      final first = api.cachedGet('skit/detail', {'id': 1});
      final duplicate = api.cachedGet('skit/detail', {'id': 1});
      gate.complete();
      await Future.wait([first, duplicate]);
      expect(reads, 1);
      await api.cachedGet('skit/detail', {'id': 1});
      expect(reads, 1);
      await api.post('skit/like', {'skitId': 1, 'status': 1});
      await api.cachedGet('skit/detail', {'id': 1});
      expect(reads, 2);
      await api.setToken('another-user');
      await api.cachedGet('skit/detail', {'id': 1});
      expect(reads, 3);
      api.language = 'zh';
      await api.cachedGet('skit/detail', {'id': 1});
      expect(reads, 4);
      await api.get('user/info');
      await api.get('user/info');
      expect(reads, 6);
      api.dispose();
    },
  );

  test('catalog failures are retriable and are never cached', () async {
    var calls = 0;
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((r) async {
        return ++calls == 1 ? response(null, code: 500) : response({'id': 1});
      }),
    );
    await expectLater(
      api.cachedGet('skit/detail'),
      throwsA(isA<ApiException>()),
    );
    expect(await api.cachedGet('skit/detail'), {'id': 1});
    expect(calls, 2);
    api.dispose();
  });

  test(
    'requests retain service prefix and send product and session headers',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/skit-planet/skit/collect');
        expect(request.headers['X-Package-Name'], 'com.cinera');
        expect(request.headers.containsKey('R-18'), isFalse);
        expect(request.headers['language'], 'en');
        expect(request.headers['device'], 'apple');
        expect(request.headers['Authorization'], 'test-token');
        expect(request.method, 'POST');
        expect(jsonDecode(request.body), {'skitId': 5, 'status': 1});
        return response({'saved': true});
      });
      final api = SkitApi(client: client, storage: MemorySessionStorage())
        ..language = 'zh'
        ..token = 'test-token';
      expect(await api.post('/skit/collect', {'skitId': 5, 'status': 1}), {
        'saved': true,
      });
      api.dispose();
    },
  );
  test(
    'HTTP 200 business failures remain errors and password errors do not erase another session',
    () async {
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient(
          (r) async => response(
            null,
            code: r.url.path.endsWith('register') ? -401 : 500,
            message: r.url.path.endsWith('register')
                ? 'Password error'
                : 'Server error',
          ),
        ),
      )..token = 'existing';
      await expectLater(
        api.get('skit/init'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            'Server error',
          ),
        ),
      );
      await expectLater(
        api.post('user/register', {'password': 'wrong'}),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            'Password error',
          ),
        ),
      );
      expect(api.token, 'existing');
      api.dispose();
    },
  );
  test(
    'expired session is cleared but a delayed old-session failure cannot erase a new login',
    () async {
      final pending = Completer<http.Response>();
      final storage = MemorySessionStorage();
      final api = SkitApi(
        storage: storage,
        client: MockClient((_) => pending.future),
      );
      var expired = 0;
      api.onUnauthorized = () => expired++;
      await api.setToken('old');
      final request = api.get('user/info');
      final assertion = expectLater(request, throwsA(isA<ApiException>()));
      await api.setToken('new');
      pending.complete(response(null, code: -401, message: 'Expired'));
      await assertion;
      expect(api.token, 'new');
      expect(expired, 0);
      api.dispose();
      final current = SkitApi(
        storage: storage,
        client: MockClient((_) async => response(null, code: -401)),
      );
      await current.restore();
      current.onUnauthorized = () => expired++;
      await expectLater(current.get('user/info'), throwsA(isA<ApiException>()));
      expect(current.token, isNull);
      expect(expired, 1);
      current.dispose();
    },
  );
  test(
    'email login sends actual credentials and restores server balance without demo grants',
    () async {
      final storage = MemorySessionStorage();
      var loginCalls = 0;
      final info = {
        'id': 24,
        'nickname': 'Test viewer',
        'email': 'viewer@example.com',
        'type': 'email',
        'balance': 7,
      };
      final api = SkitApi(
        storage: storage,
        client: MockClient((r) async {
          if (r.url.path.endsWith('checkEmailExists')) {
            return response({'status': 1});
          }
          if (r.url.path.endsWith('register')) {
            loginCalls++;
            expect(jsonDecode(r.body)['password'], 'the-real-password');
            return response({'authorization': 'session-token', 'info': info});
          }
          if (r.url.path.endsWith('info')) return response(info);
          fail('Unexpected endpoint ${r.url.path}');
        }),
      );
      final store = AccountStore(api: api);
      await store.initialize();
      expect(await store.checkEmailExists('viewer@example.com'), isTrue);
      await store.loginEmail('viewer@example.com', 'the-real-password');
      expect(store.user!.balance, 7);
      expect(store.user!.orders, isEmpty);
      expect(store.user!.id, 24);
      expect(storage.values.values, contains('session-token'));
      expect(storage.values.values, isNot(contains('the-real-password')));
      expect(loginCalls, 1);
      await store.refreshProfile();
      await store.signOut();
      expect(store.signedIn, isFalse);
      expect(api.token, isNull);
      store.dispose();
      api.dispose();
    },
  );
  test(
    'email availability is checked independently before unified sign in',
    () async {
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          expect(r.url.path.endsWith('checkEmailExists'), isTrue);
          return response({'status': 0});
        }),
      );
      final store = AccountStore(api: api);
      expect(await store.checkEmailExists('new@example.com'), isFalse);
      expect(store.signedIn, isFalse);
      expect(api.token, isNull);
      store.dispose();
      api.dispose();
    },
  );
  test(
    'HLS quality selection uses declared variants and preserves signed URLs',
    () {
      final base = Uri.parse('https://example.com/media/play?token=secret');
      final variants = hlsVariants(
        '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720\n?token=secret&playlist=720\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080\nhigh.m3u8\n',
        base,
      );
      expect(
        variants['720p'].toString(),
        'https://example.com/media/play?token=secret&playlist=720',
      );
      expect(
        variants['1080p'].toString(),
        'https://example.com/media/high.m3u8',
      );
      expect(variants.containsKey('4K'), isFalse);
      final portrait = hlsVariants(
        '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=720x1280\nvertical.m3u8\n',
        base,
      );
      expect(portrait.keys, ['Auto', '720p']);
      final signed = hlsVariants(
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=3436400\n?token=test&playlist=NzIwcC5tM3U4&playlistSig=signature',
        base,
      );
      expect(signed['720p']?.queryParameters['playlistSig'], 'signature');
      expect(hlsVariants('#EXTM3U\n#EXTINF:5\nsegment.ts', base).keys, [
        'Auto',
      ]);
    },
  );
}
