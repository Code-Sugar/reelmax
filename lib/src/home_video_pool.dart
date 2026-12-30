import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import 'media.dart';
import 'api.dart' show ApiException;

int previewOffsetUs(int period, int elapsed) {
  final frame = period >= 8000 && period <= 85000 ? period : 33333;
  return ((frame + 1) ~/ 2 - elapsed) % frame;
}

/// A bounded decoder window shared by the hero, Next card and its animation.
class HomeVideoPool extends ChangeNotifier with WidgetsBindingObserver {
  HomeVideoPool() {
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    // A visible Android view (notably an emulator on startup/hot restart) can
    // already be inactive when this observer is attached, without a later
    // resumed event. Do not leave that first visible home window uninitialized.
    // Subsequent inactive events still pause normally below.
    foreground =
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.detached;
  }
  final _controllers = <String, VideoPlayerController>{};
  final _positions = <String, Duration>{};
  final _retries = <String, int>{};
  final _retryTimers = <String, Timer>{};
  final _watchdogs = <String, Timer>{};
  final _pending = <String, Completer<void>>{};
  Future<Uri> Function(String source, Future<void> cancelled)? resolveSource;
  List<String> _window = [];
  Set<String> _playing = {};
  bool foreground = true, _closed = false, _running = false;
  bool _interrupted = false;
  Timer? _releaseTimer;
  Timer? _previewStart;
  Timer? _phaseCheck;
  int _overlaps = 0;
  int _period = 33333;
  bool _stagger = true;
  final _denied = <String>{};
  VoidCallback? onLoginRequired;
  final _heroClock = Stopwatch();
  bool get _androidPreview =>
      resolveSource != null &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  VideoPlayerController? controllerFor(String source) {
    final value = _controllers[source];
    return value != null && value.value.isInitialized && !value.value.hasError
        ? value
        : null;
  }

  void configure(
    List<String> window,
    Set<String> playing, {
    Duration releaseDelay = Duration.zero,
    bool stagger = true,
  }) {
    if (_closed) return;
    final next = window.where((s) => s.isNotEmpty).toSet().take(3).toList();
    // Also repair a pool created by the previous code after a hot reload.
    // A real inactive callback sets _interrupted, so it is never unpaused here.
    final visibleAtCreation =
        !foreground &&
        !_interrupted &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive &&
        playing.isNotEmpty;
    if (listEquals(next, _window) &&
        _stagger == stagger &&
        setEquals(playing, _playing) &&
        !visibleAtCreation) {
      return;
    }
    if (visibleAtCreation) foreground = true;
    _stagger = stagger;
    _denied.removeWhere(
      (s) => !next.contains(s) || !_playing.contains(s) && playing.contains(s),
    );
    _resetTiming();
    _releaseTimer?.cancel();
    _releaseTimer = null;
    // Pause immediately, but keep native decoder teardown out of the tab animation.
    if (next.isEmpty &&
        _controllers.isNotEmpty &&
        releaseDelay > Duration.zero) {
      _releaseTimer = Timer(releaseDelay, _releaseIdle);
    }
    _window = next;
    _playing = playing;
    for (final source in _retries.keys.toList()) {
      if (!next.contains(source)) {
        _retries.remove(source);
        _retryTimers.remove(source)?.cancel();
      }
    }
    _schedule();
  }

  void _resetTiming() {
    _phaseCheck?.cancel();
    _phaseCheck = null;
    _overlaps = 0;
    _previewStart?.cancel();
    _previewStart = null;
    _heroClock.stop();
  }

  void _releaseIdle() {
    _releaseTimer = null;
    if (_closed || _window.isNotEmpty || _controllers.isEmpty) return;
    _evict(_controllers.keys.first);
    // Let the platform process input between synchronous ExoPlayer releases.
    if (_controllers.isNotEmpty && _window.isEmpty && !_closed) {
      _releaseTimer = Timer(const Duration(milliseconds: 64), _releaseIdle);
    }
  }

  void _evict(String source) {
    final controller = _controllers.remove(source)!;
    _remember(source, controller.value.position);
    unawaited(releaseVideo(controller));
    notifyListeners();
  }

  void _schedule() {
    if (_closed || _running) return;
    _running = true;
    scheduleMicrotask(_reconcile);
  }

