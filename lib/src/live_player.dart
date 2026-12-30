import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';
import 'account_state.dart';
import 'account_ui.dart';
import 'api.dart';
import 'data.dart';
import 'design.dart';
import 'detail.dart';
import 'live_catalog.dart';
import 'live_store.dart';
import 'localization.dart';
import 'media.dart';
import 'hls.dart';
import 'live_account.dart';
import 'live_bubbles.dart';
import 'player_panels.dart';
import 'speed_arrows.dart';
import 'seek_bar.dart';

class _CachedEpisode {
  _CachedEpisode(this.controller, this.quality, this.qualities, this.paused);
  final VideoPlayerController controller;
  String quality;
  Map<String, Uri> qualities;
  bool paused;
  bool qualitiesLoaded = false;
  bool qualitiesLoading = false;
  MethodChannel? trackChannel;
  String? get initialPixels => controller.httpHeaders[_initialQualityHeader];
}

const _initialQualityHeader = 'X-ReelMax-Initial-Quality';
const _startPositionHeader = 'X-ReelMax-Start-Ms';
const _scopeHeader = 'X-ReelMax-Cache-Scope';
typedef _PendingUrl = ({int id, Future<Uri> uri, Completer<void> cancel});
int _nextScope = 0;

// The vendored Android plugin uses the same ID as this controller.
MethodChannel _trackChannelFor(VideoPlayerController controller) =>
    // ignore: invalid_use_of_visible_for_testing_member
    MethodChannel('reelmax/video_quality/${controller.playerId}');

/// The detail route owns this until it hands it to the player. Always check
/// the live episode list before fetching media, even for cached details.
class FirstEpisode {
  FirstEpisode(
    this.api,
    this.skitId,
    this.id,
    this.episodes, {
    PreviewSource? preview,
    bool allowEarlyAuthorization = false,
    this.initialPosition = Duration.zero,
  }) : identity = api.catalogIdentity('skit/dramaList') {
    expiry = Timer(const Duration(seconds: 30), dispose);
    ready = _prepare(preview, allowEarlyAuthorization);
  }

  static bool free(Json row, int skitId) =>
      integer(row['skitId']) == skitId &&
      integer(row['id']) > 0 &&
      '${row['status']}' == '1' &&
      '${row['needPay']}' == '0' &&
      '${row['isLogin']}' == '0';

  final SkitApi api;
  final int skitId, id;
  final Duration initialPosition;
  final String identity;
  final String scope = '${++_nextScope}';
  final _cancel = Completer<void>();
  late final Timer expiry;
  final Future<List<Json>> episodes;
  late final Future<void> ready;
  VideoPlayerController? _controller;
  _PendingUrl? _resolving;
  final _neighbours =
      <int, ({VideoPlayerController controller, Future<bool> ready})>{};

  bool get valid =>
      !_cancel.isCompleted && api.catalogIdentity('skit/dramaList') == identity;

  Future<void> _prepare(
    PreviewSource? preview,
    bool allowEarlyAuthorization,
  ) async {
    try {
      // Home may already have verified this free episode with a live list
      // and obtained its signed URL. Revalidate while preparing the decoder.
      final early = allowEarlyAuthorization && initialPosition > Duration.zero;
      final matches = preview?.matches(api, skitId, id) == true;
      final verified = early && matches ? preview?.resume?.episode : null;
      Future<Uri>? authorization;
      if (early && !matches) {
        authorization = api.playbackUri(skitId, id, cancelled: _cancel.future);
        authorization.ignore();
      }
      final list = verified == null ? await episodes : [verified];
      final start = list.indexWhere((row) => integer(row['id']) == id);
      if (!valid || start < 0 || !free(list[start], skitId)) {
        if (authorization != null) dispose();
        return;
      }
      final uri = preview != null && preview.matches(api, skitId, id)
          ? preview.uri
          : await (authorization ??
                api.playbackUri(skitId, id, cancelled: _cancel.future));
      if (!valid || videoFormatHint(uri) != VideoFormat.hls) return;
      final controller = _controller = VideoPlayerController.networkUrl(
        uri,
        formatHint: VideoFormat.hls,
        httpHeaders: {
          _scopeHeader: scope,
          if (initialPosition.inMilliseconds > 0)
            _startPositionHeader: '${initialPosition.inMilliseconds}',
        },
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      final initialized = initializeVideo(
        controller,
        cancelled: _cancel.future,
      );
      // On resume, reserve bandwidth for the current episode and let Media3
      // finish buffering after the first frame without parking the transfer.
      if (initialPosition > Duration.zero) {
        if (verified != null) {
          initialized.ignore();
          final current = await episodes;
          if (!valid ||
              !current.any((e) => integer(e['id']) == id && free(e, skitId))) {
            dispose();
            return;
          }
        }
        await initialized;
        return;
      }
      unawaited(_prepareNext(list, start));
      await initialized;
      if (valid) {
        await _trackChannelFor(controller).invokeMethod<void>('park');
      }
    } catch (_) {
      // A speculative failure must not prevent the normal authorized request.
      dispose();
    }
  }

  Future<void> _prepareNext(List<Json> list, int start) async {
    try {
      for (var i = 1; start + i < list.length && i <= 2; i++) {
        final row = list[start + i];
        final nextId = integer(row['id']);
        if (!valid ||
            !free(row, skitId) ||
            nextId == id ||
            _neighbours.containsKey(nextId)) {
          return;
        }
        final cancel = Completer<void>();
        final request = api.playbackUri(
          skitId,
          nextId,
          cancelled: cancel.future,
        );
        _resolving = (id: nextId, uri: request, cancel: cancel);
        final uri = await request;
        // The player may have taken ownership while this redirect was in flight.
        if (_resolving?.uri != request) return;
        _resolving = null;
        if (!valid || videoFormatHint(uri) != VideoFormat.hls) return;
        final controller = VideoPlayerController.networkUrl(
          uri,
          formatHint: VideoFormat.hls,
          httpHeaders: {
            _scopeHeader: scope,
            'X-ReelMax-Preload': i == 1 ? '1' : '3',
          },
          videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
        );
        _neighbours[nextId] = (
          controller: controller,
          ready: _parkNext(nextId, controller),
        );
      }
    } catch (_) {
      // A failed neighbour never invalidates the first episode.
      _resolving = null;
    }
  }

  _PendingUrl? _takeRequest(int id) {
    if (!valid || _resolving?.id != id) return null;
    final request = _resolving;
    _resolving = null;
    return request;
  }

  Future<bool> _parkNext(int id, VideoPlayerController controller) async {
    try {
      await controller.initialize().timeout(const Duration(seconds: 30));
      if (_neighbours.containsKey(id)) {
        await _trackChannelFor(controller).invokeMethod<void>('park');
      }
      return true;
    } catch (_) {
      if (_neighbours.remove(id) != null) {
        await releaseVideo(controller);
      }
      return false;
    }
  }

  ({VideoPlayerController controller, Future<bool> ready})? takeNext(int id) =>
      valid ? _neighbours.remove(id) : null;

  Future<VideoPlayerController?> take() async {
    await ready;
    final controller = _controller;
    if (!valid || controller == null || controller.value.hasError) return null;
    _controller = null;
    return controller;
  }

  void dispose() {
    if (_cancel.isCompleted) return;
    expiry.cancel();
    _cancel.complete();
    _resolving?.cancel.complete();
    _resolving = null;
    for (final item in _neighbours.values) {
      unawaited(releaseVideo(item.controller));
    }
    _neighbours.clear();
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(releaseVideo(controller));
  }
}

class LivePlayer extends StatefulWidget {
  const LivePlayer({
    super.key,
    required this.skit,
    this.initialIndex = 0,
    this.initialDramaId,
    this.allowEarlyAuthorization = true,
    this.firstEpisode,
    this.initialPosition = Duration.zero,
  });
  final DramaInfo skit;
  final int initialIndex;
  final int? initialDramaId;
  final bool allowEarlyAuthorization;
  final FirstEpisode? firstEpisode;
  final Duration initialPosition;
  @override
  State<LivePlayer> createState() => _LivePlayerState();
}

class _LivePlayerState extends State<LivePlayer> with WidgetsBindingObserver {
  late int index = widget.initialIndex;
  late String cacheScope = widget.firstEpisode?.scope ?? '${++_nextScope}';
  late final pages = PageController(initialPage: index);
  List<Json> episodes = [];
  VideoPlayerController? video;
  Timer? playbackWatch;
  bool sourceRetried = false;
  // Keep the current episode and its neighbours ready, with positions retained
  // separately when an older decoder is evicted.
  final cachedEpisodes = <int, _CachedEpisode>{};
  final preloading =
      <
        int,
        ({Future<void> ready, Completer<void> cancel, Completer<void> open})
      >{};
  final preparingVideo = <Completer<void>, VideoPlayerController>{};
  final parked = <Completer<void>, MethodChannel>{};
  final viewedEpisodes = <int>{};
  bool memoryConstrained = false;
  int preloadEpoch = 0;
  bool preloadingAllowed = false;
  final sinceSwitch = Stopwatch();
  Future<void> preloadQueue = Future.value();
  final positions = <int, Duration>{};
  int? activeEpisodeId;
  String? cacheToken;
  bool cacheSessionSet = false;
  AccountStore? historyAccount;
  String? historyScope;
  bool initialEpisodeResolved = false;
  DateTime lastHistorySave = DateTime.fromMillisecondsSinceEpoch(0);

