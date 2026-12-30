import 'dart:io';
import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:reelmax/src/library_guest.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:reelmax/src/account_state.dart';
import 'package:reelmax/src/api.dart';
import 'package:reelmax/src/auth.dart';
import 'package:reelmax/src/live_catalog.dart';
import 'api_test.dart' show MemorySessionStorage, response;
import 'support/poppins.dart';

void main() {
  testWidgets(
    'library indicator retargets while older requests are in flight',
    (tester) async {
      await loadPoppins();
      var saved = Completer<http.Response>();
      final liked = Completer<http.Response>();
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((request) {
          return request.url.path.endsWith('myLikeList')
              ? liked.future
              : saved.future;
        }),
      );
      await api.setToken('test-token');
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            home: LiveListPage(
              title: 'List',
              path: 'skit/myCollectList',
              library: true,
              openDetail: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      double line() =>
          tester.getCenter(find.byKey(const ValueKey('library-indicator'))).dx;
      double center(String name) => tester.getCenter(find.text(name)).dx;
      expect(line(), closeTo(center('Collect'), 1));
      await tester.tap(find.text('Liked'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final middle = line();
      expect(middle, greaterThan(center('Collect')));
      expect(middle, lessThan(center('Liked')));
      await tester.tap(find.text('History'));
      await tester.pump();
      expect(line(), closeTo(middle, .1));
      await tester.pump(const Duration(milliseconds: 230));
      expect(line(), closeTo(center('History'), 1));
      liked.complete(response([]));
      saved.complete(response([]));
      await tester.pumpAndSettle();
      expect(find.text('No watch history yet'), findsOneWidget);
      expect(line(), closeTo(center('History'), 1));
      saved = Completer<http.Response>();
      await tester.tap(find.text('Collect'));
      await tester.pump();
      saved.complete(
        response([
          {'id': 12, 'name': 'Visible while refreshing'},
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Visible while refreshing'), findsOneWidget);
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      saved = Completer<http.Response>();
      await tester.tap(find.text('Collect'));
      await tester.pump();
      expect(find.text('Visible while refreshing'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      saved.complete(response([]));
      await tester.pumpAndSettle();
      expect(find.text('Visible while refreshing'), findsNothing);
      expect(find.text('No saved stories yet'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'loading and empty library states are centered in remaining space',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final pending = Completer<http.Response>();
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) => pending.future),
      );
      api.token = 'test-token';
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        AccountScope(
          store: account,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: LiveListPage(
              title: 'List',
              path: 'skit/myCollectList',
              library: true,
              openDetail: (_) {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      void checkCenter() {
        final area = tester.getCenter(find.byType(LibraryStatus));
        final content = tester.getCenter(
          find.byKey(const ValueKey('library-status-content')),
        );
        expect(content.dx, closeTo(area.dx, 1));
        expect(content.dy, closeTo(area.dy, 1));
      }

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      checkCenter();
      pending.complete(response([]));
      await tester.pumpAndSettle();
      expect(find.text('No saved stories yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('list-edit')), findsNothing);
      final center = tester.getCenter(find.byType(LibraryStatus));
      expect(find.text('No results yet.'), findsNothing);
      checkCenter();
      await tester.ensureVisible(find.text('Liked'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Liked'));
      await tester.pumpAndSettle();
      expect(find.text('No liked stories yet'), findsOneWidget);
      expect(tester.getCenter(find.byType(LibraryStatus)), center);
      checkCenter();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );

  testWidgets(
    'guest library has one sign-in invitation and no private requests',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await loadPoppins();
      await (FontLoader(
            'Commissioner',
          )..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf')))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      var requests = 0;
      final api = SkitApi(
        storage: MemorySessionStorage(),
        client: MockClient((r) async {
          requests++;
          return response([]);
        }),
      );
      final account = AccountStore(api: api);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('capture'),
          child: AccountScope(
            store: account,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData.dark(),
              home: LiveListPage(
                title: 'List',
                path: 'skit/myCollectList',
                library: true,
                openDetail: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, 0);
      expect(find.text('No results yet.'), findsNothing);
      void checkInvitation(String title) {
        final buttonX = tester
            .getCenter(find.text('Sign in / Create account'))
            .dx;
        expect(tester.getCenter(find.text(title)).dx, closeTo(buttonX, .5));
        expect(
          tester.getCenter(find.textContaining('Sign in to ')).dx,
          closeTo(buttonX, .5),
        );
      }

      checkInvitation('Your next favorite, saved.');
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('capture')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.5);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/verification/library-guest.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await tester.ensureVisible(find.text('Liked'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Liked'));
      await tester.pumpAndSettle();
      checkInvitation('Keep your favorites close.');
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpAndSettle();
      final tabs = find.text('History');
      final origin = tester.getTopLeft(tabs);
      for (final label in ['History', 'Collect', 'Liked']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(tabs), origin);
        expect(
          tester.widget<Text>(find.text(label)).style?.fontFamily,
          'Poppins',
        );
        if (label != 'History') {
          final button = find.text('Sign in / Create account');
          expect(tester.getCenter(button).dy + 25, lessThan(640 - 80));
        }
      }
      expect(requests, 0);
      await tester.tap(find.text('Sign in / Create account'));
      await tester.pumpAndSettle();
      expect(find.byType(AuthPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      account.dispose();
      api.dispose();
    },
  );
}
