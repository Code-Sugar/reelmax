import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/auth.dart';
import 'package:reelmax/src/google_profile.dart';
import 'package:reelmax/src/profile.dart';

import 'api_test.dart' show MemorySessionStorage, response;

class _Google extends GoogleSignInPlatform with Fake {
  bool cancel = false;
  bool signedOut = false;
  int requests = 0;

  @override
  Future<void> init(InitParameters params) async {
    expect(params.serverClientId, isNull);
  }

  @override
  Stream<AuthenticationEvent>? get authenticationEvents => null;

  @override
  Future<ClientAuthorizationTokenData> clientAuthorizationTokensForScopes(
    ClientAuthorizationTokensForScopesParameters params,
  ) async {
    requests++;
    expect(params.request.promptIfUnauthorized, isTrue);
    expect(
      params.request.scopes,
      unorderedEquals([
        'openid',
        'https://www.googleapis.com/auth/userinfo.email',
        'https://www.googleapis.com/auth/userinfo.profile',
      ]),
    );
    if (cancel) {
      throw const GoogleSignInException(
        code: GoogleSignInExceptionCode.canceled,
      );
    }
    return const ClientAuthorizationTokenData(accessToken: 'google-access');
  }

  @override
  Future<void> signOut(SignOutParams params) async => signedOut = true;
}