  void saveHistory() {
    final controller = video;
    final account = historyAccount;
    historyScope ??= account?.historyScope;
    final episode = episodes
        .where((e) => integer(e['id']) == activeEpisodeId)
        .firstOrNull;
    if (controller == null ||
        !controller.value.isInitialized ||
        account == null ||
        historyScope == null ||
        episode == null) {
      return;
    }
    unawaited(
      account.watchHistory.record(historyScope!, {
        'skitId': widget.skit.serverId,
        'dramaId': activeEpisodeId,
        if (FirstEpisode.free(episode, widget.skit.serverId!)) 'wasFree': true,
        'skitName': widget.skit.title,
        'genre': widget.skit.genre,
        'cover': string(episode['cover']).isNotEmpty
            ? episode['cover']
            : widget.skit.image,
        'episodeTitle': string(episode['episodeTitle']).isNotEmpty
            ? episode['episodeTitle']
            : 'Episodes ${episodes.indexOf(episode) + 1}',
        'positionMs': controller.value.position.inMilliseconds,
        'durationMs': controller.value.duration.inMilliseconds,
        'completed': controller.value.isCompleted,
      }),
    );
    lastHistorySave = DateTime.now();
  }

  Duration resumePosition(VideoPlayerController controller) =>
      controller.value.isCompleted ||
          (controller.value.duration > Duration.zero &&
              controller.value.position >= controller.value.duration)
      ? Duration.zero
      : controller.value.position;

  void rememberActive() {
    saveHistory();
    final id = activeEpisodeId;
    final controller = video;
    if (id == null || controller == null || controller.value.hasError) return;
    positions[id] = resumePosition(controller);
    final entry = cachedEpisodes[id];
    if (entry != null) {
      entry.paused = paused;
    }
  }

  Set<int> get neighbours => {
    for (final i in [index - 1, index, index + 1])
      if (i >= 0 && i < episodes.length) integer(episodes[i]['id']),
  };

  void cacheEpisode(int id, _CachedEpisode entry) {
    cachedEpisodes[id] = entry;
    // A cold selection and a neighbour can both finish after reserving the last slot.
    trimCache(3);
  }

  void trimCache(int limit) {
    while (cachedEpisodes.length > limit) {
      final id =
          cachedEpisodes.keys
              .where((id) => id != activeEpisodeId && !neighbours.contains(id))
              .firstOrNull ??
          cachedEpisodes.keys.firstWhere((id) => id != activeEpisodeId);
      evictEpisode(id);
    }
  }

  void evictEpisode(int id) {
    final entry = cachedEpisodes.remove(id)!;
    positions[id] = resumePosition(entry.controller);
    // Detach immediately. Native disposal can finish while the next source opens.
    unawaited(releaseVideo(entry.controller));
  }

  void syncPreloads() {
    if (memoryConstrained || video == null || !shouldPlay) return;
    final value = video!.value;
    // A newly attached Media3 player can report playing before its first
    // buffer sample. Missing telemetry alone must not discard a partial segment.
    if (value.buffered.isEmpty && !value.isBuffering) return;
    final ahead = bufferedAhead(value);
    // Hysteresis avoids restarting a neighbour on every buffer update.
    if (value.isBuffering || ahead < const Duration(seconds: 2)) {
      // During a swipe burst the visible episode can change faster than
      // Media3's one-second buffer samples. Keep an in-flight start unless
      // the foreground player is actually starving.
      if (!value.isBuffering &&
          video!.formatHint == VideoFormat.hls &&
          sinceSwitch.isRunning &&
          sinceSwitch.elapsedMilliseconds < 2000) {
        return;
      }
      // Suspend Android HLS reads without discarding manifests or partial
      // segments. The normal initialization timeout still bounds their lifetime.
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          video!.formatHint == VideoFormat.hls) {
        preloadingAllowed = false;
        for (final pending in preloading.values) {
          final controller = preparingVideo[pending.cancel];
          if (controller == null || parked.containsKey(pending.cancel)) {
            continue;
          }
          // ignore: invalid_use_of_visible_for_testing_member
          if (controller.playerId < 0) continue;
          final channel = _trackChannelFor(controller);
          parked[pending.cancel] = channel;
          unawaited(setTransferParked(channel, true));
        }
        return;
      }
      if (preloadingAllowed ||
          preloading.values.any((p) => p.open.isCompleted)) {
        preloadingAllowed = false;
        preloadEpoch++;
        cancelPreloads();
      }
      return;
    }
    if (preloadingAllowed || ahead < const Duration(seconds: 4)) return;
    preloadingAllowed = true;
    for (final pending in preloading.values) {
      if (pending.open.isCompleted) resumeTransfer(pending.cancel);
    }
    final attempt = generation;
    final epoch = preloadEpoch;
    preloadQueue = preloadQueue.then((_) async {
      for (final offset in [1, -1]) {
        if (!mounted ||
            !foreground ||
            memoryConstrained ||
            epoch != preloadEpoch ||
            attempt != generation) {
          return;
        }
        final neighbour = index + offset;
        if (neighbour < 0 || neighbour >= episodes.length) continue;
        await prepareNeighbour(episodes[neighbour]);
      }
    });
  }

  Future<void> prepareNeighbour(Json episode, {bool urlOnly = false}) async {
    final id = integer(episode['id']);
    if (id <= 0 ||
        cachedEpisodes.containsKey(id) ||
        (integer(episode['needPay']) == 1 &&
            integer(episode['isUnlocked']) != 1) ||
        (integer(episode['isLogin']) == 1 && api.token == null)) {
      return;
    }
    final existing = preloading[id];
    if (existing != null) {
      if (!urlOnly) {
        if (!existing.open.isCompleted) existing.open.complete();
        resumeTransfer(existing.cancel);
      }
      return;
    }
    final request = widget.firstEpisode?._takeRequest(id);
    final cancel = request?.cancel ?? Completer<void>();
    final open = Completer<void>();
    if (!urlOnly) open.complete();
    final pending = (
      ready: preloadEpisode(episode, api, cancel, open, request?.uri),
      cancel: cancel,
      open: open,
    );
    preloading[id] = pending;
    try {
      await pending.ready;
    } catch (_) {
      // Only a viewer who switched to this episode should see the failure.
    } finally {
      if (preloading[id] == pending) preloading.remove(id);
    }
  }

