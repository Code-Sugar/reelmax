import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/account_ui.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/live_account.dart';
import 'package:reelmax/src/live_store.dart';
import 'api_test.dart' show MemorySessionStorage, response;

void main() {
  Color? mailColor(WidgetTester tester) {
    final icon = find.byIcon(Icons.mail_outline_rounded);
    return tester.widget<Icon>(icon).color ??
        IconTheme.of(tester.element(icon)).color;
  }

  testWidgets(
    'feedback fits a narrow phone, validates and keeps text on retry',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
        tester.view.resetViewInsets();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await (FontLoader(
            'Commissioner',
          )..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf')))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      final requests = <http.Request>[];
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/user/info')) {
            return response({'id': 42, 'email': 'viewer@example.com'});
          }
          requests.add(request);
          if (requests.length == 1) {
            return response(null, code: 500, message: 'Please retry.');
          }
          return response(true);
        }),
      );
      final store = AccountStore(api: api);
      addTearDown(api.dispose);
      addTearDown(store.dispose);
      await api.setToken('test-session');
      await store.initialize();
      const capture = ValueKey('feedback-screen');
      await tester.pumpWidget(
        RepaintBoundary(
          key: capture,
          child: AccountScope(
            store: store,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Commissioner',
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const LiveFeedback(),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> shot(String name) async {
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('build/verification/feedback-$name.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await tester.tap(find.text('Open'));
      await shot('form');
      expect(find.text('viewer@example.com'), findsOneWidget);
      expect(mailColor(tester), accountMint);
      final send = find.text('Send feedback');
      expect(send.hitTestable(), findsOneWidget);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.text('Please describe the issue.'), findsOneWidget);
      expect(requests, isEmpty);
      final fields = find.byType(TextField);
      await tester.enterText(fields.first, 'Episode 4 freezes');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      expect(find.text('17 / 1000'), findsOneWidget);
      await tester.ensureVisible(fields.last);
      await tester.enterText(fields.last, 'test@example.com');
      await store.refreshProfile();
      await tester.pumpAndSettle();
      expect(find.text('test@example.com'), findsOneWidget);
      expect(store.user?.email, 'viewer@example.com');
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.text('Please retry.'), findsOneWidget);
      expect(find.text('Episode 4 freezes'), findsOneWidget);
      await tester.ensureVisible(send);
      await tester.tap(send);
      await shot('sent');
      expect(find.text('Feedback sent'), findsOneWidget);
      expect(requests, hasLength(2));
      expect(requests.last.url, api.base.resolve('user/feedback/submit'));
      expect(requests.last.headers['Authorization'], 'test-session');
      expect(jsonDecode(requests.last.body), {
        'feedbackType': 2,
        'skitId': null,
        'dramaId': null,
        'orderId': null,
        'content': 'Episode 4 freezes',
        'contact': 'test@example.com',
      });
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(LiveFeedback), findsNothing);
      tester.view.physicalSize = const Size(320, 568);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      await tester.tap(find.text('Open'));
      await shot('narrow');
      expect(find.text('viewer@example.com'), findsOneWidget);
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await store.signOut();
      tester.view.physicalSize = const Size(360, 640);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
      expect(mailColor(tester), accountMuted);
      await tester.tap(fields.last);
      await tester.pumpAndSettle();
      expect(mailColor(tester), accountMint);
      await tester.enterText(fields.last, 'guest@example.com');
      await tester.tap(fields.first);
      await tester.pumpAndSettle();
      expect(find.text('guest@example.com'), findsOneWidget);
      expect(mailColor(tester), accountMint);
    },
  );

  Future<http.Request> submitFrom(WidgetTester tester, Widget home) async {
    final posts = <http.Request>[];
    final api = SkitApi(
      storage: MemorySessionStorage(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/payment/orderRecord/list')) {
          return response([
            {'name': 'Subscription', 'orderId': 'ORD-42'},
            {'name': 'No order number', 'orderId': ' '},
          ]);
        }
        posts.add(request);
        return response(true);
      }),
    );
    final store = AccountStore(api: api);
    addTearDown(api.dispose);
    addTearDown(store.dispose);
    await store.initialize();
    await api.setToken('test-session');
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: MaterialApp(home: home),
      ),
    );
    await tester.pumpAndSettle();
    if (home is LiveRecordsPage) {
      expect(find.text('Order feedback'), findsNothing);
      final feedback = find.byTooltip('Order feedback');
      expect(feedback, findsOneWidget);
      await tester.tap(feedback);
      await tester.pumpAndSettle();
      expect(find.text('Order #ORD-42'), findsOneWidget);
    }
    await tester.enterText(find.byType(TextField).first, ' Details ');
    final send = find.textContaining(RegExp(r'^(Send feedback|Submit)$'));
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(posts.single.method, 'POST');
    return posts.single;
  }

  testWidgets('order feedback sends type 3 with the selected order', (
    tester,
  ) async {
    final request = await submitFrom(tester, const LiveRecordsPage());
    expect(request.url.path, endsWith('/user/feedback/submit'));
    expect(jsonDecode(request.body), {
      'feedbackType': 3,
      'skitId': null,
      'dramaId': null,
      'orderId': 'ORD-42',
      'content': 'Details',
      'contact': '',
    });
  });

  testWidgets('explicit episode feedback sends type 1 and episode IDs', (
    tester,
  ) async {
    final request = await submitFrom(
      tester,
      const LiveFeedback(
        feedbackType: LiveFeedback.typeDrama,
        skitId: 7,
        dramaId: 8,
      ),
    );
    expect(request.url.path, endsWith('/user/feedback/submit'));
    expect(jsonDecode(request.body), {
      'feedbackType': 1,
      'skitId': 7,
      'dramaId': 8,
      'orderId': null,
      'content': 'Details',
      'contact': '',
    });
  });

  testWidgets('episode reports stay on the separate report endpoint', (
    tester,
  ) async {
    final request = await submitFrom(
      tester,
      const LiveFeedback(kind: 'report', skitId: 7, dramaId: 8),
    );
    expect(request.url.path, endsWith('/user/feedback/report/drama'));
    expect(jsonDecode(request.body), {
      'skitId': 7,
      'dramaId': 8,
      'reason': 'Details',
      'content': 'Details',
      'contact': '',
      'images': '',
    });
  });

  testWidgets('refunds with an order ID remain refund requests', (
    tester,
  ) async {
    final request = await submitFrom(
      tester,
      const LiveFeedback(kind: 'refund', orderId: 'ORD-42'),
    );
    expect(request.url.path, endsWith('/payment/subscription/refund/apply'));
    expect(jsonDecode(request.body), {
      'orderId': 'ORD-42',
      'reason': 'Details',
    });
  });

  testWidgets('feedback fills a late profile and respects a cleared email', (
    tester,
  ) async {
    final store = AccountStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      AccountScope(
        store: store,
        child: const MaterialApp(home: LiveFeedback()),
      ),
    );
    final field = find.byType(TextField).last;
    final contact = tester.widget<TextField>(field).controller!;
    expect(contact.text, isEmpty);
    store.signIn('viewer@example.com');
    await tester.pump();
    expect(contact.text, 'viewer@example.com');
    await tester.enterText(field, '');
    store.signIn('viewer@example.com');
    await tester.pump();
    expect(contact.text, isEmpty);
  });
}