void main() {
  late _Google google;
  setUp(() {
    final original = GoogleSignInPlatform.instance;
    google = _Google();
    GoogleSignInPlatform.instance = google;
    addTearDown(() => GoogleSignInPlatform.instance = original);
  });

  testWidgets('Google cancellation, retry, registration and sign-out', (
    tester,
  ) async {
    final storage = MemorySessionStorage();
    final requests = <http.Request>[];
    final api = SkitApi(
      storage: storage,
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'openidconnect.googleapis.com') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'sub': '12345',
                'name': '小明',
                'email': 'viewer@example.com',
                'email_verified': true,
                'picture': 'https://example.com/viewer.jpg',
              }),
            ),
            200,
          );
        }
        if (request.url.path.endsWith('/user/info')) {
          return response({'id': 42, 'balance': 29});
        }
        return response({
          'authorization': 'reel-session',
          'info': {'id': 42, 'balance': 27},
        });
      }),
    );
    final store = AccountStore(api: api);
    addTearDown(store.dispose);
    addTearDown(api.dispose);
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showLoginDrawer(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('auth-google'));
    google.cancel = true;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    expect(requests, isEmpty);
    expect(store.signedIn, isFalse);

    google.cancel = false;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(google.requests, 2);
    expect(requests, hasLength(2));
    expect(
      requests.first.url.toString(),
      'https://openidconnect.googleapis.com/v1/userinfo',
    );
    expect(requests.first.headers['Authorization'], 'Bearer google-access');
    final registration = requests.last;
    expect(registration.url, api.base.resolve('user/register'));
    expect(registration.method, 'POST');
    expect(registration.headers['device'], 'apple');
    expect(registration.headers.containsKey('Authorization'), isFalse);
    expect(jsonDecode(registration.body), {
      'type': 'Google',
      'accountId': '12345',
      'nickname': '小明',
      'email': 'viewer@example.com',
      'profile': 'https://example.com/viewer.jpg',
      'device': 'apple',
      'deviceInfo': 'android / Reel Max',
    });
    expect(find.byType(AuthPage), findsNothing);
    expect(store.user?.name, '小明');
    expect(store.user?.balance, 27);
    expect(api.token, 'reel-session');
    expect(storage.values.toString(), isNot(contains('google-access')));
    await store.refreshProfile();
    expect(store.user?.balance, 29);
    expect(store.user?.provider, 'Google');
    expect(store.user?.data['profile'], 'https://example.com/viewer.jpg');
    await store.signOut();
    expect(google.signedOut, isTrue);
    expect(store.signedIn, isFalse);
  });

  testWidgets(
    'google avatar survives refresh and offline restart until sign-out',
    (tester) async {
      const photo = 'https://example.com/avatar.jpg';
      final storage = MemorySessionStorage();
      final api = SkitApi(
        storage: storage,
        client: MockClient((_) async => response({'id': 42, 'type': 'google'})),
      );
      final store = AccountStore(api: api);
      addTearDown(api.dispose);
      addTearDown(store.dispose);
      await api.setToken('session');
      await api.saveProfile({
        'id': 42,
        'type': 'google',
        'nickname': 'Test Viewer',
        'profile': photo,
      }, 'session');
      await store.prepareSession();
      final image = await tester.runAsync(() => createTestImage());
      const thumbnail = ResizeImage(
        NetworkImage(photo),
        width: 168,
        height: 168,
        policy: ResizeImagePolicy.fit,
      );
      final key = await thumbnail.obtainKey(ImageConfiguration.empty);
      imageCache.putIfAbsent(
        key,
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: image!)),
        ),
      );
      Widget profile(AccountStore account) => AccountScope(
        store: account,
        child: MaterialApp(
          home: ProfilePage(openPage: (_) async {}, openSearch: () {}),
        ),
      );
      final networkAvatar = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is ResizeImage &&
            (w.image as ResizeImage).imageProvider == const NetworkImage(photo),
      );
      await tester.pumpWidget(profile(store));
      await tester.pumpAndSettle();
      expect(networkAvatar, findsOneWidget);
      expect(find.text('TV'), findsNothing);
      final expectedPhoto = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.png),
      );
      await tester.pump();
      await store.refreshProfile();
      await tester.pumpAndSettle();
      expect(networkAvatar, findsOneWidget);
      expect((await api.readProfile())?['profile'], photo);

      await tester.pumpWidget(const SizedBox.shrink());
      imageCache.clear();
      imageCache.clearLiveImages();
      final offline = SkitApi(
        storage: api.storage,
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      final restored = AccountStore(api: offline);
      addTearDown(offline.dispose);
      addTearDown(restored.dispose);
      await restored.initialize();
      final saved = await offline.readPhoto(42, photo);
      expect(saved, expectedPhoto!.buffer.asUint8List());
      expect(await offline.readPhoto(43, photo), isNull);
      expect(
        await offline.readPhoto(42, 'https://example.com/new.jpg'),
        isNull,
      );
      await tester.pumpWidget(profile(restored));
      await tester.pumpAndSettle();
      final avatar = find.byWidgetPredicate(
        (w) => w is Image && w.image is MemoryImage,
      );
      expect(avatar, findsOneWidget);
      expect((tester.widget<Image>(avatar).image as MemoryImage).bytes, saved);
      expect(networkAvatar, findsNothing);
      await restored.signOut();
      await tester.pumpAndSettle();
      expect(google.signedOut, isTrue);
      expect(avatar, findsNothing);
      expect(
        storage.values.keys.where((k) => k.startsWith('session:')),
        isEmpty,
      );
    },
  );

  test('Google registration rejection leaves the session signed out', () async {
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        if (request.url.host == 'openidconnect.googleapis.com') {
          return http.Response(
            '{"sub":"99","email":"viewer@example.com","email_verified":true}',
            200,
          );
        }
        expect(jsonDecode(request.body)['nickname'], 'viewer');
        return response(null, code: 401, message: 'Sign-in rejected');
      }),
    );
    final store = AccountStore(api: api);
    addTearDown(store.dispose);
    addTearDown(api.dispose);
    final profile = await requestGoogleProfile(api.client);
    await expectLater(
      store.loginGoogle(profile!),
      throwsA(isA<ApiException>()),
    );
    expect(store.signedIn, isFalse);
    expect(store.user, isNull);
  });

  test('unverified Google email never reaches registration', () async {
    final requests = <http.Request>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          '{"sub":"1","email":"a@example.com","email_verified":false}',
          200,
        );
      }),
    );
    addTearDown(api.dispose);
    await expectLater(
      requestGoogleProfile(api.client),
      throwsA(isA<ApiException>()),
    );
    expect(requests, hasLength(1));
  });
}
