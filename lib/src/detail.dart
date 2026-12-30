import 'dart:async';
import 'dart:ui' as ui show Image;
import 'dart:math' show max;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'account_state.dart' show AccountScope;
import 'auth.dart' show requireAccount;
import 'rating_dialog.dart';
import 'data.dart';
import 'design.dart';
import 'player.dart';
import 'localization.dart';
import 'poster.dart';
import 'api.dart';

PageRoute<void> reelRoute(
  Widget child, {
  bool player = false,
  bool detail = false,
  bool sharedPoster = false,
  bool reduced = false,
}) => PageRouteBuilder<void>(
  opaque: player || detail,
  barrierColor: Colors.black.withValues(alpha: .2),
  transitionDuration: reduced
      ? Duration.zero
      : player || detail
      ? pageEnterMotion
      : contentSwitchMotion,
  reverseTransitionDuration: reduced
      ? Duration.zero
      : player || detail
      ? pageExitMotion
      : motion,
  pageBuilder: (_, animation, secondary) => child,
  transitionsBuilder: (context, animation, secondary, child) {
    if (reduced || MediaQuery.disableAnimationsOf(context)) return child;
    if (sharedPoster) {
      // Separate the two pages' text while the poster stays visible in the overlay.
      return AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (_, page) => ColoredBox(
          color: canvasColor.withValues(
            alpha: const Interval(
              0,
              .34,
              curve: Curves.easeOut,
            ).transform(animation.value),
          ),
          child: Opacity(
            opacity: const Interval(
              .18,
              .8,
              curve: Curves.easeOut,
            ).transform(animation.value),
            child: page,
          ),
        ),
      );
    }
    if (!player && !detail) {
      return SlideTransition(
        textDirection: Directionality.of(context),
        position: Tween(begin: const Offset(1, 0), end: Offset.zero)
            .chain(CurveTween(curve: const Cubic(.24, .56, .36, 1)))
            .animate(animation),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            boxShadow: [BoxShadow(color: Color(0x55000000), blurRadius: 22)],
          ),
          child: PageDepth(secondary: secondary, child: child),
        ),
      );
    }
    final t = animation.drive(
      CurveTween(curve: player ? arrive : Curves.easeOut),
    );
    return AnimatedBuilder(
      animation: t,
      child: detail
          ? _DetailTransition(
              entering: animation.isAnimating,
              covered: secondary.status == AnimationStatus.completed,
              leaving: secondary.isAnimating,
              child: child,
            )
          : child,
      builder: (_, child) => Opacity(
        opacity: t.value.clamp(0, 1),
        child: Transform.translate(
          offset: Offset(0, (player ? 28 : 56) * (1 - t.value)),
          child: Transform.scale(
            scale: 1 - (player ? .06 : .10) * (1 - t.value),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(38 * (1 - t.value)),
              child: child,
            ),
          ),
        ),
      ),
    );
  },
);

// Prepare the outgoing still off the tap path, without freezing the visible page.
class _DetailTransition extends StatefulWidget {
  const _DetailTransition({
    required this.entering,
    required this.covered,
    required this.leaving,
    required this.child,
  });
  final bool entering, covered, leaving;
  final Widget child;
  @override
  State<_DetailTransition> createState() => _DetailTransitionState();
}

class _DetailTransitionState extends State<_DetailTransition> {
  final boundary = GlobalKey();
  Timer? idle;
  ui.Image? still;
  int revision = 0;
  bool get visible => !widget.entering && !widget.covered && !widget.leaving;

  void reset() {
    final request = ++revision;
    idle?.cancel();
    still?.dispose();
    still = null;
    if (!visible) return;
    idle = Timer(const Duration(milliseconds: 420), () async {
      final target =
          boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (target == null ||
          !target.attached ||
          !target.hasSize ||
          target.size.isEmpty) {
        return;
      }
      try {
        final image = await target.toImage(pixelRatio: 1.5);
        if (!mounted || request != revision || !visible) {
          image.dispose();
        } else {
          still = image;
        }
      } catch (_) {
        // A pending paint or lost surface falls back to the route snapshot.
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.sizeOf(context);
    reset();
  }

  @override
  void didUpdateWidget(_DetailTransition old) {
    super.didUpdateWidget(old);
    if (!widget.leaving &&
        (old.entering != widget.entering ||
            old.covered != widget.covered ||
            old.leaving != widget.leaving)) {
      reset();
    }
  }

  @override
  void dispose() {
    revision++;
    idle?.cancel();
    still?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cached = widget.leaving ? still : null;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: cached != null,
          child: TransitionSnapshot(
            routeSurface: true,
            active: widget.entering || widget.leaving && cached == null,
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (visible) reset();
                return false;
              },
              child: RepaintBoundary(key: boundary, child: widget.child),
            ),
          ),
        ),
        if (cached != null) RawImage(image: cached, fit: BoxFit.fill),
      ],
    );
  }
}

