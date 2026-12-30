import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'design.dart';
import 'data.dart';
import 'localization.dart';
import 'poster.dart';

// These bundled posters include transparent margins around the artwork.
double catalogPosterScale(String asset) => switch (asset) {
  'poster-obsession.png' => 1.22,
  'poster-then-you-run.png' => 1.48,
  'poster-horror.png' => 1.18,
  _ => 1,
};

class RecommendationCard extends StatelessWidget {
  const RecommendationCard({
    super.key,
    required this.title,
    required this.posters,
  });

  final String title;
  final List<Widget> posters;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Design units for the 335-wide card. The posters extend below the panel.
      final unit = constraints.maxWidth / 335;
      return Padding(
        padding: EdgeInsets.only(bottom: 16 * unit),
        child: Stack(
          children: [
            Positioned.fill(
              bottom: 52 * unit,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(20 * unit),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x66000000),
                      blurRadius: 26,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20 * unit),
                  child: ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, .1, .48],
                      colors: [
                        Color(0xff303913),
                        Color(0xff394415),
                        Color(0xff000000),
                      ],
                    ).createShader(bounds),
                    child: Stack(
                      children: [
                        Positioned(
                          top: -37 * unit,
                          left: 158 * unit,
                          child: ExcludeSemantics(
                            child: Text(
                              'Reel',
                              textScaler: TextScaler.noScaling,
                              style: type(
                                140 * unit,
                                weight: 900,
                                slant: -10,
                                height: .9,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.all(15 * unit),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: 39 * unit),
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: poppins(
                        14 * unit,
                        weight: FontWeight.w500,
                        height: 16 / 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 10 * unit,
                  children: [
                    for (final poster in posters)
                      SizedBox(
                        width: 89 * unit,
                        height: 133 * unit,
                        child: poster,
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class CategoryPage extends StatefulWidget {
  const CategoryPage({
    super.key,
    required this.openDetail,
    this.openPoster,
    this.sections = const {},
    this.content,
    this.modules,
  });
  final ValueChanged<DramaInfo> openDetail;
  final OpenPoster? openPoster;
  final Map<String, List<DramaInfo>> sections;
  final Widget? content;
  final Widget? modules;
  @override
  State<CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends State<CategoryPage> {
  String genre = 'Fantasy';
  final cinema = ScrollController();
  @override
  void dispose() {
    cinema.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth - 40;
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xff101412),
              Color(0xff171c1a),
              Color(0xff1c211f),
              Color(0xff292929),
            ],
            stops: [0, .5, .8, 1],
          ),
        ),
        child: CategoryAtmosphere(
          child: CustomScrollView(
            key: const ValueKey('category-scroll'),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: StickyHeader(
                  blurAtRest: false,
                  height: pageTop(context) + 49,
                  idleColor: Colors.transparent,
                  child: Padding(
                    padding: EdgeInsets.only(top: pageTop(context)),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Text(
                        'Reel Max',
                        style: type(24, weight: 800, slant: -8, spacing: -1.08),
                      ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Container(
                  constraints: widget.content == null
                      ? const BoxConstraints(minHeight: 1821)
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 9, 20, 0),
                    child:
                        widget.content ??
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _heading('History', null),
                            const SizedBox(height: 7),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (var i = 0; i < 3; i++) ...[
                                  if (i > 0) const SizedBox(width: 12),
                                  Expanded(
                                    child: _smallPoster(
                                      [
                                        'history-fight-club.png',
                                        'history-fashion.png',
                                        'history-crowd.png',
                                      ][i],
                                      history: true,
                                      progress: [.39, .41, .38][i],
                                      alignment: i == 1
                                          ? const Alignment(0, -.3)
                                          : i == 2
                                          ? const Alignment(.06, 0)
                                          : Alignment.center,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 14),
                            Container(
                              height: 82,
                              padding: const EdgeInsets.fromLTRB(15, 15, 0, 13),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: const Color(0x1cffffff),
                                ),
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0x0effffff),
                                    Color(0x050fffff),
                                    Color(0x380e1413),
                                  ],
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr(context, 'Explore Genres'),
                                    style: type(
                                      13,
                                      weight: 650,
                                      color: const Color(0x99ebebed),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  SizedBox(
                                    height: 27,
                                    child: ListView.separated(
                                      scrollDirection: Axis.horizontal,
                                      padding: const EdgeInsets.only(right: 15),
                                      itemCount: 5,
                                      separatorBuilder: (_, _) =>
                                          const SizedBox(width: 8),
                                      itemBuilder: (_, i) {
                                        final name = [
                                          'All',
                                          'Fantasy',
                                          'Action',
                                          'Romance',
                                          'Sci-Fi',
                                        ][i];
                                        return Pressable(
                                          label: name,
                                          selected: genre == name,
                                          onTap: () {
                                            setState(() => genre = name);
                                          },
                                          child: AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 360,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 13,
                                            ),
                                            decoration: BoxDecoration(
                                              color: genre == name
                                                  ? Colors.white
                                                  : const Color(0x17ffffff),
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                            child: Center(
                                              child: Text(
                                                tr(context, name),
                                                style: type(
                                                  12,
                                                  weight: 500,
                                                  color: genre == name
                                                      ? const Color(0xff1f2021)
                                                      : const Color(0xfff3f3f4),
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 39),
                            RecommendationCard(
                              title: tr(
                                context,
                                "Don't You Know What To Watch\nTonight?",
                                '不知道今晚看什么？',
                              ),
                              posters: [
                                _poster(
                                  'poster-love-scout.png',
                                  'Love Scout',
                                  scale: 1,
                                ),
                                _poster(
                                  'poster-one-of-them-days.png',
                                  'One of Them Days',
                                  scale: 1,
                                ),
                                _poster('poster-steve.png', 'Steve', scale: 1),
                              ],
                            ),
                            Pressable(
                              onTap: null,
                              child: Glass(
                                height: 42,
                                radius: 9,
                                borderOpacity: .38,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      "See More Content You're Interested In",
                                      style: poppins(
                                        12,
                                        weight: FontWeight.w500,
                                        height: 16 / 12,
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right, size: 16),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 29),
                            _heading('Hot New', null),
                            const SizedBox(height: 9),
                            SizedBox(
                              height: width * 246 / 335,
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 124,
                                    child: _poster(
                                      'poster-obsession.png',
                                      'Obsession',
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    flex: 100,
                                    child: Column(
                                      children: [
                                        Expanded(
                                          child: _poster(
                                            'poster-then-you-run.png',
                                            'Then You Run',
                                          ),
                                        ),
                                        const SizedBox(height: 11),
                                        Expanded(
                                          child: _poster(
                                            'poster-horror.png',
                                            'The Best Horror Movie',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 29),
                            _heading('Popular Today', null),
                            const SizedBox(height: 11),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final file in [
                                  'poster-film-yourself.png',
                                  'poster-agent-husband.png',
                                  'poster-john-wick.png',
                                ]) ...[
                                  if (file != 'poster-film-yourself.png')
                                    const SizedBox(width: 12),
                                  Expanded(child: _smallPoster(file)),
                                ],
                              ],
                            ),
                            const SizedBox(height: 28),
                            _heading('Today In Cinemas', () {
                              final max = cinema.position.maxScrollExtent;
                              cinema.animateTo(
                                cinema.offset >= max - 8
                                    ? 0
                                    : (cinema.offset +
                                              (width + 20) * .69014 +
                                              15)
                                          .clamp(0, max),
                                duration: motion,
                                curve: arrive,
                              );
                            }),
                            const SizedBox(height: 11),
                            SizedBox(
                              height: (width + 20) * .69014 * 331 / 245,
                              child: OverflowBox(
                                alignment: Alignment.centerLeft,
                                maxWidth: width + 20,
                                child: ListView.separated(
                                  key: const ValueKey('cinema-scroll'),
                                  controller: cinema,
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.only(right: 20),
                                  itemCount: 4,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 15),
                                  itemBuilder: (_, i) => SizedBox(
                                    width: (width + 20) * .69014,
                                    child: _poster(
                                      [
                                        'poster-chosen-one.png',
                                        'poster-greendale.png',
                                        'euphoria-cover.png',
                                        'fight-club-cover.jpg',
                                      ][i],
                                      [
                                        'The Chosen One',
                                        'Greendale',
                                        'Euphoria',
                                        'Fight Club',
                                      ][i],
                                      scale: 1.02,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 30),
                            _heading('Today In Cinemas', null),
                            const SizedBox(height: 12),
                            Pressable(
                              label: 'Unlimited Drama',
                              onTap: () => widget.openDetail(
                                const DramaInfo(
                                  title: 'Unlimited Drama',
                                  image: 'unlimited-drama-art.png',
                                ),
                              ),
                              child: AspectRatio(
                                aspectRatio: 335 / 128,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(20),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      const Art(
                                        'unlimited-drama-art.png',
                                        scale: 1.008,
                                      ),
                                      Positioned(
                                        top: 23,
                                        left: 15,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'UNLIMITED',
                                              style: poppins(
                                                24,
                                                weight: FontWeight.w700,
                                                color: const Color(0xffb9b9bb),
                                              ),
                                            ),
                                            Text(
                                              'DRAMA',
                                              style: poppins(
                                                24,
                                                weight: FontWeight.w700,
                                              ),
                                            ),
                                            const SizedBox(height: 9),
                                            Container(
                                              width: 124,
                                              height: 28,
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(99),
                                                gradient: const LinearGradient(
                                                  colors: [
                                                    Color(0xfff3f4f5),
                                                    Color(0xffcfd3d5),
                                                  ],
                                                ),
                                              ),
                                              child: Center(
                                                child: Text(
                                                  'Play',
                                                  style: playLabel(12),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 108),
                          ],
                        ),
                  ),
                ),
              ),
              if (widget.modules case final modules?)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    0,
                    20,
                    62 + math.max(18.0, MediaQuery.paddingOf(context).bottom),
                  ),
                  sliver: modules,
                ),
            ],
          ),
        ),
      );
    },
  );
  Widget _heading(String text, VoidCallback? onTap) => SizedBox(
    height: 37,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          tr(context, text),
          style: poppins(20, weight: FontWeight.w700, height: 1.1),
        ),
        CircleControl(
          label: 'View all $text',
          onTap: onTap,
          size: 37,
          child: const Icon(Icons.chevron_right, size: 19),
        ),
      ],
    ),
  );
  Widget _poster(String asset, String title, {double? scale}) {
    final posterScale = scale ?? catalogPosterScale(asset);
    final slot = switch (asset) {
      'poster-love-scout.png' => ('recommendations', 0),
      'poster-one-of-them-days.png' => ('recommendations', 1),
      'poster-steve.png' => ('recommendations', 2),
      'poster-obsession.png' => ('hot new', 0),
      'poster-then-you-run.png' => ('hot new', 1),
      'poster-horror.png' => ('hot new', 2),
      'poster-chosen-one.png' => ('today in cinemas', 0),
      'poster-greendale.png' => ('today in cinemas', 1),
      'euphoria-cover.png' => ('today in cinemas', 2),
      'fight-club-cover.jpg' => ('today in cinemas', 3),
      _ => ('', 0),
    };
    final rows = widget.sections[slot.$1] ?? const <DramaInfo>[];
    final remote = rows.length > slot.$2 ? rows[slot.$2] : null;
    final link = PosterLink(
      context,
      remote ?? DramaInfo(title: title, image: asset, posterScale: posterScale),
      slot,
      openDetail: widget.openDetail,
      openPoster: widget.openPoster,
    );
    return Pressable(
      label: remote?.title ?? title,
      onTap: link.open,
      child: SizedBox.expand(
        child: link.wrap(
          Art(
            remote?.image.isNotEmpty == true ? remote!.image : asset,
            scale: remote == null ? posterScale : 1,
            radius: 10,
            previewFromCache: true,
          ),
        ),
      ),
    );
  }

  Widget _smallPoster(
    String asset, {
    bool history = false,
    double progress = .4,
    Alignment alignment = Alignment.center,
  }) {
    final link = PosterLink(
      context,
      DramaInfo(title: 'My Sister Covets', image: asset, genre: 'Romance'),
      ('small', history, asset),
      openDetail: widget.openDetail,
      openPoster: widget.openPoster,
    );
    return Pressable(
      key: ValueKey('category-$asset'),
      label: 'Open My Sister Covets',
      onTap: link.open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 104 / (history ? 151 : 152),
            child: link.wrap(
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Art(
                      asset,
                      alignment: alignment,
                      scale: 1.035,
                      previewFromCache: true,
                    ),
                    if (history)
                      Center(
                        child: Glass(
                          width: 33,
                          height: 33,
                          borderOpacity: .34,
                          child: const Center(
                            child: Icon(Icons.play_arrow_rounded, size: 18),
                          ),
                        ),
                      ),
                    if (history)
                      Positioned(
                        left: 6,
                        right: 6,
                        bottom: 6,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: progress),
                            duration: const Duration(milliseconds: 1080),
                            curve: arrive,
                            builder: (_, value, _) => LinearProgressIndicator(
                              value: value,
                              minHeight: 4,
                              color: Colors.white,
                              backgroundColor: const Color(0x5c1f2424),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'My Sister Covets',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: poppins(12, weight: FontWeight.w500, height: 16 / 12),
          ),
          const SizedBox(height: 2),
          Text(
            'Romance',
            style: poppins(10, height: 1.2, color: const Color(0x87e6e6e8)),
          ),
        ],
      ),
    );
  }
}

/// Continuous ambient light behind both the header and catalogue content.
class CategoryAtmosphere extends StatelessWidget {
  const CategoryAtmosphere({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: 560,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(.38, -.9),
                radius: .8,
                colors: [Color(0x6b6a4c2a), Colors.transparent],
                stops: [0, .72],
              ),
            ),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(-.94, -.1),
                  radius: 1.1,
                  colors: [Color(0xe0192c22), Colors.transparent],
                  stops: [0, .72],
                ),
              ),
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(.78, .55),
                    radius: .9,
                    colors: [Color(0x94274641), Colors.transparent],
                    stops: [0, .74],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      child,
    ],
  );
}
