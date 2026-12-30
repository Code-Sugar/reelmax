import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reelmax/src/api.dart';

import 'api_test.dart' show MemorySessionStorage, response;

// Fixed fixtures generated independently with Node's aes-128-ctr implementation.
const encryptedHome =
    'EddFMqjU1hmRrxkE+IVAyFo5eh47pQqgDMF7d6WcwN1yNL47OWfDjI+0FeeEMm89rdO2DgXyQfwNXR7L9asBzk4ktZhxzg==';
const unauthorizedFixture = 'EddFMqjU1hmXrxgE+IxEz0h6JwA760mnB5MoXrvalsE=';

SkitApi fixtureApi(http.Client client) => SkitApi(
  debugAssets: rootBundle,
  storage: MemorySessionStorage(),
  client: client,
  responseKey: 'example-key-1234',
  responseIv: 'example-iv-12345',
);

void main() {
  testWidgets(
    'Android debug loads the local response settings once',
    (tester) async {
      var reads = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler('flutter/assets', (message) async {
        expect(
          utf8.decode(message!.buffer.asUint8List()),
          'reelmax-debug.json',
        );
        reads++;
        return ByteData.sublistView(
          utf8.encode(
            jsonEncode({
              'API_RESPONSE_KEY': 'example-key-1234',
              'API_RESPONSE_IV': 'example-iv-12345',
            }),
          ),
        );
      });
      addTearDown(
        () => messenger.setMockMessageHandler('flutter/assets', null),
      );
      final api = SkitApi(
        debugAssets: rootBundle,
        storage: MemorySessionStorage(),
        client: MockClient((_) async => http.Response(encryptedHome, 200)),
      );
      addTearDown(api.dispose);
      for (final path in ['skit/show', 'skit/init']) {
        expect(await api.cachedGet(path), contains('tabs'));
      }
      expect(reads, 1);

      final explicit = fixtureApi(
        MockClient((_) async => http.Response(encryptedHome, 200)),
      );
      addTearDown(explicit.dispose);
      expect(await explicit.get('skit/show'), contains('tabs'));
      expect(reads, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final quoted in [false, true]) {
    test(
      'GET decodes ${quoted ? 'JSON-quoted' : 'raw'} Base64 AES-CTR responses before caching',
      () async {
        var requests = 0;
        final api = fixtureApi(
          MockClient((_) async {
            requests++;
            return http.Response(
              quoted ? jsonEncode(encryptedHome) : ' $encryptedHome\n',
              200,
            );
          }),
        );
        addTearDown(api.dispose);
        final expected = {
          'tabs': [
            {'tabName': 'Max', 'name': '测试中文'},
          ],
        };
        expect(await api.cachedGet('skit/show'), expected);
        expect(await api.cachedGet('skit/show'), expected);
        expect(requests, 1);
      },
    );
  }

  test('POST and successive responses reset the CTR counter', () async {
    final api = fixtureApi(
      MockClient((request) async {
        expect(request.method, 'POST');
        expect(jsonDecode(request.body), {'id': 7});
        return http.Response(encryptedHome, 200);
      }),
    );
    addTearDown(api.dispose);
    for (var i = 0; i < 2; i++) {
      expect(await api.post('skit/detail', {'id': 7}), {
        'tabs': [
          {'tabName': 'Max', 'name': '测试中文'},
        ],
      });
    }
  });

  test('encrypted 401 preserves session expiry handling', () async {
    var expired = 0;
    final api = fixtureApi(
      MockClient((_) async => http.Response(unauthorizedFixture, 200)),
    )..onUnauthorized = () => expired++;
    addTearDown(api.dispose);
    await api.setToken('expired-token');
    await expectLater(
      api.get('user/info'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 401)),
    );
    expect(api.token, isNull);
    expect(expired, 1);
  });

  test('encrypted responses require valid configuration', () async {
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((_) async => http.Response(encryptedHome, 200)),
      responseKey: '',
      responseIv: '',
    );
    addTearDown(api.dispose);
    await expectLater(api.cachedGet('skit/show'), throwsA(isA<ApiException>()));
    expect(api.peekCachedGet('skit/show'), isNull);
  });

  test('plain JSON responses still work', () async {
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((_) async => response({'id': 7})),
    );
    addTearDown(api.dispose);
    expect(await api.get('skit/detail'), {'id': 7});
  });

  for (final invalid in ['not-base64!', encryptedHome.substring(0, 32)]) {
    test(
      'invalid ciphertext fails safely and is not cached: ${invalid.length} bytes',
      () async {
        var requests = 0;
        final api = fixtureApi(
          MockClient((_) async {
            requests++;
            return http.Response(requests == 1 ? invalid : encryptedHome, 200);
          }),
        );
        addTearDown(api.dispose);
        await expectLater(
          api.cachedGet('skit/show'),
          throwsA(
            isA<ApiException>().having(
              (e) => e.message,
              'message',
              contains('decode the server response'),
            ),
          ),
        );
        expect(api.peekCachedGet('skit/show'), isNull);
        expect(await api.cachedGet('skit/show'), isA<Map>());
        expect(requests, 2);
      },
    );
  }
}