  VideoPlayerController episodeController(
    Uri uri, {
    Duration? start,
    bool automatic = false,
    bool preload = false,
    bool distant = false,
  }) {
    final format = videoFormatHint(uri);
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final androidHls = android && format == VideoFormat.hls;
    return VideoPlayerController.networkUrl(
      uri,
      formatHint: format,
      // The Android plugin consumes this local option before creating the HTTP
      // data source. Never forward app credentials to signed media URLs.
      httpHeaders: {
        if (android && start != null && start.inMilliseconds > 0)
          _startPositionHeader: '${start.inMilliseconds}',
        if (androidHls) _scopeHeader: cacheScope,
        if (androidHls && preload && preferredQuality == 'Auto')
          'X-ReelMax-Preload': distant ? '2' : '1',
        if (androidHls && !automatic && preferredQuality != 'Auto')
          _initialQualityHeader: '${qualityPixels(preferredQuality)}',
      },
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
  }

  Future<void> restorePosition(
    VideoPlayerController controller,
    Duration position,
  ) async {
    if (controller.httpHeaders[_startPositionHeader] ==
        '${position.inMilliseconds}') {
      // Media3 already prepared this frame. Seed Flutter before the first
      // position poll so play() cannot write a zero offset to history.
      controller.value = controller.value.copyWith(position: position);
    } else {
      await controller.seekTo(position);
    }
  }

  bool keepPreload(int id) =>
      neighbours.contains(id) ||
      (index + 2 < episodes.length &&
          id == integer(episodes[index + 2]['id']) &&
          (preloading.containsKey(integer(episodes[index + 1]['id'])) ||
              cachedEpisodes.containsKey(integer(episodes[index + 1]['id']))));

  void cancelPreloads({int? destination}) {
    for (final id in preloading.keys.toList()) {
      if (id == destination) continue;
      if (cachedEpisodes.containsKey(destination) && keepPreload(id)) {
        continue;
      }
      if (preloading.containsKey(destination) &&
          index + 1 < episodes.length &&
          id == integer(episodes[index + 1]['id'])) {
        continue;
      }
      preloading.remove(id)!.cancel.complete();
    }
  }

  Future<void> preloadEpisode(
    Json episode,
    SkitApi source,
    Completer<void> cancel,
    Completer<void> open,
    Future<Uri>? pendingUrl,
  ) async {
    final id = integer(episode['id']);
    final token = source.token;
    final epoch = preloadEpoch;
    bool relevant() =>
        mounted &&
        !cancel.isCompleted &&
        !memoryConstrained &&
        foreground &&
        epoch == preloadEpoch &&
        source.token == token &&
        keepPreload(id);
    VideoPlayerController? controller;
    try {
      final warm = widget.firstEpisode?.takeNext(id);
      controller = warm?.controller;
      // Let prepareNeighbour register this task before reserving a spare slot.
      final uri = warm != null
          ? await Future.value(Uri.parse(warm.controller.dataSource))
          : await Future.any<Uri?>([
              pendingUrl ??
                  source.playbackUri(
                    widget.skit.serverId!,
                    id,
                    cancelled: cancel.future,
                  ),
              cancel.future.then((_) => null),
            ]);
      if (uri == null || !relevant()) return;
      if (!open.isCompleted) {
        final next =
            index + 1 < episodes.length &&
            id == integer(episodes[index + 1]['id']);
        // Resolve the spare slot while the API connection is warm.
        if (next &&
            index + 2 < episodes.length &&
            cachedEpisodes.length <= 1 &&
            preloading.length == 1) {
          unawaited(prepareNeighbour(episodes[index + 2], urlOnly: true));
        }
        // At the start of a series the previous slot is free for a second forward swipe.
        final spare = index == 0 && cachedEpisodes.length <= 1;
        final warmNext =
            (next || spare) &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android &&
            ((loading &&
                    video == null &&
                    positions[integer(current['id'])] == null) ||
                (sinceSwitch.isRunning &&
                    sinceSwitch.elapsedMilliseconds < 2000 &&
                    video != null &&
                    !video!.value.isBuffering &&
                    shouldPlay)) &&
            preferredQuality == 'Auto' &&
            videoFormatHint(uri) == VideoFormat.hls;
        if (warm == null && !warmNext) {
          await Future.any([open.future, cancel.future]);
          if (!relevant()) return;
        }
      }
      trimCache(2);
      controller ??= episodeController(
        uri,
        start: positions[id],
        preload: true,
        distant:
            index + 2 < episodes.length &&
            id == integer(episodes[index + 2]['id']),
      );
      preparingVideo[cancel] = controller;
      // Initializing prepares/buffers the source without background playback.
      if (warm == null) {
        await initializeVideo(controller, cancelled: cancel.future);
      } else if (!await Future.any([
        warm.ready,
        cancel.future.then((_) => false),
      ])) {
        return;
      }
      if (!relevant()) return;
      // A neighbour that won the cold-start race can yield the rest of its segment.
      if (!open.isCompleted) {
        final channel = _trackChannelFor(controller);
        parked[cancel] = channel;
        unawaited(setTransferParked(channel, true));
        await Future.any([open.future, cancel.future]);
        if (!relevant()) return;
        resumeTransfer(cancel);
      }
      final position = positions[id];
      if (position != null) await restorePosition(controller, position);
      if (!relevant() || cachedEpisodes.containsKey(id)) return;
      final entry = _CachedEpisode(controller, 'Auto', {'Auto': uri}, false);
      cacheEpisode(id, entry);
      controller = null; // The cache now owns this controller.
      if (preferredQuality != 'Auto' || entry.initialPixels != null) {
        unawaited(readQualities(entry));
      }
      if (mounted) setState(() {});
    } finally {
      preparingVideo.remove(cancel);
      parked.remove(cancel);
      if (controller != null) await releaseVideo(controller);
    }
  }

  bool loading = true, mutating = false, paused = false, foreground = true;
  bool waitingForMotion = false;
  bool advancing = false;
  String? error;
  Future<void> Function()? retryAction;
  int generation = 0;
  var selectionEnded = Completer<void>();

  int beginSelection() {
    preloadingAllowed = false;
    // Wake the obsolete initialization now so it can release its decoder.
    if (generation > 0) {
      selectionEnded.complete();
      selectionEnded = Completer<void>();
    }
    return ++generation;
  }

  bool started = false;
  final qualityOptions = ValueNotifier<Map<String, Uri>>({});
  Map<String, Uri> get qualities => qualityOptions.value;
  set qualities(Map<String, Uri> value) => qualityOptions.value = value;
  String quality = 'Auto';
  String preferredQuality = 'Auto';
  bool overlayOpen = false;
  Timer? controlsTimer;
  bool controlsVisible = true;
  bool scrubbing = false;
  VideoPlayerController? speedController;
  bool speedWasPaused = false;

  void revealControls() {
    controlsTimer?.cancel();
    controlsTimer = null;
    if (mounted && !controlsVisible) setState(() => controlsVisible = true);
  }

  void syncControls() {
    if (paused ||
        overlayOpen ||
        loading ||
        error != null ||
        !foreground ||
        scrubbing) {
      revealControls();
      return;
    }
    if (!controlsVisible || controlsTimer != null) return;
    controlsTimer = Timer(const Duration(seconds: 2), () {
      controlsTimer = null;
      if (mounted &&
          !paused &&
          !overlayOpen &&
          !scrubbing &&
          foreground &&
          !loading &&
          error == null) {
        setState(() => controlsVisible = false);
      }
    });
  }

  Future<void> startSpeed(LongPressStartDetails details) async {
    final width = MediaQuery.sizeOf(context).width;
    if (details.localPosition.dx > width * .28 &&
        details.localPosition.dx < width * .72) {
      return;
    }
    final controller = video;
    if (controller == null ||
        loading ||
        overlayOpen ||
        controller.value.hasError) {
      return;
    }
    speedWasPaused = paused;
    setState(() => speedController = controller);
    await controller.setPlaybackSpeed(2);
    if (mounted && speedController == controller) await controller.play();
  }

  void endSpeed() {
    final controller = speedController;
    if (controller == null) return;
    speedController = null;
    unawaited(controller.setPlaybackSpeed(1));
    if (speedWasPaused) unawaited(controller.pause());
    if (mounted) setState(() {});
    syncControls();
  }

  Widget chrome(Widget child, {Offset hidden = const Offset(0, -.55)}) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : controlsVisible
        ? motion
        : const Duration(milliseconds: 200);
    return IgnorePointer(
      ignoring: !controlsVisible,
      child: AnimatedSlide(
        offset: controlsVisible ? Offset.zero : hidden,
        duration: duration,
        curve: controlsVisible ? Curves.easeOutCubic : Curves.easeIn,
        child: AnimatedOpacity(
          opacity: controlsVisible ? 1 : 0,
          duration: duration,
          child: child,
        ),
      ),
    );
  }