  void _failed(String source, VideoPlayerController? controller, Object error) {
    if (_closed || _controllers[source] != controller) return;
    _watchdogs.remove(source)?.cancel();
    if (controller != null && _playing.contains(source)) _resetTiming();
    if (error is ApiException && (error.code == 401 || error.code == 403)) {
      _denied.add(source);
      if (error.code == 401 && _window.firstOrNull == source && foreground) {
        onLoginRequired?.call();
      }
      return;
    }
    if (controller != null) {
      if (controller.value.isInitialized) {
        _remember(source, controller.value.position);
      }
      _controllers.remove(source);
      unawaited(releaseVideo(controller));
    }
    scheduleMicrotask(() {
      if (!_closed) notifyListeners();
    });
    final attempt = (_retries[source] ?? 0) + 1;
    _retries[source] = attempt;
    debugPrint('Home preview failed (${error.runtimeType}), attempt $attempt');
    if (!_window.contains(source)) return;
    _retryTimers.remove(source)?.cancel();
    // Only retry persistent failures for visible previews, at a lower rate.
    final delay = attempt <= 3
        ? attempt
        : attempt == 4
        ? 15
        : 30;
    _retryTimers[source] = Timer(Duration(seconds: delay), () {
      _retryTimers.remove(source);
      if (!_closed && foreground && _window.contains(source)) _schedule();
    });
  }

  void _remember(String source, Duration position) {
    _positions.remove(source);
    _positions[source] = position;
    if (_positions.length > 50) _positions.remove(_positions.keys.first);
  }

  Future<List<int>?> _timing(VideoPlayerController controller) async {
    try {
      final channel = MethodChannel(
        // ignore: invalid_use_of_visible_for_testing_member
        'reelmax/video_quality/${controller.playerId}',
      );
      return await channel.invokeListMethod<int>('previewTiming');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  void _monitorPair(VideoPlayerController hero, VideoPlayerController next) {
    if (_phaseCheck != null) return;
    _phaseCheck = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (!hero.value.isPlaying ||
          !next.value.isPlaying ||
          hero.value.isBuffering ||
          next.value.isBuffering) {
        _overlaps = 0;
        return;
      }
      final samples = await Future.wait([_timing(hero), _timing(next)]);
      if (!timer.isActive || !foreground) return;
      final a = samples.first, b = samples.last;
      if (a == null ||
          b == null ||
          a.length != 2 ||
          b.length != 2 ||
          a.first <= 0 ||
          b.first <= 0 ||
          a.last <= 0 ||
          b.last <= 0 ||
          !hero.value.isPlaying ||
          !next.value.isPlaying ||
          hero.value.isBuffering ||
          next.value.isBuffering) {
        return;
      }
      _period = a.first;
      final gap = (a.last - b.last).abs() % _period;
      // Different frame rates naturally cross. Only correct sustained lockstep.
      if ((a.first - b.first).abs() > 500 ||
          gap > 2000 && gap < _period - 2000) {
        _overlaps = 0;
        return;
      }
      if (++_overlaps != 2) return;
      timer.cancel(); // At most one correction per uninterrupted pair.
      _previewStart = Timer(Duration(microseconds: _period ~/ 2), _schedule);
      unawaited(next.pause().catchError((Object _) => _schedule()));
    });
  }

