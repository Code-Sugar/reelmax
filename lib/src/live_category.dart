import 'dart:async';
import 'dart:ui' show ImageFilter, TileMode;
import 'package:flutter/material.dart';
import 'account_state.dart';
import 'api.dart';
import 'category.dart';
import 'data.dart';
import 'design.dart';
import 'detail.dart' show reelRoute;
import 'live_catalog.dart' show remoteDrama, ApiProblem;
import 'live_player.dart';
import 'localization.dart';
import 'poster.dart';

class LiveCategory extends StatefulWidget {
  const LiveCategory({
    super.key,
    required this.openDetail,
    this.openPoster,
    this.onOpenHistory,
    this.preview,
  });
  final SnapshotController? preview;
  final ValueChanged<DramaInfo> openDetail;
  final OpenPoster? openPoster;
  final VoidCallback? onOpenHistory;
  @override
  State<LiveCategory> createState() => _LiveCategoryState();
}

class _LiveCategoryState extends State<LiveCategory> {
  static const initQuery = {'language': 'en', 'device': SkitApi.device};
  List<Json> groups = [];
  String? selected;
  String? identity;
  String? failure;
  bool loading = false;
  int request = 0;
  late AccountStore account;
  final cinemaControllers = <String, ScrollController>{};
  String groupKey(Json group) => '${group['id'] ?? group['title']}';

  @override
  void dispose() {
    for (final controller in cinemaControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String moduleKey(Json module) =>
      '$selected-${module['id'] ?? module['title']}';

  ScrollController cinemaController(Json module) => cinemaControllers
      .putIfAbsent(moduleKey(module), () => ScrollController());

  void advanceCinema(Json module) {
    final controller = cinemaController(module);
    if (!controller.hasClients) return;
    final position = controller.position;
    final step = position.viewportDimension * .69014 + 15;
    controller.animateTo(
      controller.offset >= position.maxScrollExtent - 8
          ? 0
          : (controller.offset + step).clamp(0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 480),
      curve: arrive,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    account = AccountScope.of(context);
    final api = account.api!;
    final next = api.catalogIdentity('skit/init', initQuery);
    if (identity != next) {
      identity = next;
      final cached = api.peekCachedGet('skit/init', initQuery);
      api.traceCatalog(
        'featured page opened: ${cached == null ? 'waiting for data' : 'using cached data'}',
      );
      if (cached == null) {
        groups = [];
        selected = null;
        unawaited(load());
      } else {
        request++;
        loading = false;
        failure = null;
        applyGroups(cached);
      }
    }
    final scope = account.historyScope;
    if (scope != null) unawaited(account.watchHistory.load(scope));
  }

  void applyGroups(dynamic result) {
    groups = objects(object(result)['init']);
    account.api!.traceCatalog('featured page displays ${groups.length} groups');
    if (!groups.any((g) => groupKey(g) == selected)) {
      selected = groups.isEmpty ? null : groupKey(groups.first);
    }
  }

  Future<void> load({bool fresh = false}) async {
    final version = ++request;
    setState(() {
      loading = true;
      failure = null;
    });
    try {
      final api = account.api!;
      // The documented init endpoint returns all title/module groups together.
      final result = fresh
          ? await api.get('skit/init', initQuery)
          : await api.cachedGet('skit/init', initQuery);
      if (!mounted || version != request) return;
      setState(() => applyGroups(result));
    } catch (e) {
      if (mounted && version == request) {
        setState(() => failure = englishApiMessage('$e'));
      }
    } finally {
      if (mounted && version == request) setState(() => loading = false);
    }
  }

  Future<void> openHistory(Json row) async {
    await Navigator.of(context).push(
      reelRoute(
        LivePlayer(
          skit: DramaInfo(
            serverId: integer(row['skitId']),
            title: string(row['skitName']),
            image: string(row['cover']),
          ),
          initialDramaId: integer(row['dramaId']),
          initialPosition: row['completed'] == true
              ? Duration.zero
              : Duration(milliseconds: integer(row['positionMs'])),
        ),
        player: true,
      ),
    );
    if (mounted) setState(() {});
  }

  Widget heading(String title, {VoidCallback? more, bool history = false}) =>
      Padding(
        padding: EdgeInsets.only(bottom: history ? 7 : 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: poppins(20, weight: FontWeight.w700, height: 1.1),
              ),
            ),
            if (more != null)
              CircleControl(
                label: 'More $title',
                size: history ? 36 : 28,
                onTap: more,
                child: RotatedBox(
                  quarterTurns: 2,
                  child: Glyph('detail-back', size: history ? 20 : 16),
                ),
              ),
          ],
        ),
      );

