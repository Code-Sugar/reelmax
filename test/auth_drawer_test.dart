import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/auth.dart';
import 'package:reelmax/src/design.dart';
import 'package:reelmax/src/live_account.dart';
import 'package:reelmax/src/profile.dart';
import 'api_test.dart' show MemorySessionStorage;

void main() {
  testWidgets(
    'protected actions share a drawer and resume only after sign in',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await (FontLoader(
            'Commissioner',
          )..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf')))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      final account = AccountStore();
      var resumed = 0;
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: RepaintBoundary(
            key: const ValueKey('drawer-capture'),
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      final results = await Future.wait([
                        requireAccount(context),
                        requireAccount(context),
                      ]);
                      resumed += results.where((signedIn) => signedIn).length;
                    },
                    child: const Text('Collect'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Collect'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      final drawer = find.byKey(const ValueKey('login-drawer'));
      final entering = tester.getTopLeft(drawer).dy;
      await tester.pumpAndSettle();
      final opened = tester.getTopLeft(drawer).dy;
      expect(entering, greaterThan(opened));
      expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('drawer-capture')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/verification/login-drawer.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      expect(
        tester.getRect(find.byKey(const ValueKey('login-drawer'))).top,
        greaterThan(0),
      );
      await tester.tap(
        find.byWidgetPredicate((w) => w is CircleControl && w.label == 'Close'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(drawer).dy, greaterThan(opened));
      await tester.pumpAndSettle();
      expect(resumed, 0);
      await tester.tap(find.text('Collect'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('auth-email')),
        'drawer@example.com',
      );
      expect(find.byKey(const ValueKey('auth-password')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('auth-submit')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('auth-password')),
        'password123',
      );
      await tester.enterText(
        find.byKey(const ValueKey('auth-confirm')),
        'password123',
      );
      await tester.ensureVisible(find.byKey(const ValueKey('auth-submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auth-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('login-drawer')), findsNothing);
      expect(account.signedIn, isTrue);
      expect(resumed, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
    },
  );

  testWidgets(
    'drawer forms fit a narrow phone with keyboard and recovery stays inside',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });
      final account = AccountStore();
      account.signIn('existing@example.com');
      await account.signOut();
      await tester.pumpWidget(
        AccountScope(
          store: account,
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
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('auth-email')),
        'new@example.com',
      );
      await tester.tap(find.byKey(const ValueKey('auth-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auth-confirm')), findsOneWidget);
      expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('auth-switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auth-switch')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('auth-email')),
        'existing@example.com',
      );
      await tester.tap(find.byKey(const ValueKey('auth-submit')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('auth-forgot')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auth-forgot')));
      await tester.pumpAndSettle();
      expect(find.text('Forgot your password?'), findsOneWidget);
      expect(find.byKey(const ValueKey('login-drawer')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      account.dispose();
    },
  );

  testWidgets(
    'profile gates private actions and keeps guest pages accessible',
    (tester) async {
      final api = SkitApi(storage: MemorySessionStorage());
      addTearDown(api.dispose);
      final account = AccountStore(api: api);
      addTearDown(account.dispose);
      final destinations = <Widget>[];
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: ProfilePage(
              openPage: (page) async => destinations.add(page),
              openSearch: () {},
            ),
          ),
        ),
      );
      Future<void> tapRow(String title) async {
        final row = find.text(title);
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
      }

      final drawer = find.byKey(const ValueKey('login-drawer'));
      for (final title in [
        'Top up',
        'Orders',
        'Coin history',
        'Account settings',
        'My subscriptions',
      ]) {
        await tapRow(title);
        expect(drawer, findsOneWidget, reason: title);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(drawer, findsNothing);
        expect(destinations, isEmpty);
      }
      await tapRow('Language');
      await tapRow('Help & feedback');
      expect(destinations, [isA<LanguagePage>(), isA<LiveFeedback>()]);
      destinations.clear();
      await tapRow('My subscriptions');
      await api.setToken('test-session');
      Navigator.of(tester.element(drawer)).pop();
      await tester.pumpAndSettle();
      expect(destinations, [isA<LiveSubscriptions>()]);
      await tapRow('Account settings');
      expect(drawer, findsNothing);
      expect(destinations.last, isA<LiveAccountSettings>());
    },
  );

  testWidgets('the whole guest profile header opens the full login page', (
    tester,
  ) async {
    final account = AccountStore();
    final destinations = <Widget>[];
    await tester.pumpWidget(
      AccountScope(
        store: account,
        child: MaterialApp(
          home: Scaffold(
            body: ProfilePage(
              openPage: (page) async => destinations.add(page),
              openSearch: () {},
            ),
          ),
        ),
      ),
    );
    final name = find.byKey(const ValueKey('profile-name'));
    final signIn = find.byKey(const ValueKey('profile-sign-in'));
    for (final point in [
      tester.getCenter(find.byIcon(Icons.person_outline_rounded)),
      tester.getCenter(name),
      tester.getCenter(find.text('Sign in / Create account')),
      tester.getCenter(
        find.descendant(
          of: signIn,
          matching: find.byIcon(Icons.arrow_forward_rounded),
        ),
      ),
      tester.getRect(name).centerLeft - const Offset(8, 0),
      tester.getRect(signIn).centerRight - const Offset(4, 0),
    ]) {
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(destinations, hasLength(1), reason: 'Tap at $point');
      expect((destinations.single as AuthPage).drawer, isFalse);
      destinations.clear();
    }
    account.signIn('viewer@example.com');
    await tester.pumpAndSettle();
    expect(signIn, findsNothing);
    await tester.tap(name);
    expect(destinations, isEmpty);
    account.restoring = true;
    await account.signOut();
    await tester.pumpAndSettle();
    expect(find.text('Restoring account…'), findsOneWidget);
    await tester.tap(name);
    expect(destinations, isEmpty);
    await tester.pumpWidget(const SizedBox());
    account.dispose();
  });
}