  void _reconcile() {
    _running = false;
    if (_closed) return;
    for (final source in _pending.keys.toList()) {
      if (!foreground || !_window.contains(source)) {
        _pending.remove(source)!.complete();
      }
    }
    for (final source in _controllers.keys.toList()) {
      final controller = _controllers[source]!;
      final evict = (!foreground && !_interrupted) || !_window.contains(source);
      if (evict || !foreground || !_playing.contains(source)) {
        _watchdogs.remove(source)?.cancel();
        if (controller.value.isPlaying || controller.value.isBuffering) {
          unawaited(
            controller.pause().catchError(
              (Object e) => _failed(source, controller, e),
            ),
          );
        }
      }
      if (evict && (_releaseTimer == null || !foreground)) _evict(source);
    }
    if (!foreground) return;
    // Each slot prepares independently, in visible-first order.
    for (final source in _window) {
      final controller = _controllers[source];
      if (controller == null) {
        if (_denied.contains(source) ||
            _pending.containsKey(source) ||
            _retryTimers.containsKey(source) ||
            ((_retries[source] ?? 0) > 3 && !_playing.contains(source))) {
          continue;
        }
        final cancelled = _pending[source] = Completer<void>();
        unawaited(_prepare(source, cancelled));
      } else if (_playing.contains(source)) {
        if (_androidPreview &&
            _stagger &&
            source != _window.first &&
            _playing.contains(_window.first)) {
          final hero = _controllers[_window.first];
          if (hero != null) _monitorPair(hero, controller);
          if (!controller.value.isPlaying && _previewStart == null) {
            final delay = _heroClock.isRunning
                ? previewOffsetUs(_period, _heroClock.elapsedMicroseconds)
                : 50000;
            _previewStart = Timer(Duration(microseconds: delay), _schedule);
          }
          if (_previewStart?.isActive == true) continue;
        }
        _watchdogs.putIfAbsent(
          source,
          () => watchPlayback(
            controller,
            shouldPlay: () => foreground && _playing.contains(source),
            onStalled: () => _failed(
              source,
              controller,
              TimeoutException('Playback stalled'),
            ),
          ),
        );
        if (!controller.value.isPlaying) {
          if (_androidPreview && source == _window.first) {
            _period = 33333;
            unawaited(
              _timing(controller).then((timing) {
                if (!_closed &&
                    _window.firstOrNull == source &&
                    _controllers[source] == controller &&
                    timing != null &&
                    timing.isNotEmpty &&
                    timing.first > 0) {
                  _period = timing.first;
                  // A ready Next may already have scheduled the fallback offset.
                  if (_stagger &&
                      _heroClock.isRunning &&
                      _previewStart?.isActive == true) {
                    _previewStart!.cancel();
                    _previewStart = null;
                    _schedule();
                  }
                }
              }),
            );
            _heroClock
              ..reset()
              ..start();
            _previewStart?.cancel();
            _previewStart = null;
          }
          unawaited(
            controller.play().catchError(
              (Object e) => _failed(source, controller, e),
            ),
          );
        }
      }
    }
  }

  Future<void> _prepare(String source, Completer<void> cancelled) async {
    VideoPlayerController? pending;
    try {
      final resolve = resolveSource;
      final uri = resolve == null
          ? Uri.parse(source)
          : await resolve(source, cancelled.future);
      if (cancelled.isCompleted) return;
      final controller = pending = resolve != null || source.startsWith('http')
          ? VideoPlayerController.networkUrl(
              uri,
              formatHint: videoFormatHint(uri),
              httpHeaders: _androidPreview
                  ? const {'X-ReelMax-Muted-Preview': '1'}
                  : const {},
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            )
          : VideoPlayerController.asset(
              'assets/$source',
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            );
      await initializeVideo(controller, cancelled: cancelled.future);
      if (cancelled.isCompleted) return;
      await controller.setVolume(0);
      await controller.setLooping(true);
      final position = _positions[source];
      if (position != null) await controller.seekTo(position);
      if (cancelled.isCompleted) return;
      if (controller.value.hasError) throw StateError('Preview failed');
      _controllers[source] = controller;
      pending = null;
      final startPosition = controller.value.position;
      var lastPosition = startPosition;
      controller.addListener(() {
        if (_closed || _controllers[source] != controller) return;
        if (controller.value.hasError) {
          // The error value discards the last decoded position.
          _remember(source, lastPosition);
          _failed(source, controller, StateError('Playback failed'));
        } else {
          lastPosition = controller.value.position;
          if (_retries.containsKey(source) &&
              (lastPosition - startPosition).abs() >=
                  const Duration(seconds: 5)) {
            _retries.remove(source);
          }
        }
      });
      _schedule();
      notifyListeners();
    } catch (error) {
      if (!cancelled.isCompleted) _failed(source, null, error);
    } finally {
      if (_pending[source] == cancelled) _pending.remove(source);
      if (pending != null) await releaseVideo(pending);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _resetTiming();
    foreground = state == AppLifecycleState.resumed;
    // A notification shade pauses playback without tearing down decoders.
    _interrupted = state == AppLifecycleState.inactive;
    _schedule();
  }

  @override
  void dispose() {
    _closed = true;
    _phaseCheck?.cancel();
    _previewStart?.cancel();
    _releaseTimer?.cancel();
    for (final pending in _pending.values) {
      pending.complete();
    }
    _pending.clear();
    WidgetsBinding.instance.removeObserver(this);
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
    for (final timer in _watchdogs.values) {
      timer.cancel();
    }
    _watchdogs.clear();
    for (final controller in _controllers.values) {
      unawaited(releaseVideo(controller));
    }
    _controllers.clear();
    super.dispose();
  }
}