  Widget poster(
    Json row, {
    bool caption = true,
    bool history = false,
    Object? source,
  }) {
    final drama = history
        ? DramaInfo(
            serverId: integer(row['skitId']),
            title: string(row['skitName']),
            image: string(row['cover']),
          )
        : remoteDrama(row);
    final duration = integer(row['durationMs']);
    final position = integer(row['positionMs']);
    final link = PosterLink(
      context,
      drama,
      source ?? 'history',
      openDetail: widget.openDetail,
      openPoster: source == null ? null : widget.openPoster,
    );
    final image = cover(
      row,
      history: history,
      duration: duration,
      position: position,
    );
    final artwork = link.wrap(image);
    return Pressable(
      key: history
          ? ValueKey('history-${row['skitId']}-${row['dramaId']}')
          : null,
      label: drama.title,
      onTap: history ? () => openHistory(row) : link.open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (caption)
            AspectRatio(
              aspectRatio: 104 / (history ? 151 : 152),
              child: artwork,
            )
          else
            Expanded(child: artwork),
          if (caption) ...[
            const SizedBox(height: 4),
            Text(
              drama.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: poppins(12, weight: FontWeight.w500, height: 16 / 12),
            ),
            const SizedBox(height: 2),
            Text(
              history ? string(row['episodeTitle']) : drama.genre,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: poppins(10, height: 1.2, color: const Color(0x87e6e6e8)),
            ),
          ],
        ],
      ),
    );
  }

  Widget cover(
    Json row, {
    required bool history,
    required int duration,
    required int position,
  }) => Stack(
    fit: StackFit.expand,
    children: [
      Art(string(row['cover']), radius: 10, previewFromCache: !history),
      if (history)
        Center(
          child: Glass(
            width: 33,
            height: 33,
            radius: 99,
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
              tween: Tween(
                begin: 0,
                end: duration <= 0 ? 0 : (position / duration).clamp(0, 1),
              ),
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
  );

  double posterHeight(double width, bool history) {
    final scaler = MediaQuery.textScalerOf(context);
    final coverHeight = width * (history ? 151 : 152) / 104;
    return coverHeight +
        6 +
        (scaler.scale(12) * 16 / 12).ceil() +
        (scaler.scale(10) * 1.2).ceil() +
        2;
  }

  Widget historyGrid(List<Json> rows) => LayoutBuilder(
    builder: (_, constraints) => GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      itemCount: rows.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 12,
        mainAxisSpacing: 16,
        mainAxisExtent: posterHeight((constraints.maxWidth - 64) / 3, true),
      ),
      itemBuilder: (_, i) => poster(rows[i], history: true),
    ),
  );

  Widget horizontal(
    List<Json> rows, {
    bool history = false,
    bool large = false,
    String? moduleId,
    ScrollController? controller,
  }) => LayoutBuilder(
    builder: (_, constraints) {
      final width = large
          ? (constraints.maxWidth + 20) * .69014
          : (constraints.maxWidth - 24) / 3;
      return SizedBox(
        height: large ? width * 331 / 245 : posterHeight(width, history),
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          maxWidth: large ? constraints.maxWidth + 20 : constraints.maxWidth,
          child: ListView.separated(
            key: moduleId == null ? null : PageStorageKey('row-$moduleId'),
            controller: controller,
            physics: large
                ? _CinemaScrollPhysics(itemExtent: width + 15)
                : null,
            padding: large ? const EdgeInsets.only(right: 20) : EdgeInsets.zero,
            scrollDirection: Axis.horizontal,
            itemCount: rows.length,
            separatorBuilder: (_, _) => SizedBox(width: large ? 15 : 12),
            itemBuilder: (_, i) => SizedBox(
              width: width,
              child: poster(
                rows[i],
                history: history,
                caption: !large,
                source: moduleId == null ? null : (moduleId, i),
              ),
            ),
          ),
        ),
      );
    },
  );

  void more(Json module, List<Json> rows) {
    final title = string(module['title']).trim();
    final seen = <int>{};
    Navigator.of(context).push(
      reelRoute(
        _ModulePage(
          title: title.isEmpty ? tr(context, 'Recommended') : title,
          dramas: [
            for (final row in rows)
              if (seen.add(integer(row['id']))) remoteDrama(row),
          ],
          openDetail: widget.openDetail,
          openPoster: widget.openPoster,
        ),
        reduced: MediaQuery.disableAnimationsOf(context),
      ),
    );
  }

  void openAllHistory() {
    if (widget.onOpenHistory != null) {
      widget.onOpenHistory!();
      return;
    }
    Navigator.of(context).push(
      reelRoute(
        Scaffold(
          backgroundColor: const Color(0xff171c1a),
          appBar: AppBar(
            title: Text(
              tr(context, 'History'),
              style: poppins(20, weight: FontWeight.w700),
            ),
            backgroundColor: const Color(0xff171c1a),
          ),
          body: AnimatedBuilder(
            animation: account.watchHistory,
            builder: (_, _) {
              final scope = account.historyScope;
              final rows = scope == null
                  ? <Json>[]
                  : account.watchHistory.rows(scope);
              return rows.isEmpty
                  ? Center(
                      child: Text(
                        tr(context, 'No watch history yet.', '暂无观看记录'),
                        style: type(13),
                      ),
                    )
                  : historyGrid(rows);
            },
          ),
        ),
      ),
    );
  }

  String recommendationTitle(Json module) {
    final subtitle = string(module['subtitle']);
    final title = subtitle.isEmpty ? string(module['title']) : subtitle;
    // Internal layout labels do not belong in the recommendation's copy.
    if (title.isEmpty ||
        const {'list', 'test', 'week'}.contains(title.toLowerCase())) {
      return tr(context, "Don't You Know What To Watch\nTonight?", '不知道今晚看什么？');
    }
    return title;
  }

  Widget mosaic(List<PosterLink> rows) => Row(
    children: [
      Expanded(flex: 180, child: _PosterTile(link: rows.first, large: true)),
      if (rows.length > 1) ...[
        const SizedBox(width: 10),
        Expanded(
          flex: 145,
          child: Column(
            children: [
              Expanded(child: _PosterTile(link: rows[1])),
              if (rows.length > 2) ...[
                const SizedBox(height: 10),
                Expanded(child: _PosterTile(link: rows[2])),
              ],
            ],
          ),
        ),
      ],
    ],
  );

  Widget banner(List<Json> rows, int index) {
    final drama = remoteDrama(rows[index]);
    final covers = [
      if (rows.length > 1)
        string(rows[(index + rows.length - 1) % rows.length]['cover']),
      drama.image,
      if (rows.length > 2) string(rows[(index + 1) % rows.length]['cover']),
    ].where((cover) => cover.isNotEmpty).toList();
    return Pressable(
      label: drama.title,
      onTap: () => widget.openDetail(drama),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: ColoredBox(
          color: Colors.black,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final unit = bounds.maxWidth / 335;
              return Stack(
                fit: StackFit.expand,
                children: [
                  for (var i = 0; i < covers.length; i++)
                    Positioned(
                      left: (covers.length == 1 ? 178 : 139 + i * 64) * unit,
                      top:
                          (covers.length == 1
                              ? -22
                              : i == 1
                              ? 3
                              : 18) *
                          unit,
                      width: (covers.length == 1 ? 138 : 78) * unit,
                      height: (covers.length == 1 ? 200 : 117) * unit,
                      child: Transform.rotate(
                        angle: .13,
                        child: Art(
                          covers[i],
                          radius: 8 * unit,
                          scale: catalogPosterScale(covers[i]),
                        ),
                      ),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.black,
                          Color(0xf0000000),
                          Color(0x82000000),
                          Color(0xd9000000),
                        ],
                        stops: [0, .4, .72, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14 * unit,
                    width: 145 * unit,
                    top: 19 * unit,
                    bottom: 23 * unit,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: ShaderMask(
                            blendMode: BlendMode.srcIn,
                            shaderCallback: (bounds) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0xffb4b4b4), Colors.white],
                              stops: [.32, .5],
                            ).createShader(bounds),
                            child: Text(
                              drama.title.toUpperCase(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: poppins(
                                24 * unit,
                                weight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        Container(
                          width: 124 * unit,
                          height: 28 * unit,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(99),
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xfff3f4f5), Color(0xffbfc4c5)],
                            ),
                          ),
                          child: Text(
                            tr(context, 'Play'),
                            style: playLabel(12 * unit),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget module(Json module) {
    final rows = objects(
      module['skits'],
    ).where((r) => integer(r['id']) > 0).toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final style = integer(module['style']);
    final hasMore = integer(module['more']) == 1 || module['more'] == true;
    Widget body;
    switch (style) {
      case 1:
        body = RecommendationCard(
          title: recommendationTitle(module),
          posters: [
            for (final (i, row) in rows.take(3).indexed)
              poster(row, caption: false, source: (moduleKey(module), i)),
          ],
        );
      case 2:
        body = AspectRatio(
          aspectRatio: 335 / 246,
          child: PageView.builder(
            key: PageStorageKey('mosaic-${moduleKey(module)}'),
            itemCount: (rows.length + 2) ~/ 3,
            itemBuilder: (context, page) => mosaic([
              for (final (i, row) in rows.indexed.skip(page * 3).take(3))
                PosterLink(
                  context,
                  remoteDrama(row),
                  (moduleKey(module), i),
                  openDetail: widget.openDetail,
                  openPoster: widget.openPoster,
                ),
            ]),
          ),
        );
      case 3:
        body = horizontal(rows, moduleId: moduleKey(module));
      case 4:
        body = horizontal(
          rows,
          large: true,
          moduleId: moduleKey(module),
          controller: cinemaController(module),
        );
      case 5:
        body = AspectRatio(
          aspectRatio: 335 / 128,
          child: PageView.builder(
            key: PageStorageKey('banner-${moduleKey(module)}'),
            itemCount: rows.length,
            itemBuilder: (_, i) => banner(rows, i),
          ),
        );
      default:
        body = horizontal(rows, moduleId: moduleKey(module));
    }
    return Padding(
      key: ValueKey('module-${module['id']}-style-$style'),
      padding: EdgeInsets.only(bottom: style == 1 ? 12 : 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (style != 1)
            heading(
              string(module['title']),
              more: hasMore
                  ? () => more(module, rows)
                  : style == 4 && !module.containsKey('more')
                  ? () => advanceCinema(module)
                  : null,
            ),
          body,
          if (style == 1 && hasMore)
            Pressable(
              label: 'More ${module['title']}',
              onTap: () => more(module, rows),
              child: Container(
                constraints: const BoxConstraints(minHeight: 42),
                decoration: BoxDecoration(
                  color: const Color(0x08ffffff),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: const Color(0x61ffffff)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr(context, "See More Content You're Interested In"),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: poppins(
                          12,
                          weight: FontWeight.w500,
                          height: 16 / 12,
                        ),
                      ),
                    ),
                    const Icon(Icons.chevron_right, size: 16),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedGroup = groups
        .where((g) => groupKey(g) == selected)
        .firstOrNull;
    final modules = objects(selectedGroup?['module'])
      ..sort((a, b) => integer(a['order']).compareTo(integer(b['order'])));
    return CategoryPage(
      openDetail: widget.openDetail,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedBuilder(
            animation: account.watchHistory,
            builder: (_, _) {
              // The catalog or history can change after the offscreen capture.
              if (widget.preview?.allowSnapshotting == true) {
                widget.preview!.clear();
              }
              final rows = account.historyScope == null
                  ? <Json>[]
                  : account.watchHistory.rows(account.historyScope!);
              return rows.isEmpty
                  ? const SizedBox.shrink()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        heading(
                          tr(context, 'History'),
                          more: openAllHistory,
                          history: true,
                        ),
                        BackdropGroup(
                          child: horizontal(
                            rows.take(3).toList(),
                            history: true,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                    );
            },
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            // Only the smooth atmosphere gradient sits behind this strip.
            child: Container(
              height: 82,
              padding: const EdgeInsets.fromLTRB(15, 15, 0, 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0x1cffffff)),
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
                      itemCount: groups.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final group = groups[i];
                        final key = groupKey(group);
                        return Pressable(
                          label: string(group['title']),
                          selected: selected == key,
                          onTap: () {
                            setState(() => selected = key);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 360),
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            decoration: BoxDecoration(
                              color: selected == key
                                  ? Colors.white
                                  : const Color(0x17ffffff),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Center(
                              child: Text(
                                string(group['title']),
                                style: type(
                                  12,
                                  weight: 500,
                                  color: selected == key
                                      ? const Color(0xff1f2021)
                                      : Colors.white,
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
          ),
          const SizedBox(height: 39),
          if (loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          if (failure != null)
            ApiProblem(failure!, retry: () => load(fresh: true)),
          if (!loading && failure == null && modules.isEmpty)
            Text(tr(context, 'No content yet.', '暂无内容'), style: type(13)),
        ],
      ),
      modules: SliverList.builder(
        itemCount: modules.length,
        itemBuilder: (_, index) => Entrance(
          key: ValueKey(moduleKey(modules[index])),
          step: 1 + index,
          progress: widget.preview?.allowSnapshotting == true
              ? kAlwaysCompleteAnimation
              : null,
          child: module(modules[index]),
        ),
      ),
    );
  }
}

class _ModulePage extends StatelessWidget {
  const _ModulePage({
    required this.title,
    required this.dramas,
    required this.openDetail,
    required this.openPoster,
  });
  final String title;
  final List<DramaInfo> dramas;
  final ValueChanged<DramaInfo> openDetail;
  final OpenPoster? openPoster;

  @override
  Widget build(BuildContext context) {
    // An odd collection can lead with a wide cover and still end in full rows.
    final offset = dramas.length.isOdd ? 1 : 0;
    return Scaffold(
      backgroundColor: const Color(0xff0d1110),
      body: CategoryAtmosphere(
        child: CustomScrollView(
          key: const ValueKey('module-scroll'),
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: StickyHeader(
                height: pageTop(context) + 54,
                idleColor: Colors.transparent,
                blurAtRest: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(20, pageTop(context), 20, 14),
                  child: AppBar(
                    primary: false,
                    centerTitle: true,
                    backgroundColor: Colors.transparent,
                    scrolledUnderElevation: 0,
                    elevation: 0,
                    leadingWidth: 40,
                    leading: CircleControl(
                      label: tr(context, 'Back'),
                      size: 40,
                      onTap: () => Navigator.of(context).pop(),
                      child: const Glyph('detail-back', size: 22),
                    ),
                    title: Entrance(
                      step: 0,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: poppins(
                          20,
                          weight: FontWeight.w700,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (offset == 1)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                sliver: SliverToBoxAdapter(
                  child: Entrance(
                    step: 1,
                    child: LayoutBuilder(
                      builder: (context, bounds) => _feature(
                        context,
                        dramas.first,
                        (bounds.maxWidth * .34).clamp(0.0, 144.0),
                      ),
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                20,
                8,
                20,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverGrid.builder(
                itemCount: dramas.length - offset,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: .71,
                ),
                itemBuilder: (_, i) => Entrance(
                  step: 1 + offset + i ~/ 2 + i % 2,
                  child: _PosterTile(
                    link: PosterLink(
                      context,
                      dramas[i + offset],
                      ('more', i + offset),
                      openDetail: openDetail,
                      openPoster: openPoster,
                      radius: 15,
                    ),
                    large: true,
                    grid: true,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _feature(BuildContext context, DramaInfo drama, double width) {
    final link = PosterLink(
      context,
      drama,
      ('more', 0),
      openDetail: openDetail,
      openPoster: openPoster,
      radius: 11,
    );
    // Use the same decode for the portrait and the soft light behind it.
    final frame = Size(width, width * 1.55);
    final poster = Art(
      drama.image,
      fit: BoxFit.contain,
      scale: catalogPosterScale(drama.image),
      previewFromCache: true,
    );
    return Pressable(
      label: drama.title,
      onTap: link.open,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: const Color(0xff131b19),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0x30ffffff), width: .7),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: 24,
                  sigmaY: 24,
                  tileMode: TileMode.clamp,
                ),
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: ConstrainedBox(
                    constraints: BoxConstraints.loose(frame),
                    child: poster,
                  ),
                ),
              ),
            ),
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomLeft,
                    end: Alignment.topRight,
                    colors: [
                      Color(0xf00a0e0d),
                      Color(0xbf101513),
                      Color(0x30101513),
                    ],
                    stops: [0, .47, 1],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 20, 18),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          drama.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: poppins(
                            20,
                            weight: FontWeight.w700,
                            height: 1.16,
                          ).copyWith(letterSpacing: -.5),
                        ),
                        if (drama.description.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            drama.description,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: poppins(
                              12,
                              height: 1.45,
                              color: const Color(0xffd8dfdc),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Glass(
                          variant: GlassVariant.play,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text('Details', style: playLabel(12)),
                              ),
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.arrow_forward_rounded,
                                size: 15,
                                color: canvasColor,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox.fromSize(
                    size: frame,
                    child: Center(
                      child: link.wrap(
                        Transform.rotate(
                          angle: .085,
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(11),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black54,
                                  blurRadius: 16,
                                  offset: Offset(-3, 8),
                                ),
                              ],
                            ),
                            foregroundDecoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color: Colors.white30,
                                width: .7,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: poster,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterTile extends StatelessWidget {
  const _PosterTile({
    required this.link,
    this.large = false,
    this.grid = false,
  });
  final PosterLink link;
  final bool large, grid;

  @override
  Widget build(BuildContext context) {
    final drama = link.drama;
    final cover = Art(
      drama.image,
      alignment: grid ? Alignment.topCenter : Alignment.center,
      scale: catalogPosterScale(drama.image),
      previewFromCache: true,
    );
    // Tall posters often have their own title printed behind the caption.
    final (blur, fadeStart, fadeEnd, inset) = grid
        ? (10.0, .51, .68, 12.0)
        : large
        ? (5.5, .60, .81, 8.0)
        : (3.8, .46, .77, 7.0);
    return Pressable(
      label: drama.title,
      onTap: link.open,
      child: link.wrap(
        ClipRRect(
          borderRadius: BorderRadius.circular(grid ? 15 : 10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              cover,
              if (drama.title.isNotEmpty) ...[
                // Keep the two crops identical, fading in only the blurred layer.
                ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: const [Colors.transparent, Colors.white],
                    stops: [fadeStart, fadeEnd],
                  ).createShader(bounds),
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: blur,
                      sigmaY: blur,
                      tileMode: TileMode.clamp,
                    ),
                    child: cover,
                  ),
                ),
                Container(
                  alignment: Alignment.bottomLeft,
                  padding: EdgeInsets.all(inset),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        grid
                            ? const Color(0x8c080a0a)
                            : const Color(0x39000000),
                        grid
                            ? const Color(0xd9080a0a)
                            : const Color(0x70000000),
                      ],
                      stops: [
                        fadeStart,
                        grid
                            ? .74
                            : large
                            ? .84
                            : .76,
                        1,
                      ],
                    ),
                  ),
                  child: Text(
                    drama.title,
                    maxLines: grid ? 3 : 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        poppins(
                          large ? 14 : 10,
                          weight: grid ? FontWeight.w600 : FontWeight.w400,
                          height: large ? 18 / 14 : 1.4,
                          color: grid ? ink : const Color(0xffeeeeee),
                        ).copyWith(
                          letterSpacing: grid ? -.25 : null,
                          shadows: const [
                            Shadow(color: Colors.black45, blurRadius: 4),
                          ],
                        ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CinemaScrollPhysics extends ScrollPhysics {
  const _CinemaScrollPhysics({required this.itemExtent, super.parent});
  final double itemExtent;

  @override
  _CinemaScrollPhysics applyTo(ScrollPhysics? ancestor) => _CinemaScrollPhysics(
    itemExtent: itemExtent,
    parent: buildParent(ancestor),
  );

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if ((position.pixels <= position.minScrollExtent && velocity <= 0) ||
        (position.pixels >= position.maxScrollExtent && velocity >= 0)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    var page = position.pixels / itemExtent;
    if (velocity > tolerance.velocity) page += .5;
    if (velocity < -tolerance.velocity) page -= .5;
    final target = (page.round() * itemExtent).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(
      super.spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }
}
