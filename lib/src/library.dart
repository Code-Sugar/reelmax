import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'data.dart';
import 'design.dart';
import 'library_guest.dart';
import 'localization.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.openDetail,
    this.entries,
    this.labels = const ['History', 'Collect'],
    this.selectedTab = 0,
    this.onTabChanged,
    this.onRemove,
    this.deletingId,
    this.busy = false,
    this.status,
    this.footer,
    this.historyMode = false,
  });
  final ValueChanged<DramaInfo> openDetail;
  final List<Drama>? entries;
  final List<String> labels;
  final int selectedTab;
  final ValueChanged<int>? onTabChanged;
  final ValueChanged<String>? onRemove;
  final String? deletingId;
  final bool busy;
  final bool historyMode;
  final Widget? status, footer;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  bool collect = false, editing = false;
  String? swipeId;
  final removed = <String>{};
  Widget _tabs(BuildContext context, int active, bool remote) {
    const gap = 22.0;
    final labels = [for (final name in widget.labels) tr(context, name)];
    final style = poppins(20, weight: FontWeight.w700);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    double center = active * gap;
    for (var i = 0; i <= active; i++) {
      painter.text = TextSpan(text: labels[i], style: style);
      painter.layout();
      center += painter.width * (i == active ? .5 : 1);
    }
    painter.dispose();
    return Stack(
      children: [
        Row(
          children: [
            for (var i = 0; i < labels.length; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              Pressable(
                selected: active == i,
                onTap: remote && widget.onTabChanged == null
                    ? null
                    : () {
                        if (active == i) return;
                        setState(() {
                          editing = false;
                          if (!remote) {
                            collect = i == 1;
                            removed.clear();
                          }
                        });
                        widget.onTabChanged?.call(i);
                      },
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TweenAnimationBuilder<Color?>(
                    tween: ColorTween(
                      end: active == i ? Colors.white : const Color(0xff858587),
                    ),
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    builder: (_, color, _) =>
                        Text(labels[i], style: style.copyWith(color: color)),
                  ),
                ),
              ),
            ],
          ],
        ),
        AnimatedPositionedDirectional(
          start: center - 9,
          bottom: 0,
          duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: IgnorePointer(
            child: Container(
              key: const ValueKey('library-indicator'),
              width: 18,
              height: 2,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(99),
                color: const Color(0xebffffff),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final remote = widget.entries != null;
    final isHistory = remote ? widget.historyMode : !collect;
    final activeTab = remote ? widget.selectedTab : (collect ? 1 : 0);
    final entries = (widget.entries ?? (collect ? collected : history))
        .where((item) => !removed.contains(item.id))
        .toList();
    return Material(
      color: canvasColor,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xff08090a), Color(0xff101011), Color(0xff111111)],
            stops: [0, .18, 1],
          ),
        ),
        child: CustomScrollView(
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: StickyHeader(
                blurAtRest: false,
                height:
                    pageTop(context) +
                    49 +
                    MediaQuery.textScalerOf(context).scale(24) +
                    MediaQuery.textScalerOf(context).scale(20),
                color: const Color(0xe00a0a0b),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(20, pageTop(context), 20, 0),
                  child: Column(
                    children: [
                      Text(
                        tr(context, 'list'),
                        style: type(24, weight: 800, slant: -12),
                      ),
                      const SizedBox(height: 20),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: _tabs(context, activeTab, remote),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            TweenAnimationBuilder<double>(
              key: ValueKey((
                activeTab,
                entries.isEmpty,
                entries.isEmpty && widget.busy,
              )),
              tween: Tween(begin: .35, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              builder: (_, value, child) =>
                  SliverOpacity(opacity: value, sliver: child),
              child: entries.isEmpty
                  ? SliverFillRemaining(
                      hasScrollBody: false,
                      child: Padding(
                        padding: EdgeInsets.only(
                          bottom:
                              74 +
                              math.max(
                                18.0,
                                MediaQuery.paddingOf(context).bottom,
                              ),
                        ),
                        child:
                            widget.status ?? LibraryStatus(history: isHistory),
                      ),
                    )
                  : SliverToBoxAdapter(
                      child: Container(
                        constraints: BoxConstraints(
                          minHeight: remote ? 0 : 954,
                        ),
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 112),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    tr(
                                      context,
                                      '${entries.length} short ${entries.length == 1 ? 'drama' : 'dramas'}',
                                      '${entries.length} 部短剧',
                                    ),
                                    style: type(12, color: Colors.white60),
                                  ),
                                ),
                                CircleControl(
                                  key: const ValueKey('list-edit'),
                                  size: 40,
                                  label: editing ? 'Done editing' : 'Edit list',
                                  onTap: widget.busy
                                      ? null
                                      : () =>
                                            setState(() => editing = !editing),
                                  child: editing
                                      ? const Icon(
                                          Icons.check,
                                          size: 19,
                                          color: ink,
                                        )
                                      : Glyph(
                                          'list-edit',
                                          size: 17,
                                          color: widget.busy
                                              ? Colors.white38
                                              : ink,
                                        ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            for (var i = 0; i < entries.length; i++) ...[
                              if (i > 0) const SizedBox(height: 18),
                              KeyedSubtree(
                                key: ValueKey('${entries[i].id}-$editing'),
                                child: _DramaRow(
                                  item: entries[i],
                                  swipeActive: swipeId == entries[i].id,
                                  onSwipeStart: widget.busy || editing
                                      ? null
                                      : () => setState(
                                          () => swipeId = entries[i].id,
                                        ),
                                  deleting: entries[i].id == widget.deletingId,
                                  editing: editing,
                                  collect: !isHistory,
                                  onOpen: () {
                                    if (!editing && !widget.busy) {
                                      widget.openDetail(entries[i].detail);
                                    }
                                  },
                                  onDelete: () {
                                    if (widget.busy) return;
                                    if (remote) {
                                      widget.onRemove?.call(entries[i].id);
                                    } else {
                                      setState(
                                        () => removed.add(entries[i].id),
                                      );
                                    }
                                  },
                                ),
                              ),
                            ],
                            if (widget.footer != null) widget.footer!,
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DramaRow extends StatefulWidget {
  const _DramaRow({
    required this.item,
    required this.swipeActive,
    required this.onSwipeStart,
    required this.deleting,
    required this.editing,
    required this.collect,
    required this.onOpen,
    required this.onDelete,
  });
  final Drama item;
  final bool swipeActive;
  final VoidCallback? onSwipeStart;
  final bool editing, collect, deleting;
  final VoidCallback onOpen, onDelete;
  @override
  State<_DramaRow> createState() => _DramaRowState();
}

class _DramaRowState extends State<_DramaRow> {
  static const _loading = Center(
    child: SizedBox.square(
      dimension: 20,
      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
    ),
  );
  double offset = 0;
  bool dragging = false;

  @override
  void didUpdateWidget(_DramaRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.swipeActive && !widget.swipeActive) {
      dragging = false;
      offset = 0;
    }
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: Stack(
      children: [
        Positioned(
          top: 6,
          bottom: 6,
          right: 5,
          width: 74,
          child: Pressable(
            label: 'Delete ${widget.item.title}',
            onTap: widget.deleting ? null : widget.onDelete,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(19),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xffff6267),
                    Color(0xffe42f3a),
                    Color(0xffc51928),
                  ],
                ),
              ),
              child: widget.deleting && !widget.editing
                  ? _loading
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.delete_outline, size: 21),
                        const SizedBox(height: 5),
                        Text(
                          tr(context, 'Delete'),
                          style: type(10, weight: 600),
                        ),
                      ],
                    ),
            ),
          ),
        ),
        AnimatedContainer(
          duration: dragging
              ? Duration.zero
              : const Duration(milliseconds: 540),
          curve: arrive,
          transform: Matrix4.translationValues(offset, 0, 0),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: widget.onSwipeStart == null
                ? null
                : (_) => widget.onSwipeStart!(),
            onHorizontalDragUpdate: widget.onSwipeStart == null
                ? null
                : (details) => setState(() {
                    dragging = true;
                    offset = (offset + details.delta.dx).clamp(-96, 8);
                  }),
            onHorizontalDragEnd: widget.onSwipeStart == null
                ? null
                : (_) => setState(() {
                    dragging = false;
                    offset = offset < -34 ? -84 : 0;
                  }),
            onHorizontalDragCancel: () {
              if (dragging) {
                setState(() {
                  dragging = false;
                  offset = 0;
                });
              }
            },
            child: ColoredBox(
              color: const Color(0xff111111),
              child: Pressable(
                onTap: () {
                  if (widget.deleting) return;
                  if (offset != 0) {
                    setState(() => offset = 0);
                  } else {
                    widget.onOpen();
                  }
                },
                label: 'Open ${widget.item.title}',
                child: Row(
                  children: [
                    Art(
                      widget.item.image,
                      width: 112,
                      height: 169,
                      radius: 14,
                      previewFromCache: true,
                    ),
                    const SizedBox(width: 18),
                    Expanded(child: _copy()),
                    if (widget.editing)
                      Padding(
                        padding: const EdgeInsets.only(left: 8, right: 2),
                        child: Pressable(
                          label: 'Remove ${widget.item.title}',
                          onTap: widget.deleting ? null : widget.onDelete,
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xdb2f0c0e),
                              border: Border.all(
                                color: const Color(0x8cff5a5b),
                              ),
                            ),
                            child: widget.deleting
                                ? _loading
                                : const Icon(
                                    Icons.close,
                                    size: 18,
                                    color: Color(0xffff5a5f),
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
      ],
    ),
  );
  Widget _copy() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        widget.item.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: poppins(
          16,
          weight: FontWeight.w500,
          height: 1.25,
        ).copyWith(letterSpacing: -.32),
      ),
      if (widget.item.genre.trim().isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          widget.item.genre,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: poppins(10, color: Colors.white60, height: 1.4),
        ),
      ],
      if (!widget.collect) ...[
        const SizedBox(height: 9),
        Text(
          '${(widget.item.progress * 100).round()}% · ${widget.item.episodeTitle}',
          style: poppins(10, height: 1.4, color: const Color(0xe6f6f6f7)),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: widget.item.progress),
            duration: const Duration(milliseconds: 960),
            curve: arrive,
            builder: (_, value, _) => LinearProgressIndicator(
              value: value,
              minHeight: 5,
              color: Colors.white,
              backgroundColor: const Color(0x2bffffff),
            ),
          ),
        ),
        if (widget.item.viewed case final viewed?) ...[
          const SizedBox(height: 7),
          Text(
            viewed,
            style: poppins(10, height: 1.4, color: const Color(0xa6e5e5e8)),
          ),
        ],
      ] else ...[
        if (widget.item.description.trim().isNotEmpty) ...[
          const SizedBox(height: 9),
          Text(
            widget.item.description,
            maxLines: widget.item.genre.trim().isEmpty ? 3 : 2,
            overflow: TextOverflow.ellipsis,
            style: poppins(12, color: const Color(0xffacadb1), height: 1.4),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 18,
          runSpacing: 6,
          children: [
            _metric('player-heart', widget.item.favorites),
            _metric('player-bookmark', widget.item.readers),
          ],
        ),
      ],
    ],
  );
  Widget _metric(String icon, String value) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Glyph(icon, size: 14, color: Colors.white60),
      const SizedBox(width: 5),
      Text(
        value,
        style: poppins(
          11,
          weight: FontWeight.w500,
          color: const Color(0xc7f4f4f6),
        ),
      ),
    ],
  );
}