  bool loginPromptOpen = false;
  bool get needsLogin =>
      episodes.isNotEmpty &&
      integer(current['isLogin']) == 1 &&
      !AccountScope.of(context).signedIn;
  Json get current => episodes[index];
  SkitApi get api => AccountScope.of(context).api!;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started) {
      started = true;
      historyAccount = AccountScope.of(context);
      loadEpisodes();
    }
  }

  Future<void> loadEpisodes() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final first = widget.firstEpisode;
      final knownId = widget.initialDramaId;
      final source = api;
      final session = source.catalogIdentity('skit/dramaList');
      Future<Uri>? authorization;
      List<Json> refreshed = [];
      if (!initialEpisodeResolved &&
          first != null &&
          first.api == api &&
          first.skitId == widget.skit.serverId &&
          (first.id == widget.initialDramaId ||
              (widget.initialDramaId == null && index == 0)) &&
          first.valid) {
        final rows = await first.episodes;
        if (!mounted) return;
        if (first.valid) refreshed = rows;
      }
      if (refreshed.isEmpty) {
        final list = source.episodeList(
          widget.skit.serverId!,
          AccountScope.of(context).user?.id ?? 0,
        );
        // History and explicit episode selections already have an ID. Ask
        // for authorization concurrently, but never open media before checks.
        if (!initialEpisodeResolved &&
            first == null &&
            widget.allowEarlyAuthorization &&
            knownId != null &&
            knownId > 0 &&
            foreground &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android) {
          authorization = source.playbackUri(
            widget.skit.serverId!,
            knownId,
            cancelled: selectionEnded.future,
          );
          // The list may reject the selection or fail before we await it.
          authorization.ignore();
        }
        refreshed = await list;
      }
      if (!mounted) return;
      if (source != api ||
          session != source.catalogIdentity('skit/dramaList')) {
        return loadEpisodes();
      }
      // Login can change which episodes are returned and their order.
      final target = episodes.isEmpty
          ? widget.initialDramaId
          : integer(current['id']);
      episodes = refreshed;
      if (episodes.isEmpty) {
        setState(() {
          loading = false;
          error = tr(context, 'No episodes available.', '暂无可播放剧集。');
        });
        return;
      }
      final requested = episodes.indexWhere((e) => integer(e['id']) == target);
      if (requested >= 0) {
        index = requested;
        if (!initialEpisodeResolved && widget.initialPosition > Duration.zero) {
          positions[integer(current['id'])] = widget.initialPosition;
        }
      } else if (!initialEpisodeResolved && target != null) {
        // A removed episode must not transfer its offset to a different one.
        index = 0;
      }
      initialEpisodeResolved = true;
      index = index.clamp(0, episodes.length - 1);
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && pages.hasClients) pages.jumpToPage(index);
      });
      await startVideo(authorization: requested >= 0 ? authorization : null);
    } catch (e) {
      await playbackFailed(e);
    }
  }

  String get videoError =>
      tr(context, 'Video could not be loaded. Please retry.', '视频加载失败，请重试。');

  Future<void> sourceFailed(Object failure) async {
    if (!mounted) return;
    if (!sourceRetried &&
        failure is PlatformException &&
        failure.message?.contains('Source error') == true &&
        cacheToken == api.token) {
      await startVideo(refreshSource: true);
      return;
    }
    await playbackFailed(failure);
  }

  Future<void> playbackFailed(Object failure) async {
    if (!mounted) return;
    final login =
        failure is ApiException && failure.code == 401 && api.token == null;
    setState(() {
      loading = false;
      if (login && episodes.isNotEmpty) {
        current['isLogin'] = 1;
      } else {
        error = failure is TimeoutException || failure is PlatformException
            ? videoError
            : englishApiMessage('$failure');
      }
    });
    if (login) await promptLogin();
  }

  bool get shouldPlay =>
      mounted &&
      foreground &&
      !paused &&
      !overlayOpen &&
      !loading &&
      !advancing &&
      error == null &&
      cacheToken == historyAccount?.api?.token;

  void attachVideo(
    VideoPlayerController? controller, {
    bool recovering = false,
  }) {
    playbackWatch?.cancel();
    video?.removeListener(onVideo);
    video = controller;
    waitingForMotion =
        controller != null &&
        controller.httpHeaders.containsKey(_startPositionHeader) &&
        controller.value.isBuffering;
    if (controller == null) return;
    controller.addListener(onVideo);
    var canRebuild = !recovering;
    playbackWatch = watchPlayback(
      controller,
      recovering: recovering,
      shouldPlay: () => shouldPlay && !scrubbing,
      onStable: () => canRebuild = true,
      onStalled: () {
        if (canRebuild) {
          unawaited(replaceVideo(quality, recovering: true));
          return;
        }
        // Do not rebuild in a loop if playback never recovered.
        unawaited(controller.pause());
        setState(() {
          error = videoError;
          retryAction = () => replaceVideo(quality);
        });
      },
    );
  }

  Future<void> startVideo({
    bool refreshSource = false,
    bool automatic = false,
    Future<Uri>? authorization,
  }) async {
    sourceRetried = refreshSource;
    retryAction = null;
    scrubbing = false;
    endSpeed();
    revealControls();
    final attempt = beginSelection();
    final id = integer(current['id']);
    if (attempt != 1 || widget.firstEpisode?.id != id) {
      widget.firstEpisode?.dispose();
    }
    cancelPreloads(destination: cacheToken == api.token ? id : null);
    final target = preloading[id];
    if (target != null) {
      if (!target.open.isCompleted) target.open.complete();
      final incoming = preparingVideo[target.cancel];
      if (incoming != null &&
          incoming.httpHeaders.containsKey('X-ReelMax-Preload') &&
          !parked.containsKey(target.cancel)) {
        unawaited(setTransferParked(_trackChannelFor(incoming), false));
      } else {
        resumeTransfer(target.cancel);
      }
    }
    rememberActive();
    final old = video;
    final previous = activeEpisodeId;
    attachVideo(null);
    activeEpisodeId = null;
    setState(() {
      loading = !cachedEpisodes.containsKey(id);
      error = null;
      if (!refreshSource) paused = false;
      qualities = {};
      quality = 'Auto';
    });
    final pause = old?.pause();
    if (preloading.containsKey(id)) {
      // Stop obsolete transfers before waiting for the native pause reply.
      for (final stale in cachedEpisodes.keys.toSet().difference(neighbours)) {
        evictEpisode(stale);
      }
    }
    await pause;
    if (!mounted || attempt != generation) return;
    if (previous != id && cacheToken == api.token) {
      final channel = cachedEpisodes[previous]?.trackChannel;
      if (channel != null) unawaited(setTransferParked(channel, true));
    }
    if (cacheSessionSet && cacheToken != api.token) {
      cacheScope = '${++_nextScope}';
      final previous = cachedEpisodes.values.toList();
      cachedEpisodes.clear();
      positions.clear();
      viewedEpisodes.clear();
      for (final entry in previous) {
        await entry.controller.dispose();
      }
      if (!mounted || attempt != generation) return;
    }
    cacheToken = api.token;
    cacheSessionSet = true;
    historyScope = historyAccount!.historyScope;
    if (needsLogin) {
      setState(() => loading = false);
      await promptLogin();
      return;
    }
    if (integer(current['needPay']) == 1 &&
        integer(current['isUnlocked']) != 1) {
      setState(() => loading = false);
      return;
    }
    // Share a warm start, but don't leave a visible page behind a slow preload.
    final pending = preloading[id];
    if (pending != null) {
      try {
        try {
          await pending.ready.timeout(const Duration(seconds: 3));
        } on TimeoutException {
          // A slow URL may be stale. A decoder already filling its first
          // segment should keep those bytes instead of starting over.
          if (!mounted || attempt != generation) return;
          if (!preparingVideo.containsKey(pending.cancel)) rethrow;
          await pending.ready.timeout(const Duration(seconds: 3));
        }
      } on TimeoutException {
        if (!mounted || attempt != generation) return;
        if (preloading[id] == pending) {
          preloading.remove(id)!.cancel.complete();
        }
      } catch (e) {
        if (attempt == generation) await sourceFailed(e);
        return;
      }
    }
    if (!mounted || attempt != generation) return;
    final cached = cachedEpisodes.remove(id);
    if (cached != null && !cached.controller.value.hasError) {
      cachedEpisodes[id] = cached;
      // Clear the completed state before attaching the auto-advance listener.
      // Otherwise pause/play notifications can advance this episode again.
      if (cached.controller.value.isCompleted ||
          (cached.controller.value.duration > Duration.zero &&
              cached.controller.value.position >=
                  cached.controller.value.duration)) {
        await cached.controller.seekTo(Duration.zero);
        if (!mounted || attempt != generation) return;
        cached.paused = false;
        positions[id] = Duration.zero;
      }
      activeEpisodeId = id;
      attachVideo(cached.controller);
      setState(() {
        loading = false;
        paused = cached.paused;
        quality = cached.quality;
        qualities = Map.of(cached.qualities);
      });
      if (foreground && !paused && !overlayOpen) await video!.play();
      if (!mounted || attempt != generation) return;
      syncControls();
      unawaited(readQualities(cached));
      syncPreloads();
      return;
    }
    if (cached != null) unawaited(releaseVideo(cached.controller));
    trimCache(2);
    setState(() => loading = true);
    VideoPlayerController? controller;
    try {
      final first = widget.firstEpisode;
      if (attempt == 1 &&
          first != null &&
          first.valid &&
          first.api == api &&
          first.skitId == widget.skit.serverId &&
          first.id == id &&
          FirstEpisode.free(current, first.skitId)) {
        controller = await first.take();
        if (mounted &&
            attempt == generation &&
            foreground &&
            !memoryConstrained &&
            first.valid) {
          // Hand over both slots before releasing the detail reservation.
          for (final row in episodes.skip(index + 1).take(2)) {
            final nextId = integer(row['id']);
            if (!first._neighbours.containsKey(nextId) &&
                first._resolving?.id != nextId) {
              break;
            }
            unawaited(prepareNeighbour(row, urlOnly: true));
          }
        }
        first.dispose();
        if (!mounted || attempt != generation || cacheToken != api.token) {
          if (controller != null) await releaseVideo(controller);
          if (mounted && attempt == generation) await loadEpisodes();
          return;
        }
        if (controller != null) {
          sinceSwitch
            ..reset()
            ..start();
        }
      }
      final uri = controller != null
          ? Uri.parse(controller.dataSource)
          : await (authorization ??
                api.playbackUri(
                  widget.skit.serverId!,
                  id,
                  cancelled: selectionEnded.future,
                ));
      if (!mounted || attempt != generation) return;
      if (cacheToken != api.token) return loadEpisodes();
      controller ??= episodeController(
        uri,
        start: positions[id],
        automatic: automatic,
      );
      final ready = controller.value.isInitialized
          ? Future<void>.value()
          : initializeVideo(controller, cancelled: selectionEnded.future);
      // Resolve redirects while Media3 fills the initial buffer.
      if (controller.formatHint == VideoFormat.hls &&
          foreground &&
          !memoryConstrained &&
          !refreshSource &&
          index + 1 < episodes.length &&
          cachedEpisodes.length + preloading.length < 2) {
        unawaited(prepareNeighbour(episodes[index + 1], urlOnly: true));
      }
      await ready;
      if (!mounted || attempt != generation) {
        await releaseVideo(controller);
        return;
      }
      final savedPosition = positions[id];
      if (savedPosition != null && savedPosition > Duration.zero) {
        await restorePosition(controller, savedPosition);
      }
      if (!mounted || attempt != generation) {
        await controller.dispose();
        return;
      }
      qualities = {'Auto': uri};
      final entry = _CachedEpisode(
        controller,
        'Auto',
        Map.of(qualities),
        false,
      );
      activeEpisodeId = id;
      cacheEpisode(id, entry);
      attachVideo(controller);
      // Media3 is READY before Flutter receives the first buffer sample.
      // Don't wait another platform round trip to start the next playlist.
      if (foreground && !paused && !overlayOpen) {
        final playing = controller.play();
        if (!kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android &&
            controller.formatHint == VideoFormat.hls &&
            !controller.value.isBuffering &&
            controller.value.buffered.isEmpty &&
            savedPosition == null &&
            index + 1 < episodes.length) {
          final next = preloading[integer(episodes[index + 1]['id'])];
          // An in-flight neighbour will park itself once ready.
          if (next != null &&
              !next.open.isCompleted &&
              !preparingVideo.containsKey(next.cancel)) {
            sinceSwitch
              ..reset()
              ..start();
            next.open.complete();
          }
        }
        await playing;
      }
      if (!mounted || attempt != generation) return;
      setState(() => loading = false);
      syncControls();
      unawaited(readQualities(entry, automatic: automatic));
      syncPreloads();
    } catch (e) {
      if (controller != null && video != controller) {
        await releaseVideo(controller);
      }
      if (attempt == generation) await sourceFailed(e);
    }
  }

  void resumeTransfer(Completer<void> cancel) {
    final channel = parked.remove(cancel);
    if (channel != null) unawaited(setTransferParked(channel, false));
  }

  Future<void> setTransferParked(MethodChannel channel, bool park) async {
    try {
      await channel.invokeMethod<void>(park ? 'park' : 'resumeTransfer');
    } on MissingPluginException {
      // The inactive player may already have been evicted.
    } on PlatformException {
      // A failed bandwidth hint must not stop the new episode.
    }
  }

  Future<void> promptLogin() async {
    if (loginPromptOpen || !mounted) return;
    final attempt = generation;
    loginPromptOpen = true;
    overlayOpen = true;
    var signedIn = false;
    try {
      signedIn = await requireAccount(context);
    } finally {
      loginPromptOpen = false;
      overlayOpen = false;
    }
    if (mounted && attempt == generation && signedIn) {
      await loadEpisodes();
    }
  }

  Future<void> recordView(int id) async {
    final body = {'skitId': widget.skit.serverId, 'dramaId': id};
    try {
      await api.post('viewLog/record', body);
    } catch (_) {
      /* Playback remains usable when analytics is unavailable. */
    }
  }

  Future<void> readQualities(
    _CachedEpisode entry, {
    bool automatic = false,
  }) async {
    if (entry.qualitiesLoading) return;
    if (entry.qualitiesLoaded) return applyQuality(entry);
    final uri = entry.qualities['Auto']!;
    // MP4 is already fetched by the player. Downloading it again here just to
    // look for an HLS manifest wastes bandwidth, memory and battery.
    if (videoFormatHint(uri) != VideoFormat.hls) {
      entry.qualitiesLoaded = true;
      return;
    }
    entry.qualitiesLoading = true;
    const maxManifestBytes = 256 * 1024;
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final channel = _trackChannelFor(entry.controller);
        try {
          final tracks = await channel.invokeMapMethod<String, int>('variants');
          if (tracks != null) {
            entry.trackChannel = channel;
            for (final track in tracks.entries) {
              final variant = Uri.parse(track.key);
              final label = hlsQuality(variant, track.value);
              if (label != null) entry.qualities[label] = variant;
            }
            entry.qualitiesLoaded = true;
            return;
          }
        } on MissingPluginException {
          // Older builds can still play an individual variant URL.
        }
      }
      final response = await api.client
          .send(http.Request('GET', uri))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > maxManifestBytes) {
        await response.stream.listen(null).cancel();
        return;
      }
      final bytes = await response.stream
          .fold<List<int>>(<int>[], (bytes, chunk) {
            if (!mounted || bytes.length + chunk.length > maxManifestBytes) {
              throw const FormatException('HLS manifest read cancelled');
            }
            bytes.addAll(chunk);
            return bytes;
          })
          .timeout(const Duration(seconds: 8));
      final manifest = utf8.decode(bytes);
      if (!manifest.trimLeft().startsWith('#EXTM3U')) return;
      final variants = hlsVariants(manifest, uri);
      // Retain even single-quality results when revisiting a cached episode.
      entry.qualities = variants;
      entry.qualitiesLoaded = true;
    } catch (_) {
      // Automatic playback remains usable if optional quality lookup fails.
    } finally {
      entry.qualitiesLoading = false;
      if (entry.qualitiesLoaded) {
        if (automatic && mounted && entry.controller == video) {
          setState(() => qualities = Map.of(entry.qualities));
        } else {
          await applyQuality(entry, initial: true);
        }
      }
    }
  }

  Future<void> applyQuality(
    _CachedEpisode entry, {
    bool initial = false,
  }) async {
    if (!mounted || !cachedEpisodes.containsValue(entry)) return;
    final target = entry.qualities.containsKey(preferredQuality)
        ? preferredQuality
        : 'Auto';
    // The preference may have changed while this episode was preparing.
    if (target != entry.quality ||
        (initial &&
            entry.trackChannel != null &&
            entry.initialPixels != null)) {
      final channel = entry.trackChannel;
      if (channel == null) {
        if (entry.controller == video) await replaceVideo(target);
        return;
      }
      Future<bool> select(String? url, {bool preselect = false}) async {
        try {
          return await channel.invokeMethod<bool>(
                preselect ? 'preselect' : 'select',
                url,
              ) ==
              true;
        } on PlatformException {
          return false;
        } on MissingPluginException {
          return false;
        }
      }

      final refreshPreload =
          entry.controller != video &&
          entry.controller.value.position == Duration.zero &&
          (!initial || entry.initialPixels != '${qualityPixels(target)}') &&
          target != 'Auto';
      final applied = await select(
        target == 'Auto' ? null : entry.qualities[target]!.toString(),
        preselect: refreshPreload,
      );
      if (!mounted || !cachedEpisodes.containsValue(entry)) return;
      if (applied) {
        entry.quality = target;
      } else {
        // Keep the preference for later episodes. Only this decoder falls back.
        entry.qualitiesLoaded = false;
        if (target != 'Auto' && await select(null)) entry.quality = 'Auto';
      }
    }
    if (mounted && video == entry.controller) {
      setState(() {
        quality = entry.quality;
        qualities = Map.of(entry.qualities);
      });
    }
  }

  Future<void> qualityPanel() async {
    final entry = cachedEpisodes[activeEpisodeId];
    if (entry == null || video != entry.controller || overlayOpen) return;
    if (!entry.qualitiesLoaded) unawaited(readQualities(entry));
    overlayOpen = true;
    final selected = await showReelSheet<String>(
      context,
      (_) => ValueListenableBuilder<Map<String, Uri>>(
        valueListenable: qualityOptions,
        builder: (_, available, _) => QualityPanel(
          current: quality,
          options: available.keys.toList()
            ..sort((a, b) => qualityPixels(a).compareTo(qualityPixels(b))),
        ),
      ),
    );
    overlayOpen = false;
    if (!mounted) return;
    if (selected != null &&
        video == entry.controller &&
        qualities.containsKey(selected)) {
      preferredQuality = selected;
      for (final other in cachedEpisodes.values.toList()) {
        if (other != entry &&
            (other.trackChannel != null || !other.qualitiesLoaded)) {
          unawaited(readQualities(other));
        }
      }
      await applyQuality(entry);
    }
    if (!mounted) return;
    syncControls();
    if (video?.value.isPlaying != true || video?.value.isCompleted == true) {
      resumePlayback();
    }
  }

  Future<void> replaceVideo(String selected, {bool recovering = false}) async {
    if (cacheToken != api.token) return startVideo();
    endSpeed();
    retryAction = null;
    final position = video!.value.position;
    final id = activeEpisodeId!;
    positions[id] = position;
    final entry = cachedEpisodes.remove(id)!;
    final native = entry.trackChannel != null;
    final attempt = beginSelection();
    final old = video!;
    attachVideo(null);
    setState(() {
      loading = true;
      error = null;
    });
    await releaseVideo(old);
    if (!mounted || attempt != generation) return;
    final uri = entry.qualities[native ? 'Auto' : selected]!;
    final replacement = episodeController(uri, start: position);
    try {
      await initializeVideo(replacement, cancelled: selectionEnded.future);
      if (!mounted || attempt != generation) {
        await releaseVideo(replacement);
        return;
      }
      await restorePosition(replacement, position);
      if (!mounted || attempt != generation) {
        await replacement.dispose();
        return;
      }
      final next = _CachedEpisode(
        replacement,
        native ? 'Auto' : selected,
        Map.of(entry.qualities),
        paused,
      )..qualitiesLoaded = !native;
      activeEpisodeId = id;
      cacheEpisode(id, next);
      attachVideo(replacement, recovering: recovering);
      if (!paused && foreground && !overlayOpen) await replacement.play();
      if (mounted && attempt == generation) {
        setState(() {
          quality = next.quality;
          qualities = Map.of(next.qualities);
          loading = false;
        });
        if (native) unawaited(readQualities(next));
        syncControls();
        syncPreloads();
      }
    } catch (e) {
      if (video != replacement) await releaseVideo(replacement);
      if (mounted && attempt == generation && !native && selected != 'Auto') {
        // A failed individual variant can still play through the master.
        await startVideo(refreshSource: true, automatic: true);
        return;
      }
      if (attempt == generation) await sourceFailed(e);
    }
  }

  void onVideo() {
    if (!mounted || video == null) return;
    final value = video!.value;
    if (waitingForMotion && !value.isBuffering) {
      setState(() => waitingForMotion = false);
    }
    // A native source error replaces the value with an empty position.
    if (value.isInitialized && activeEpisodeId != null) {
      positions[activeEpisodeId!] = resumePosition(video!);
    }
    final id = activeEpisodeId;
    if (value.isPlaying && !value.isBuffering && id != null) {
      if (viewedEpisodes.add(id)) unawaited(recordView(id));
      if (DateTime.now().difference(lastHistorySave).inSeconds >= 5) {
        saveHistory();
      }
    }
    syncControls();
    if (value.hasError && error == null) {
      // Android reports an expired HLS segment as a generic source error.
      if (shouldPlay &&
          !scrubbing &&
          !sourceRetried &&
          value.errorDescription!.contains('Source error')) {
        unawaited(startVideo(refreshSource: true));
        return;
      }
      setState(() => error = videoError);
    }
    if (value.isCompleted) unawaited(advanceEpisode());
    if (!value.hasError && !value.isCompleted) syncPreloads();
  }

  void resumePlayback() {
    if (!shouldPlay || scrubbing || video == null) return;
    // Completion can arrive while the menu is open, with no later player event.
    if (video!.value.isCompleted) {
      unawaited(advanceEpisode());
    } else if (!video!.value.isPlaying) {
      unawaited(video!.play());
    }
  }

  Future<void> advanceEpisode() async {
    if (!shouldPlay ||
        scrubbing ||
        index + 1 >= episodes.length ||
        activeEpisodeId != integer(current['id']) ||
        !pages.hasClients) {
      return;
    }
    final attempt = generation;
    advancing = true;
    try {
      // Switch now. The destination shares any in-flight preload with manual swipes.
      cachedEpisodes[integer(episodes[index + 1]['id'])]?.paused = false;
      await pages.nextPage(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    } finally {
      advancing = false;
    }
    // A reverse drag can cancel the animation before onPageChanged fires.
    if (attempt == generation &&
        shouldPlay &&
        video?.value.isCompleted == true) {
      await startVideo();
    }
  }

  VideoPlayerController? pageVideo(int page) {
    final controller =
        cachedEpisodes[integer(episodes[page]['id'])]?.controller;
    return controller?.value.isInitialized == true &&
            controller?.value.hasError == false
        ? controller
        : null;
  }

  Future<void> action(String path, Json body, {bool reload = false}) async {
    final target = episodes
        .where((e) => e['id'] == body['dramaId'])
        .firstOrNull;
    if (mutating || !await requireAccount(context)) return;
    if (!mounted || mutating) return;
    final flag = switch (path) {
      'skit/likeDrama' => 'isLiked',
      'skit/collectDrama' => 'isCollected',
      _ => null,
    };
    final previous = flag == null ? null : target?[flag];
    setState(() {
      mutating = true;
      error = null;
      retryAction = null;
      if (flag != null) target?[flag] = body['status'];
    });
    try {
      await api.post(path, body);
      if (!mounted) return;
      if (reload) {
        await loadEpisodes();
        if (!mounted) return;
        await AccountScope.of(context).reloadProfile();
      }
    } catch (e) {
      // Restore the episode that was tapped, even if the viewer has moved on.
      if (flag != null) target?[flag] = previous;
      if (mounted && current['id'] == body['dramaId']) {
        if (path == 'skit/buyDrama' &&
            e is ApiException &&
            RegExp(
              r'(insufficient|not enough).*(balance|coins|funds)|balance.*insufficient',
              caseSensitive: false,
            ).hasMatch(e.toString())) {
          await openProducts();
          return;
        }
        setState(() {
          error = englishApiMessage('$e');
          retryAction = () => action(path, body, reload: reload);
        });
      }
    } finally {
      if (mounted) setState(() => mutating = false);
    }
  }

  Future<void> unlock() async {
    if (mutating || episodes.isEmpty) return;
    if (!await requireAccount(context) || !mounted || mutating) return;
    final balance = AccountScope.of(context).user?.balance;
    if (balance != null && balance < integer(current['coin'])) {
      await openProducts();
      return;
    }
    await action('skit/buyDrama', {
      'skitId': widget.skit.serverId,
      'dramaId': current['id'],
    }, reload: true);
  }

  Future<void> openProducts() async {
    if (overlayOpen) return;
    overlayOpen = true;
    setState(() {
      error = null;
      retryAction = null;
    });
    try {
      await video?.pause();
      if (!mounted) return;
      await showStoreDrawer(context);
      if (!mounted) return;
      await AccountScope.of(context).reloadProfile();
      if (mounted) await loadEpisodes();
    } finally {
      overlayOpen = false;
      if (mounted && foreground && !paused) await video?.play();
    }
  }

  Future<void> panel() async {
    if (overlayOpen) return;
    overlayOpen = true;
    final wasPlaying = !paused && video?.value.isPlaying == true;
    await video?.pause();
    if (!mounted) return;
    final selected = await showReelSheet<int>(
      context,
      (_) => EpisodePanel(
        current: index + 1,
        wasPlaying: wasPlaying,
        locks: episodes
            .map(
              (e) =>
                  integer(e['needPay']) == 1 && integer(e['isUnlocked']) != 1,
            )
            .toList(),
        allowLockedSelection: true,
      ),
    );
    overlayOpen = false;
    if (!mounted) return;
    if (selected != null && selected - 1 != index) {
      pages.jumpToPage(selected - 1);
    } else {
      syncControls();
      if (!paused && foreground) await video?.play();
    }
  }

  Future<void> share() async {
    try {
      final result = await api.post('share/generate', {
        'skitId': widget.skit.serverId,
        'dramaId': current['id'],
      });
      final url = result is String
          ? result
          : string(object(result)['url'] ?? object(result)['shareUrl']);
      if (url.isEmpty) {
        throw const ApiException(
          'The share link is unavailable. Please try again.',
        );
      }
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) {
        await showReelDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(tr(context, 'Share link copied', '分享链接已复制')),
            content: SelectableText(url),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = englishApiMessage('$e'));
    }
  }

  Widget _moreMenuLabel(IconData icon, String label) => Row(
    children: [
      Icon(icon, size: 20, color: const Color(0xffdce0e3)),
      const SizedBox(width: 12),
      Text(label, style: type(14, weight: 550, height: 1.2)),
    ],
  );

  Future<void> more(String value) async {
    overlayOpen = true;
    await video?.pause();
    if (!mounted) return;
    if (value == 'share') {
      await share();
    } else {
      await Navigator.of(context).push(
        reelRoute(
          value == 'comments'
              ? LiveBubbles(
                  skitId: widget.skit.serverId!,
                  dramaId: integer(current['id']),
                  seconds: video?.value.position.inSeconds ?? 0,
                )
              : LiveFeedback(
                  kind: 'report',
                  skitId: widget.skit.serverId,
                  dramaId: integer(current['id']),
                ),
        ),
      );
    }
    overlayOpen = false;
    resumePlayback();
  }

  @override
  void didHaveMemoryPressure() {
    // Stop speculative buffering for this page after an OS memory warning.
    // Positions remain available if an evicted episode is opened again.
    memoryConstrained = true;
    preloadEpoch++;
    unawaited(releaseInactiveEpisodes());
  }

  Future<void> releaseInactiveEpisodes() async {
    widget.firstEpisode?.dispose();
    cancelPreloads();
    // During a page switch startVideo temporarily detaches the old controller.
    // Preserve the destination if it is already cached/prepared.
    final retainedId =
        activeEpisodeId ??
        (episodes.isNotEmpty ? integer(current['id']) : null);
    final inactive = cachedEpisodes.keys
        .where((id) => id != retainedId)
        .toList();
    final removed = <_CachedEpisode>[];
    for (final id in inactive) {
      final entry = cachedEpisodes.remove(id)!;
      positions[id] = resumePosition(entry.controller);
      removed.add(entry);
    }
    if (removed.isEmpty) return;
    if (mounted) setState(() {});
    await Future.wait(removed.map((entry) => entry.controller.dispose()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) saveHistory();
    foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // Keep the current episode and its position, but release speculative
      // decoders/buffers while the app is genuinely in the background.
      preloadingAllowed = false;
      preloadEpoch++;
      unawaited(releaseInactiveEpisodes());
    }
    if (!foreground) endSpeed();
    revealControls();
    if (shouldPlay && !scrubbing) {
      resumePlayback();
      syncPreloads();
    } else {
      video?.pause();
    }
  }

  @override
  void dispose() {
    widget.firstEpisode?.dispose();
    saveHistory();
    controlsTimer?.cancel();
    generation++;
    selectionEnded.complete();
    cancelPreloads();
    WidgetsBinding.instance.removeObserver(this);
    attachVideo(null);
    for (final entry in cachedEpisodes.values) {
      unawaited(entry.controller.dispose());
    }
    cachedEpisodes.clear();
    qualityOptions.dispose();
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entrance =
        ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: entrance,
          child: RepaintBoundary(
            child: BackdropGroup(child: _playerStack(context)),
          ),
          builder: (_, child) {
            final waiting =
                entrance.status == AnimationStatus.forward &&
                loading &&
                video == null;
            return SolidGlassBackground(active: waiting, child: child!);
          },
        ),
        if (loading || (waitingForMotion && !paused && error == null))
          const IgnorePointer(
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }

  Widget episodeCover(Json episode) {
    final cover = string(episode['cover']).trim();
    final poster = widget.skit.image;
    final locked =
        integer(episode['needPay']) == 1 && integer(episode['isUnlocked']) != 1;
    final cached = Art.hasPreview(poster);
    final usePoster =
        cover.isEmpty || (!locked && cached && !Art.hasPreview(cover));
    return Art(
      usePoster ? poster : cover,
      eager: true,
      previewFromCache: true,
      cachedOnly: usePoster && cached && !locked,
      placeholderColor: locked ? Colors.black : Colors.transparent,
    );
  }

  // The non-overlapping chrome lenses can share one sample of the video.
  Widget _playerStack(BuildContext context) => Material(
    color: const Color(0xff131414),
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (episodes.isEmpty && loading) episodeCover(const {}),
        if (episodes.isNotEmpty)
          PageView.builder(
            controller: pages,
            scrollDirection: Axis.vertical,
            itemCount: episodes.length,
            onPageChanged: (value) {
              if (index != value) {
                sinceSwitch
                  ..reset()
                  ..start();
                final forward = value == index + 1;
                index = value;
                final canShare =
                    forward &&
                    !memoryConstrained &&
                    foreground &&
                    cacheToken == api.token &&
                    video?.formatHint == VideoFormat.hls;
                // Keep a requested episode in the same pool if the viewer
                // swipes back before the playback URL arrives.
                if (canShare && cachedEpisodes.length + preloading.length < 3) {
                  unawaited(prepareNeighbour(current));
                }
                final destination = integer(current['id']);
                final next = index + 1 < episodes.length
                    ? episodes[index + 1]
                    : null;
                final pendingNext = next == null
                    ? null
                    : preloading[integer(next['id'])];
                // Past the opening pair, the episode two pages behind can
                // give its slot to the next one. Keep the immediate rewind.
                final recycle =
                    canShare &&
                    next != null &&
                    pendingNext == null &&
                    preferredQuality == 'Auto' &&
                    !video!.value.isBuffering &&
                    cachedEpisodes.keys.any((id) => !neighbours.contains(id));
                final lead =
                    canShare &&
                    next != null &&
                    (preloading.containsKey(destination) ||
                        cachedEpisodes.containsKey(destination)) &&
                    // Don't uncap a neighbour already filling its first segment.
                    (pendingNext != null
                        ? !preparingVideo.containsKey(pendingNext.cancel)
                        : cachedEpisodes.length + preloading.length < 3 &&
                              !video!.value.isBuffering &&
                              (video!.value.buffered.isEmpty ||
                                  bufferedAhead(video!.value) >=
                                      const Duration(seconds: 4)));
                startVideo();
                // A swipe promoted an existing preload. Use the spare slot while it opens.
                if (lead) unawaited(prepareNeighbour(next));
                if (!lead && recycle) {
                  unawaited(prepareNeighbour(next, urlOnly: true));
                }
              }
            },
            itemBuilder: (context, i) => GestureDetector(
              key: ValueKey('live-video-gesture-$i'),
              behavior: HitTestBehavior.opaque,
              onLongPressStart: i == index ? startSpeed : null,
              onLongPressEnd: (_) => endSpeed(),
              onLongPressCancel: endSpeed,
              onTap: i == index && needsLogin
                  ? promptLogin
                  : i == index && video != null
                  ? () {
                      if (!controlsVisible) {
                        revealControls();
                        syncControls();
                        return;
                      }
                      revealControls();
                      setState(() => paused = !paused);
                      paused ? video!.pause() : video!.play();
                      syncControls();
                    }
                  : null,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (pageVideo(i) case final controller?)
                    VideoCover(controller: controller)
                  else
                    episodeCover(episodes[i]),
                  if (i == index &&
                      speedController == null &&
                      (paused || (!loading && needsLogin)))
                    const Center(
                      child: Icon(Icons.play_arrow_rounded, size: 86),
                    ),
                ],
              ),
            ),
          ),
        Positioned(
          top: pageTop(context),
          left: 18,
          child: chrome(
            CircleControl(
              label: 'Back',
              size: 44,
              onTap: () => Navigator.pop(context),
              child: const Icon(Icons.chevron_left),
            ),
          ),
        ),
        Positioned(
          top: pageTop(context) + 9,
          left: 78,
          right: 78,
          child: chrome(
            Text(
              'Episodes ${(index + 1).toString().padLeft(2, '0')}',
              textAlign: TextAlign.center,
              style: type(20, weight: 750),
            ),
          ),
        ),
        if (episodes.isNotEmpty)
          Positioned(
            top: pageTop(context),
            right: 18,
            child: chrome(
              PopupMenuButton<String>(
                tooltip: tr(context, 'More options', '更多选项'),
                position: PopupMenuPosition.under,
                offset: const Offset(0, 10),
                constraints: const BoxConstraints(minWidth: 176, maxWidth: 220),
                menuPadding: const EdgeInsets.symmetric(vertical: 6),
                color: const Color(0xed202427),
                surfaceTintColor: Colors.transparent,
                shadowColor: const Color(0x66000000),
                elevation: 8,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: const BorderSide(color: Color(0x33ffffff)),
                ),
                onOpened: () {
                  overlayOpen = true;
                  revealControls();
                },
                onCanceled: () {
                  overlayOpen = false;
                  syncControls();
                  resumePlayback();
                },
                onSelected: more,
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'share',
                    child: _moreMenuLabel(
                      Icons.ios_share_rounded,
                      tr(context, 'Share', '分享'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'comments',
                    child: _moreMenuLabel(
                      Icons.chat_bubble_outline_rounded,
                      tr(context, 'Comments', '弹幕'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'report',
                    child: _moreMenuLabel(
                      Icons.flag_outlined,
                      tr(context, 'Report', '举报'),
                    ),
                  ),
                ],
                child: const Glass(
                  width: 44,
                  height: 44,
                  child: Center(child: Icon(Icons.more_horiz, size: 24)),
                ),
              ),
            ),
          ),
        if (episodes.isNotEmpty &&
            !loading &&
            !needsLogin &&
            integer(current['needPay']) == 1 &&
            integer(current['isUnlocked']) != 1)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 55),
              child: AccountCard(
                key: const ValueKey('episode-unlock-card'),
                backgroundColor: const Color(0xff1b1e20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock_outline, size: 36),
                    const SizedBox(height: 18),
                    AccountButton(
                      text: tr(
                        context,
                        'Unlock · ${current['coin']} coins',
                        '解锁 · ${current['coin']} 金币',
                      ),
                      onTap: mutating ? null : unlock,
                    ),
                    TextButton(
                      onPressed: mutating ? null : () => openProducts(),
                      child: const Text('Membership'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (episodes.isNotEmpty &&
            !(integer(current['needPay']) == 1 &&
                integer(current['isUnlocked']) != 1) &&
            !needsLogin)
          Positioned(
            right: 18,
            bottom: 105,
            child: chrome(
              Column(
                children: [
                  _control(
                    Icons.favorite,
                    'Like',
                    integer(current['isLiked']) == 1
                        ? const Color(0xffff456b)
                        : ink,
                    () => action('skit/likeDrama', {
                      'dramaId': current['id'],
                      'status': integer(current['isLiked']) == 1 ? 0 : 1,
                    }),
                    active: integer(current['isLiked']) == 1,
                    red: integer(current['isLiked']) == 1,
                    symbol: Glyph(
                      integer(current['isLiked']) == 1
                          ? 'player-heart-filled'
                          : 'player-heart',
                      size: 25,
                      color: integer(current['isLiked']) == 1
                          ? const Color(0xffff456b)
                          : ink,
                    ),
                  ),
                  _control(
                    Icons.bookmark,
                    integer(current['isCollected']) == 1 ? 'Saved' : 'Collect',
                    integer(current['isCollected']) == 1 ? accountGold : ink,
                    () => action('skit/collectDrama', {
                      'dramaId': current['id'],
                      'status': integer(current['isCollected']) == 1 ? 0 : 1,
                    }),
                    active: integer(current['isCollected']) == 1,
                    tint: integer(current['isCollected']) == 1
                        ? collectionYellow
                        : null,
                    symbol: Glyph(
                      integer(current['isCollected']) == 1
                          ? 'bookmark-active'
                          : 'player-bookmark',
                      size: 25,
                      color: integer(current['isCollected']) == 1
                          ? collectionYellow
                          : ink,
                    ),
                  ),
                  _control(
                    Icons.playlist_play,
                    'List',
                    ink,
                    panel,
                    symbol: const Glyph('player-queue', size: 25),
                  ),
                  _control(Icons.tune_rounded, quality, ink, qualityPanel),
                ],
              ),
              hidden: const Offset(.65, 0),
            ),
          ),
        if (error != null)
          Positioned(
            left: 24,
            right: 90,
            bottom: 145,
            child: AccountCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(error!, style: type(12), textAlign: TextAlign.center),
                  TextButton(
                    onPressed: () async {
                      if (retryAction != null) {
                        await retryAction!();
                        return;
                      }
                      if (episodes.isNotEmpty &&
                          integer(current['isLogin']) == 1 &&
                          !AccountScope.of(context).signedIn) {
                        if (!await requireAccount(context)) return;
                      }
                      if (mounted) loadEpisodes();
                    },
                    child: Text(tr(context, 'Retry', '重试')),
                  ),
                ],
              ),
            ),
          ),
        if (video?.value.isInitialized == true)
          Positioned(
            left: 24,
            right: 24,
            bottom: MediaQuery.paddingOf(context).bottom + 25,
            child: chrome(
              EpisodeSeekBar(
                key: ValueKey(video),
                controller: video!,
                shouldResume: () => shouldPlay,
                onScrubbing: (value) {
                  setState(() => scrubbing = value);
                  if (value) revealControls();
                  syncControls();
                },
              ),
              hidden: const Offset(0, .8),
            ),
          ),
        Positioned(
          left: 24,
          right: 24,
          bottom: MediaQuery.paddingOf(context).bottom + 52,
          child: IgnorePointer(
            child: AnimatedOpacity(
              key: const ValueKey('double-speed-indicator'),
              opacity: speedController == null ? 0 : 1,
              duration: const Duration(milliseconds: 180),
              child: Center(
                child: Glass(
                  dark: true,
                  radius: 24,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SpeedArrows(active: speedController != null),
                      const SizedBox(width: 6),
                      Text(
                        tr(context, '2x speed', '2 倍速播放'),
                        style: type(13, weight: 600),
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
  );
  Widget _control(
    IconData icon,
    String label,
    Color color,
    VoidCallback onTap, {
    Widget? symbol,
    bool active = false,
    bool red = false,
    Color? tint,
  }) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      children: [
        LikeFeedback(
          key: ValueKey(current['id']),
          active: active,
          color: color,
          child: CircleControl(
            label: label,
            selected: icon == Icons.favorite || icon == Icons.bookmark
                ? active
                : null,
            size: 47,
            red: red,
            tint: tint,
            onTap: mutating
                ? null
                : () {
                    revealControls();
                    onTap();
                    syncControls();
                  },
            child: symbol ?? Icon(icon, color: color, size: 25),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: type(11, color: color)),
      ],
    ),
  );
}
