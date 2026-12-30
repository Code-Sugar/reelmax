import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/live_account.dart';

import 'api_test.dart' show MemorySessionStorage, response;

void main() {
  testWidgets('account deletion keeps the spinner centered in the pill', (
    tester,
  ) async {
    final pending = Completer<void>();
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        expect(request.url.path, endsWith('/user/deleteAccount'));
        await pending.future;
        return response(true);
      }),
    );
    final store = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await api.setToken('test-session');
    await api.saveProfile({
      'id': 42,
      'bindEmail': 'test@example.com',
    }, 'test-session');
    await store.prepareSession();
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: MaterialApp(
          initialRoute: '/settings',
          routes: {
            '/': (_) => const SizedBox(),
            '/settings': (_) => const LiveAccountSettings(),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.byKey(const ValueKey('settings-delete-account'));
    final rect = tester.getRect(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('delete-account-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getRect(entry), rect);
    expect(
      tester.getCenter(find.byType(CircularProgressIndicator)),
      rect.center,
    );
    pending.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('email binding and delete confirmation stay distinct', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path.endsWith('/user/info')) {
          return response({'id': 42, 'email': 'viewer@example.com'});
        }
        return response(true);
      }),
    );
    final store = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await api.setToken('test-session');
    await api.saveProfile({
      'id': 42,
      'type': 'Google',
      'email': 'google@example.com',
      'bindEmail': '  ',
    }, 'test-session');
    await store.prepareSession();
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: MaterialApp(
          initialRoute: '/settings',
          routes: {
            '/': (_) => const SizedBox(),
            '/settings': (_) => const LiveAccountSettings(),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final fields = find.byType(TextFormField);
    expect(
      find.descendant(of: fields.last, matching: find.text('Send code')),
      findsOneWidget,
    );
    final entry = find.byKey(const ValueKey('settings-delete-account'));
    await tester.ensureVisible(entry);
    final button = tester.getRect(entry);
    expect(button.width, lessThan(tester.getSize(fields.first).width));
    expect(button.center.dx, tester.getCenter(find.text('Save')).dx);
    expect(button.height, greaterThanOrEqualTo(48));
    await tester.tapAt(button.centerRight - const Offset(12, 0));
    await tester.pumpAndSettle();
    expect(find.text('Delete account?'), findsOneWidget);
    final keep = tester.getRect(
      find.byKey(const ValueKey('delete-account-cancel')),
    );
    final remove = tester.getRect(
      find.byKey(const ValueKey('delete-account-confirm')),
    );
    expect(keep.size, remove.size);
    expect(keep.top, remove.top);
    expect(keep.right, lessThan(remove.left));
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.text('Delete account?'), findsNothing);
    await tap('Delete account');
    await tap('Keep account');
    expect(store.signedIn, isTrue);
    expect(requests, isEmpty);
    await tap('Send code');
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(requests, isEmpty);

    await tester.enterText(fields.first, 'viewer@example.com');
    await tap('Send code');
    expect(requests.single.url, api.base.resolve('user/sendVerifyCode'));
    expect(find.text('Resend'), findsOneWidget);
    await tester.enterText(fields.first, 'other@example.com');
    await tester.pump();
    expect(find.text('Send code'), findsOneWidget);
    await tester.enterText(fields.first, 'viewer@example.com');
    await tap('Save');
    expect(find.text('Please enter the verification code.'), findsOneWidget);
    expect(requests, hasLength(1));
    await tester.enterText(fields.last, '012345');
    await tester.pump();
    await tap('Save');
    expect(requests[1].url, api.base.resolve('user/bindEmail'));
    expect(jsonDecode(requests[1].body), {
      'email': 'viewer@example.com',
      'code': '012345',
    });
    expect(store.user?.email, 'viewer@example.com');
    expect(store.user?.boundEmail, 'viewer@example.com');
    expect((await api.readProfile())?['bindEmail'], 'viewer@example.com');
    expect(find.byType(LiveAccountSettings), findsNothing);
    await store.refreshProfile();
    expect(store.user?.boundEmail, 'viewer@example.com');
  });

  testWidgets('missing binding is fetched once and restored offline', (
    tester,
  ) async {
    final storage = MemorySessionStorage();
    const email = 'linked@example.com';
    var requests = 0;
    final api = SkitApi(
      storage: storage,
      client: MockClient((request) async {
        expect(request.url.path, endsWith('/user/info'));
        requests++;
        return response({
          'id': 42,
          'email': 'google@example.com',
          'bindEmail': ' $email ',
        });
      }),
    );
    addTearDown(api.dispose);
    await api.setToken('test-session');
    await api.saveProfile({
      'id': 42,
      'email': 'google@example.com',
    }, 'test-session');
    for (var visit = 0; visit < 2; visit++) {
      final store = AccountStore(api: api);
      addTearDown(store.dispose);
      await store.prepareSession();
      await tester.pumpWidget(
        AccountScope(
          key: ValueKey(visit),
          store: store,
          child: const MaterialApp(home: LiveAccountSettings()),
        ),
      );
      expect(find.text('Send code'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text(email), findsOneWidget);
      expect(find.text('google@example.com'), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.text('Save'), findsNothing);
      expect(find.text('Delete account'), findsOneWidget);
      expect(requests, 1);
    }
  });

  testWidgets('large text leaves room for a code with the keyboard open', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
      tester.view.resetViewInsets();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(const MaterialApp(home: LiveAccountSettings()));
    final code = find.byType(TextFormField).last;
    expect(
      tester.getTopLeft(find.text('Send code')).dy,
      greaterThan(tester.getBottomLeft(code).dy),
    );
    await tester.enterText(code, '012345');
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Save').hitTestable(), findsOneWidget);
    expect(find.text('012345'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
