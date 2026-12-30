import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelmax/src/data.dart';
import 'package:reelmax/src/detail.dart';
import 'support/poppins.dart';

void main() {
  setUp(() async {
    await loadPoppins();
    final font = FontLoader('Commissioner')
      ..addFont(rootBundle.load('assets/fonts/Commissioner-Variable.ttf'));
    await font.load();
  });

  testWidgets('remote episodes expand in a grid and keep their tap indexes', (
    tester,
  ) async {
    // Keep the header scrollable even when no recommendations are returned.
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    int? playedIndex;
    await tester.pumpWidget(
      MaterialApp(
        home: DetailPage(
          drama: const DramaInfo(
            title: 'The Abyss Queen',
            image: 'battle-of-two-cities.png',
          ),
          initialLiked: false,
          onLiked: (_) {},
          remoteEpisodes: [
            for (var i = 0; i < 9; i++) {'id': i + 1, 'needPay': i > 2 ? 1 : 0},
          ],
          playEpisode: (index) async => playedIndex = index,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final header = find
        .descendant(
          of: find.byType(SliverPersistentHeader),
          matching: find.byType(ClipRect),
        )
        .first;
    final fullHeight = tester.getSize(header).height;
    await tester.drag(
      find.byKey(const ValueKey('detail-scroll')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(header).height, fullHeight - 43);
    final toggle = find.byKey(const ValueKey('detail-episodes-toggle'));
    await tester.ensureVisible(toggle);
    expect(find.byKey(const ValueKey('detail-episode-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-episode-3')), findsNothing);

    final episodes = find.byKey(const ValueKey('detail-episodes'));
    final collapsedHeight = tester.getSize(episodes).height;
    await tester.tap(toggle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(episodes).height, greaterThan(collapsedHeight));
    final reveal = find.byKey(const ValueKey('detail-episodes-reveal'));
    final fade = tester.widget<FadeTransition>(
      find.descendant(of: reveal, matching: find.byType(FadeTransition)),
    );
    final slide = tester.widget<SlideTransition>(
      find.descendant(of: reveal, matching: find.byType(SlideTransition)),
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    expect(slide.position.value.dy, lessThan(0));
    await tester.pumpAndSettle();
    final expandedHeight = tester.getSize(episodes).height;
    expect(find.byKey(const ValueKey('detail-episode-8')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('detail-episode-8')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-episode-8')));
    expect(playedIndex, 8);

    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(episodes).height, lessThan(expandedHeight));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-episode-3')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
