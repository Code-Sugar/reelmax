import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/auth.dart';
import 'package:reelmax/src/design.dart';
import 'package:reelmax/src/localization.dart';
import 'api_test.dart' show MemorySessionStorage, response;

void main() {
  Future<void> openAuth(
    WidgetTester tester,
    AccountStore store,
    bool drawer,
  ) async {
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  if (drawer) {
                    showLoginDrawer(context);
                  } else {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const AuthPage()),
                    );
                  }
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  test(
    'only an existing third-party account with no password needs setup',
    () async {
      Json data = {};
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((_) async => response(data)),
      );
      final store = AccountStore(api: api);
      addTearDown(api.dispose);
      addTearDown(store.dispose);
      Future<EmailAccountStatus> check() =>
          store.checkEmailStatus('test@example.com');
      data = {'status': '1', 'isThirdParty': '1', 'isBindPassword': '0'};
      expect(await check(), EmailAccountStatus.needsPassword);
      data = {'status': 1, 'isThirdParty': 1, 'isBindPassword': 1};
      expect(await check(), EmailAccountStatus.registered);
      data = {'status': 1, 'isThirdParty': 0, 'isBindPassword': 0};
      expect(await check(), EmailAccountStatus.registered);
      data = {'status': 1, 'isThirdParty': 1};
      expect(await check(), EmailAccountStatus.registered);
      data = {'status': 0, 'isThirdParty': 1, 'isBindPassword': 0};
      expect(await check(), EmailAccountStatus.unregistered);
      data = {'isThirdParty': 1, 'isBindPassword': 0};
      await expectLater(check(), throwsA(isA<ApiException>()));
    },
  );

  testWidgets('recovery returns to login unless the email changed', (
    tester,
  ) async {
    final store = AccountStore();
    addTearDown(store.dispose);
    store.signIn('viewer@example.com');
    await store.signOut();
    await openAuth(tester, store, false);
    final email = find.byKey(const ValueKey('auth-email'));
    final forgot = find.byKey(const ValueKey('auth-forgot'));
    final submit = find.byKey(const ValueKey('auth-submit'));
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await tester.enterText(email, 'viewer@example.com');
    await tester.tap(submit);
    await tester.pumpAndSettle();
    await tester.tap(forgot);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('auth-code')), findsOneWidget);
    expect(find.text('Resend'), findsNothing);
    await back();
    expect(find.text('Forgot your password?'), findsOneWidget);
    await back();
    expect(find.text('Welcome back.'), findsOneWidget);
    await tester.tap(forgot);
    await tester.pumpAndSettle();
    await tester.enterText(email, 'other@example.com');
    await back();
    expect(find.text('Welcome to Reel Max.'), findsOneWidget);
    expect(find.text('other@example.com'), findsOneWidget);
    expect(find.byKey(const ValueKey('auth-password')), findsNothing);
  });

  testWidgets(
    'recovery resends without validating passwords and allows retry',
    (tester) async {
      var sends = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/checkEmailExists')) {
            return response({'status': 1});
          }
          expect(request.url.path, endsWith('/user/sendVerifyCode'));
          expect(jsonDecode(request.body), {'email': 'changed@example.com'});
          if (++sends == 2) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return response(null, code: 429, message: 'Try again later.');
          }
          return response(null);
        }),
      );
      final store = AccountStore(api: api);
      addTearDown(api.dispose);
      addTearDown(store.dispose);
      await openAuth(tester, store, false);
      Finder field(String id) => find.byKey(ValueKey('auth-$id'));
      await tester.enterText(field('email'), 'viewer@example.com');
      await tester.tap(field('submit'));
      await tester.pumpAndSettle();
      await tester.tap(field('forgot'));
      await tester.pumpAndSettle();
      await tester.enterText(field('email'), 'changed@example.com');
      await tester.tap(field('submit'));
      await tester.pumpAndSettle();
      await tester.enterText(field('code'), '000000');
      await tester.tap(find.text('Resend'));
      await tester.tap(find.text('Resend'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();
      expect(sends, 2);
      expect(find.text('Try again later.'), findsOneWidget);
      expect(find.text('000000'), findsOneWidget);
      await tester.tap(find.text('Resend'));
      await tester.pumpAndSettle();
      expect(sends, 3);
      expect(find.text('000000'), findsNothing);
      expect(find.text('Try again later.'), findsNothing);
      expect(find.text('Code sent. Check your inbox.'), findsOneWidget);
      expect(find.text('Reset password'), findsOneWidget);
      expect(find.text('Use at least 8 characters.'), findsNothing);
    },
  );

  for (final drawer in [false, true]) {
    testWidgets(
      '${drawer ? 'drawer' : 'page'} backs up one password setup step at a time',
      (tester) async {
        const email = 'third-party@example.com';
        final calls = <String>[];
        final api = SkitApi(
          storage: MemorySessionStorage(),
          client: MockClient((r) async {
            calls.add(r.url.pathSegments.last);
            return response({
              'status': 1,
              'isThirdParty': 1,
              'isBindPassword': 0,
            });
          }),
        );
        final store = AccountStore(api: api);
        addTearDown(api.dispose);
        addTearDown(store.dispose);
        await openAuth(tester, store, drawer);
        final submit = find.byKey(const ValueKey('auth-submit'));
        final back = find.byWidgetPredicate(
          (w) => w is CircleControl && w.label == 'Back',
        );
        await tester.enterText(find.byKey(const ValueKey('auth-email')), email);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(find.text('Choose a password'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('auth-code')),
          '123456',
        );
        await tester.enterText(
          find.byKey(const ValueKey('auth-password')),
          'secret123',
        );
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(find.text('Send verification code'), findsOneWidget);
        expect(find.text(email), findsOneWidget);
        expect(calls, ['checkEmailExists', 'sendVerifyCode']);

        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(find.text('Choose a password'), findsOneWidget);
        for (final input in tester.widgetList<EditableText>(
          find.byType(EditableText),
        )) {
          expect(input.controller.text, isEmpty);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Send verification code'), findsOneWidget);
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('auth-email')), findsOneWidget);
        expect(find.text(email), findsOneWidget);
        expect(calls, ['checkEmailExists', 'sendVerifyCode', 'sendVerifyCode']);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(AuthPage), findsNothing);
        expect(find.text('Open'), findsOneWidget);
      },
    );

    testWidgets(
      '${drawer ? 'drawer' : 'page'} verifies a third-party email before setting a password and signing in',
      (tester) async {
        const email = 'third-party@example.com';
        const password = 'new-password';
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final calls = <String>[];
        final storage = MemorySessionStorage();
        final api = SkitApi(
          storage: storage,
          client: MockClient((r) async {
            final path = r.url.pathSegments.last;
            calls.add(path);
            if (path == 'checkEmailExists') {
              expect(r.url.queryParameters['email'], email);
              return response({
                'status': 1,
                'isBindPassword': 0,
                'isThirdParty': 1,
              });
            }
            expect(r.method, 'POST');
            final body = jsonDecode(r.body) as Map;
            expect(body['email'], email);
            if (path == 'sendVerifyCode') {
              expect(body, {'email': email});
              return response(null);
            }
            expect(body['password'], password);
            if (path == 'resetEmailPassword') {
              if (body['code'] == '000000') {
                return response(null, code: 400, message: 'Invalid code');
              }
              expect(body['code'], '123456');
              return response(null);
            }
            expect(path, 'register');
            expect(body['type'], 'email');
            expect(body['accountId'], email);
            expect(body.containsKey('code'), isFalse);
            expect(body.containsKey('nickname'), isFalse);
            if (drawer && calls.where((p) => p == 'register').length == 1) {
              return response(null, code: 503, message: 'Sign in failed');
            }
            return response({
              'authorization': 'session-after-setup',
              'info': {'id': 24, 'email': email, 'nickname': 'Viewer'},
            });
          }),
        );
        final store = AccountStore(api: api);
        await openAuth(tester, store, drawer);
        Finder field(String id) => find.byKey(ValueKey('auth-$id'));
        Future<void> submit() async {
          await tester.ensureVisible(field('submit'));
          await tester.pumpAndSettle();
          await tester.tap(field('submit'));
          await tester.pumpAndSettle();
        }

        await tester.enterText(field('email'), email);
        await submit();
        expect(calls, ['checkEmailExists']);
        expect(find.text(email), findsOneWidget);
        expect(find.text('Send verification code'), findsOneWidget);
        expect(field('password'), findsNothing);
        await submit();
        expect(calls, ['checkEmailExists', 'sendVerifyCode']);
        expect(find.text('Set password and sign in'), findsOneWidget);
        await tester.enterText(field('password'), password);
        await tester.enterText(field('confirm'), password);
        if (drawer) {
          await tester.enterText(field('code'), '000000');
          await submit();
          expect(find.text('Invalid code'), findsOneWidget);
          expect(calls.last, 'resetEmailPassword');
          expect(store.signedIn, isFalse);
        }
        final resend = find.descendant(
          of: field('code'),
          matching: find.text('Resend'),
        );
        await tester.ensureVisible(resend);
        await tester.pumpAndSettle();
        await tester.tap(resend);
        await tester.pumpAndSettle();
        expect(find.text('Code sent. Check your inbox.'), findsOneWidget);
        expect(find.text('Invalid code'), findsNothing);
        expect(
          tester.widget<TextFormField>(field('code')).controller!.text,
          isEmpty,
        );
        await tester.enterText(field('code'), '123456');
        await submit();
        expect(calls, [
          'checkEmailExists',
          'sendVerifyCode',
          if (drawer) 'resetEmailPassword',
          'sendVerifyCode',
          'resetEmailPassword',
          'register',
        ]);
        if (drawer) {
          expect(store.signedIn, isFalse);
          expect(field('code'), findsNothing);
          expect(find.text(email), findsOneWidget);
          expect(find.textContaining('Sign in failed'), findsOneWidget);
          await tester.enterText(field('password'), password);
          await submit();
          expect(calls.last, 'register');
          expect(calls, hasLength(7));
        }
        expect(find.byType(AuthPage), findsNothing);
        expect(api.token, 'session-after-setup');
        expect(store.user?.id, 24);
        expect(storage.values.values.join(), isNot(contains(password)));
        await tester.pumpWidget(const SizedBox());
        store.dispose();
        api.dispose();
      },
    );

    for (final exists in [false, true]) {
      testWidgets(
        '${drawer ? 'drawer' : 'page'} checks email first and ${exists ? 'signs in' : 'registers'} through the same endpoint',
        (tester) async {
          var checks = 0, submissions = 0;
          final api = SkitApi(
            storage: MemorySessionStorage(),
            client: MockClient((r) async {
              if (r.url.path.endsWith('/checkEmailExists')) {
                checks++;
                expect(r.url.queryParameters['email'], 'viewer@example.com');
                return response({
                  'status': exists ? 1 : 0,
                  'isBindPassword': exists ? 1 : 0,
                });
              }
              expect(r.url.path, endsWith('/user/register'));
              submissions++;
              final body = jsonDecode(r.body) as Map;
              expect(body['type'], 'email');
              expect(body['accountId'], 'viewer@example.com');
              expect(body['password'], 'password123');
              expect(body.containsKey('nickname'), !exists);
              return response({
                'authorization': 'test-session',
                'info': {
                  'id': 24,
                  'email': 'viewer@example.com',
                  'nickname': 'Viewer',
                },
              });
            }),
          );
          final store = AccountStore(api: api);
          await openAuth(tester, store, drawer);
          expect(find.byKey(const ValueKey('auth-password')), findsNothing);
          expect(find.byKey(const ValueKey('auth-switch')), findsNothing);
          await tester.enterText(
            find.byKey(const ValueKey('auth-email')),
            'viewer@example.com',
          );
          await tester.ensureVisible(find.byKey(const ValueKey('auth-submit')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('auth-submit')));
          await tester.pumpAndSettle();
          expect(checks, 1);
          expect(submissions, 0);
          expect(
            find.text(exists ? 'Welcome back.' : 'Create account'),
            exists ? findsOneWidget : findsWidgets,
          );
          expect(
            find.byKey(const ValueKey('auth-confirm')),
            exists ? findsNothing : findsOneWidget,
          );
          await tester.enterText(
            find.byKey(const ValueKey('auth-password')),
            'password123',
          );
          if (!exists) {
            await tester.enterText(
              find.byKey(const ValueKey('auth-confirm')),
              'password123',
            );
          }
          await tester.ensureVisible(find.byKey(const ValueKey('auth-submit')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('auth-submit')));
          await tester.pumpAndSettle();
          expect(checks, 1);
          expect(submissions, 1);
          expect(store.signedIn, isTrue);
          expect(find.byType(AuthPage), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          store.dispose();
          api.dispose();
        },
      );
    }
  }

  testWidgets(
    'invalid email and failed checks keep the email step and show English errors',
    (tester) async {
      var checks = 0;
      final storage = MemorySessionStorage()..values['reelmax-language'] = 'zh';
      final api = SkitApi(
        storage: storage,
        client: MockClient((r) async {
          checks++;
          expect(r.headers['language'], 'en');
          return response(null, code: 500, message: '服务器异常');
        }),
      );
      final store = AccountStore(api: api);
      await store.prepareSession();
      store.setChinese(true);
      expect(store.chinese, isFalse);
      await tester.pumpWidget(
        AccountScope(
          store: store,
          child: const MaterialApp(home: Scaffold(body: AuthPage())),
        ),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('auth-submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auth-submit')));
      await tester.pumpAndSettle();
      expect(checks, 0);
      expect(find.text('Enter a valid email address.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('auth-email')),
        'viewer@example.com',
      );
      await tester.tap(find.byKey(const ValueKey('auth-submit')));
      await tester.pumpAndSettle();
      expect(checks, 1);
      expect(find.byKey(const ValueKey('auth-password')), findsNothing);
      for (final widget in tester.widgetList<Text>(find.byType(Text))) {
        expect(RegExp(r'[\u3400-\u9fff]').hasMatch(widget.data ?? ''), isFalse);
      }
      expect(tr(tester.element(find.byType(AuthPage)), 'Retry', '重试'), 'Retry');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
      api.dispose();
    },
  );
}