class _DetailHeader extends SliverPersistentHeaderDelegate {
  _DetailHeader({required this.top, required this.child});

  final double top;
  final Widget child;

  @override
  double get maxExtent => top + 93;
  @override
  double get minExtent => top + 50;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final progress = (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    final tint = Curves.easeOut.transform(progress);
    return ClipRect(
      child: BackdropFilter(
        enabled: progress > 0,
        filter: ImageFilter.blur(sigmaX: 16 * tint, sigmaY: 16 * tint),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0xff0b0d0c).withValues(alpha: .76 * tint),
                const Color(0xff101211).withValues(alpha: .48 * tint),
              ],
            ),
          ),
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              Positioned(
                top: top - 43 * progress,
                child: Opacity(
                  opacity: 1 - tint,
                  child: Text(
                    'Reel Max',
                    style: type(
                      24,
                      weight: 800,
                      slant: -8,
                      spacing: -1.08,
                      height: 29 / 24,
                    ),
                  ),
                ),
              ),
              Positioned(left: 24, right: 24, bottom: 8, child: child),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_DetailHeader oldDelegate) =>
      top != oldDelegate.top || child != oldDelegate.child;
}

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.drama,
    this.posterTag,
    required this.initialLiked,
    required this.onLiked,
    this.toggleLike,
    this.playEpisode,
    this.cast = const [],
    this.recommendations = const [],
    this.onRecommendation,
    this.onRecommendationPoster,
    this.remoteEpisodes,
    this.likeCount,
    this.score,
    this.onRated,
  });
  final Future<bool> Function(bool value)? toggleLike;
  // The main play button resumes history. Tapping an episode always selects it.
  final Future<void> Function(int? index)? playEpisode;
  final List<CastMember> cast;
  final List<DramaInfo> recommendations;
  final ValueChanged<DramaInfo>? onRecommendation;
  final OpenPoster? onRecommendationPoster;
  final List<Json>? remoteEpisodes;
  final int? likeCount;
  final String? score;
  final VoidCallback? onRated;
  final DramaInfo drama;
  final Object? posterTag;
  final bool initialLiked;
  final ValueChanged<bool> onLiked;
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage>
    with SingleTickerProviderStateMixin {
  late bool liked = widget.initialLiked;
  bool expanded = false;
  bool episodesExpanded = false;
  bool showExtraEpisodes = false;
  bool liking = false;
  String? error;
  // A related title can lead back to the same series on a new route.
  final _recommendationSource = Object();
  late final AnimationController episodesController;
  late final CurvedAnimation episodeReveal;

  int get displayedLikes {
    // The total can lag behind isLiked. Count this user's like exactly once.
    final total = widget.likeCount;
    final others = total == null
        ? 1364
        : max(0, total - (widget.initialLiked ? 1 : 0));
    return others + (liked ? 1 : 0);
  }

  Widget _poster(Widget trailer) {
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Art(
            widget.drama.image,
            key: const ValueKey('detail-poster'),
            scale: widget.drama.posterScale,
            eager: true,
            previewFromCache: true,
          ),
          Positioned(bottom: 15, right: 14, child: trailer),
        ],
      ),
    );
    final tag = widget.posterTag;
    return tag == null ? image : Hero(tag: tag, child: image);
  }

  Widget _enter(int step, Widget child) =>
      widget.posterTag == null ? child : Entrance(step: step, child: child);

  @override
  void initState() {
    super.initState();
    episodesController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 420),
          reverseDuration: const Duration(milliseconds: 320),
        )..addStatusListener((status) {
          if (status == AnimationStatus.dismissed &&
              !episodesExpanded &&
              showExtraEpisodes &&
              mounted) {
            setState(() => showExtraEpisodes = false);
          }
        });
    episodeReveal = CurvedAnimation(
      parent: episodesController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void dispose() {
    episodeReveal.dispose();
    episodesController.dispose();
    super.dispose();
  }

  void invalidateStill() {
    final transition = context
        .findAncestorStateOfType<_DetailTransitionState>();
    if (transition != null && transition.visible) transition.reset();
  }

  void toggleEpisodes() {
    invalidateStill();
    setState(() {
      episodesExpanded = !episodesExpanded;
      if (episodesExpanded) showExtraEpisodes = true;
    });
    if (episodesExpanded) {
      episodesController.forward();
    } else {
      episodesController.reverse();
    }
  }

  @override
  void didUpdateWidget(covariant DetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    invalidateStill();
    if (oldWidget.drama.id != widget.drama.id) {
      episodesExpanded = false;
      showExtraEpisodes = false;
      episodesController.value = 0;
    }
    if (oldWidget.drama.id != widget.drama.id ||
        oldWidget.initialLiked != widget.initialLiked) {
      liked = widget.initialLiked;
    }
  }

  Future<void> toggleLike() async {
    if (liking) return;
    invalidateStill();
    final previous = liked;
    final next = !previous;
    final optimistic =
        widget.toggleLike == null ||
        AccountScope.maybeOf(context)?.signedIn == true;
    setState(() {
      liking = true;
      if (optimistic) liked = next;
      error = null;
    });
    var accepted = false;
    try {
      accepted = await widget.toggleLike?.call(next) ?? true;
      if (mounted && accepted) widget.onLiked(next);
    } catch (e) {
      if (mounted) error = englishApiMessage('$e');
    } finally {
      if (mounted) {
        setState(() {
          liking = false;
          invalidateStill();
          if (accepted) {
            liked = next;
          } else if (optimistic) {
            liked = previous;
          }
        });
      }
    }
  }

  String get synopsis => widget.drama.description.isEmpty
      ? detailSynopsis
      : widget.drama.description;

  double? get rating {
    final score = double.tryParse(widget.score ?? '');
    if (score == null) return widget.drama.serverId == null ? 7.9 : null;
    return score >= 0 && score <= 10 ? score : null;
  }

  Future<void> showRating() async {
    final drama = widget.drama;
    final id = drama.serverId;
    final api = AccountScope.maybeOf(context)?.api;
    if (api != null && id != null && !await requireAccount(context)) return;
    if (!mounted ||
        widget.drama.id != drama.id ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final submitted = await showReelDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (_) => RatingDialog(
        title: drama.title,
        onSubmit: api == null || id == null
            ? null
            : (stars) => api.submitRating(id, stars),
      ),
    );
    if (mounted && submitted == true && widget.drama.id == drama.id) {
      widget.onRated?.call();
    }
  }

  void openPlayer([int? index]) {
    if (widget.playEpisode != null) {
      widget.playEpisode!(index);
      return;
    }
    Navigator.of(context).push(
      reelRoute(
        PlayerPage(
          initialEpisode: index ?? 0,
          sources: [widget.drama.preview, ...episodes.skip(1)],
        ),
        player: true,
      ),
    );
  }

  Widget recommendationCard(DramaInfo drama) {
    final open = widget.onRecommendation;
    final poster = open == null
        ? null
        : PosterLink(
            context,
            drama,
            _recommendationSource,
            openDetail: open,
            openPoster: widget.onRecommendationPoster,
            radius: 16,
          );
    final cover = Art(drama.image, radius: 16, previewFromCache: true);
    final card = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(aspectRatio: .72, child: poster?.wrap(cover) ?? cover),
        const SizedBox(height: 10),
        Text(
          drama.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: poppins(12, weight: FontWeight.w500, height: 16 / 12),
        ),
        if (drama.genre.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            drama.genre,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: poppins(10, color: const Color(0xffaaa9ad)),
          ),
        ],
      ],
    );
    return poster == null
        ? card
        : Pressable(
            key: ValueKey('detail-recommendation-${drama.id}'),
            onTap: poster.open,
            child: card,
          );
  }

  Widget remoteEpisodeTile(int index, double width) {
    final episode = widget.remoteEpisodes![index];
    final locked =
        integer(episode['needPay']) == 1 && integer(episode['isUnlocked']) != 1;
    return SizedBox(
      width: width,
      child: Pressable(
        key: ValueKey('detail-episode-$index'),
        onTap: () => openPlayer(index),
        child: Glass(
          height: 52,
          radius: 16,
          borderOpacity: .18,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (locked)
                const Icon(Icons.lock_outline, size: 16)
              else
                const Glyph('detail-play', size: 16),
              const SizedBox(width: 8),
              Text(
                '${index + 1}'.padLeft(2, '0'),
                style: type(16, weight: 650),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('detail-page'),
    color: const Color(0xff111111),
    child: Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 38, sigmaY: 38),
            child: Transform.scale(
              scale: 1.3,
              child: Art(
                widget.drama.image,
                alignment: Alignment.topCenter,
                eager: true,
                cachedOnly: true,
              ),
            ),
          ),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xaa080c0b),
                  Color(0x990d1210),
                  Color(0xf5111111),
                  Color(0xff111111),
                ],
                stops: [0, .35, .83, 1],
              ),
            ),
          ),
        ),
        // Scrolling belongs to the content; it never moves or dismisses a route.
        CustomScrollView(
          key: const ValueKey('detail-scroll'),
          // Avoid decoding the offscreen cast and recommendations on entry.
          cacheExtent: 64,
          physics: const ClampingScrollPhysics(),
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: _DetailHeader(
                top: pageTop(context),
                child: BackdropGroup(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      CircleControl(
                        label: 'Back to previous page',
                        onTap: () => Navigator.of(context).pop(),
                        child: const Glyph('detail-back', size: 25),
                      ),
                      Row(
                        children: [
                          LikeFeedback(
                            active: liked,
                            child: Pressable(
                              label: liked ? 'Unlike' : 'Like',
                              selected: liked,
                              onTap: liking ? null : toggleLike,
                              child: Glass(
                                height: 36,
                                red: liked,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Row(
                                  children: [
                                    Glyph(
                                      liked
                                          ? 'player-heart-filled'
                                          : 'detail-heart',
                                      size: 14,
                                      color: liked
                                          ? const Color(0xffff4167)
                                          : null,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '$displayedLikes',
                                      style: type(
                                        14,
                                        color: liked
                                            ? const Color(0xffff4167)
                                            : const Color(0xffe0e2e2),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Pressable(
                            label: 'Rate this series',
                            onTap: showRating,
                            child: Glass(
                              height: 36,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Row(
                                children: [
                                  const Glyph('detail-star', size: 14),
                                  const SizedBox(width: 6),
                                  Text(
                                    '${rating ?? 0.0}/10',
                                    style: type(
                                      14,
                                      color: const Color(0xffe0e2e2),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                24,
                4,
                24,
                38 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverList.list(
                children: [
                  AspectRatio(
                    aspectRatio: 434 / 431,
                    child: _poster(
                      Pressable(
                        label: 'Watch Trailer',
                        onTap: openPlayer,
                        child: Glass(
                          height: 45,
                          dark: true,
                          borderOpacity: .08,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              const Glyph('detail-play'),
                              const SizedBox(width: 8),
                              Text(
                                tr(context, 'Watch Trailer'),
                                style: poppins(12, weight: FontWeight.w500),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _enter(
                    1,
                    Text(
                      widget.drama.title,
                      key: const ValueKey('detail-title'),
                      style: type(24, weight: 700),
                    ),
                  ),
                  if (widget.drama.genre.isNotEmpty) ...[
                    const SizedBox(height: 9),
                    _enter(
                      2,
                      Text(
                        widget.drama.genre,
                        style: type(12, color: const Color(0xffc5c5ca)),
                      ),
                    ),
                  ],
                  const SizedBox(height: 9),
                  _enter(
                    2,
                    Text(
                      synopsis,
                      key: const ValueKey('detail-synopsis'),
                      maxLines: expanded ? null : 4,
                      overflow: expanded ? null : TextOverflow.ellipsis,
                      style: poppins(
                        12,
                        height: 1.5,
                        color: const Color(0xffaaa9ad),
                      ),
                    ),
                  ),
                  if (synopsis.length > 160) ...[
                    const SizedBox(height: 5),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Pressable(
                        onTap: () {
                          invalidateStill();
                          setState(() => expanded = !expanded);
                        },
                        child: Text(
                          tr(context, expanded ? 'Less' : 'More'),
                          style: poppins(
                            12,
                            weight: FontWeight.w500,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (widget.cast.isNotEmpty) ...[
                    const SizedBox(height: 26),
                    Text(
                      tr(context, 'Cast'),
                      style: poppins(20, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      key: const ValueKey('detail-cast'),
                      height:
                          94 + MediaQuery.textScalerOf(context).scale(10) * 2.8,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: widget.cast.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (_, index) {
                          final actor = widget.cast[index];
                          return SizedBox(
                            width: 82,
                            child: Column(
                              children: [
                                Art(
                                  actor.image,
                                  key: ValueKey(actor.image),
                                  width: 82,
                                  height: 82,
                                  radius: 41,
                                  fallback: const Center(
                                    child: Icon(
                                      Icons.person_outline_rounded,
                                      size: 36,
                                      color: Colors.white60,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  actor.name,
                                  maxLines: actor.roleName.isEmpty ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: type(10, height: 1.4),
                                ),
                                if (actor.roleName.isNotEmpty)
                                  Text(
                                    tr(
                                      context,
                                      'as ${actor.roleName}',
                                      '饰 ${actor.roleName}',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: type(
                                      10,
                                      height: 1.4,
                                      color: const Color(0xffaaa9ad),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        tr(context, 'Episodes'),
                        style: poppins(20, weight: FontWeight.w700),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.remoteEpisodes == null
                                ? tr(context, '3 available')
                                : '${widget.remoteEpisodes!.length} ${tr(context, 'Episodes')}',
                            style: type(12, color: const Color(0xffaaa9ad)),
                          ),
                          if ((widget.remoteEpisodes?.length ?? 0) > 3) ...[
                            const SizedBox(width: 12),
                            Pressable(
                              key: const ValueKey('detail-episodes-toggle'),
                              label: episodesExpanded
                                  ? 'Show fewer episodes'
                                  : 'Show all episodes',
                              onTap: toggleEpisodes,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    tr(
                                      context,
                                      episodesExpanded ? 'Collapse' : 'Expand',
                                      episodesExpanded ? 'Less' : 'More',
                                    ),
                                    style: type(12, weight: 650),
                                  ),
                                  const SizedBox(width: 2),
                                  AnimatedRotation(
                                    turns: episodesExpanded ? .5 : 0,
                                    duration: motion,
                                    curve: arrive,
                                    child: const Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      size: 18,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        error!,
                        style: type(12, color: const Color(0xffff4167)),
                      ),
                    ),
                  if (widget.remoteEpisodes != null)
                    LayoutBuilder(
                      builder: (context, constraints) => Column(
                        key: const ValueKey('detail-episodes'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 10,
                            children: [
                              for (
                                var i = 0;
                                i < widget.remoteEpisodes!.length && i < 3;
                                i++
                              )
                                remoteEpisodeTile(
                                  i,
                                  (constraints.maxWidth - 20) / 3,
                                ),
                            ],
                          ),
                          if (showExtraEpisodes)
                            ClipRect(
                              child: SizeTransition(
                                key: const ValueKey('detail-episodes-reveal'),
                                sizeFactor: episodeReveal,
                                axisAlignment: -1,
                                child: FadeTransition(
                                  opacity: episodeReveal,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, -.12),
                                      end: Offset.zero,
                                    ).animate(episodeReveal),
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 10),
                                      child: Wrap(
                                        spacing: 10,
                                        runSpacing: 10,
                                        children: [
                                          for (
                                            var i = 3;
                                            i < widget.remoteEpisodes!.length;
                                            i++
                                          )
                                            remoteEpisodeTile(
                                              i,
                                              (constraints.maxWidth - 20) / 3,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (widget.remoteEpisodes == null)
                    Row(
                      key: const ValueKey('detail-episodes'),
                      children: [
                        for (var i = 0; i < episodes.length; i++) ...[
                          if (i > 0) const SizedBox(width: 10),
                          Expanded(
                            child: Pressable(
                              key: ValueKey('detail-episode-$i'),
                              label: 'Play episode ${i + 3}',
                              onTap: () => openPlayer(i),
                              child: Glass(
                                height: 52,
                                radius: 16,
                                borderOpacity: .18,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Glyph('detail-play', size: 16),
                                    const SizedBox(width: 8),
                                    Text(
                                      '0${i + 3}',
                                      style: type(16, weight: 650),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  if (widget.recommendations.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    Text(
                      tr(context, 'You Might Like'),
                      key: const ValueKey('detail-recommendations'),
                      style: poppins(20, weight: FontWeight.w700),
                    ),
                    for (
                      var i = 0;
                      i < widget.recommendations.length;
                      i += 2
                    ) ...[
                      const SizedBox(height: 16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: recommendationCard(
                              widget.recommendations[i],
                            ),
                          ),
                          const SizedBox(width: 14),
                          if (i + 1 < widget.recommendations.length)
                            Expanded(
                              child: recommendationCard(
                                widget.recommendations[i + 1],
                              ),
                            )
                          else
                            const Spacer(),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
