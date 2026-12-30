// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package io.flutter.plugins.videoplayer;

import android.content.Context;
import android.os.Build;
import android.util.LongSparseArray;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.Player;
import androidx.media3.common.util.UnstableApi;
import io.flutter.FlutterInjector;
import io.flutter.Log;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugins.videoplayer.platformview.PlatformVideoViewFactory;
import io.flutter.plugins.videoplayer.platformview.PlatformViewVideoPlayer;
import io.flutter.plugins.videoplayer.texture.TextureVideoPlayer;
import io.flutter.view.TextureRegistry;
import java.util.concurrent.CountDownLatch;

/** Android platform implementation of the VideoPlayerPlugin. */
public class VideoPlayerPlugin implements FlutterPlugin, AndroidVideoPlayerApi {
  private static final String TAG = "VideoPlayerPlugin";
  private final LongSparseArray<VideoPlayer> videoPlayers = new LongSparseArray<>();
  private FlutterState flutterState;
  private final VideoPlayerOptions sharedOptions = new VideoPlayerOptions();
  private long nextPlayerIdentifier = 1;
  @Nullable private CountDownLatch foregroundReady;
  @Nullable private CountDownLatch nextSelected;
  @Nullable private HlsSegmentSource.SegmentCache segments;

  /** Register this with the v2 embedding for the plugin to respond to lifecycle callbacks. */
  public VideoPlayerPlugin() {}

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    final FlutterInjector injector = FlutterInjector.instance();
    injector.executorService().execute(HttpVideoAsset::hlsClient);
    this.flutterState =
        new FlutterState(
            binding.getApplicationContext(),
            binding.getBinaryMessenger(),
            injector.flutterLoader()::getLookupKeyForAsset,
            injector.flutterLoader()::getLookupKeyForAsset,
            binding.getTextureRegistry());
    flutterState.startListening(this, binding.getBinaryMessenger());

    binding
        .getPlatformViewRegistry()
        .registerViewFactory(
            "plugins.flutter.dev/video_player_android",
            new PlatformVideoViewFactory(videoPlayers::get));
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    if (flutterState == null) {
      Log.wtf(TAG, "Detached from the engine before registering to it.");
    }
    flutterState.stopListening(binding.getBinaryMessenger());
    flutterState = null;
    onDestroy();
  }

  private void disposeAllPlayers() {
    for (int i = 0; i < videoPlayers.size(); i++) {
      videoPlayers.valueAt(i).dispose();
    }
    videoPlayers.clear();
    segments = null;
    foregroundReady = nextSelected = null;
  }

  public void onDestroy() {
    // The whole FlutterView is being destroyed. Here we release resources acquired for all
    // instances
    // of VideoPlayer. Once https://github.com/flutter/flutter/issues/19358 is resolved this may
    // be replaced with just asserting that videoPlayers.isEmpty().
    // https://github.com/flutter/flutter/issues/20989 tracks this.
    disposeAllPlayers();
  }

  @Override
  public void initialize() {
    disposeAllPlayers();
  }

  @OptIn(markerClass = UnstableApi.class)
  @Override
  public long createForPlatformView(@NonNull CreationOptions options) {
    final VideoAsset videoAsset = videoAssetWithOptions(options);

    long id = nextPlayerIdentifier++;
    final String streamInstance = Long.toString(id);
    VideoPlayer videoPlayer =
        PlatformViewVideoPlayer.create(
            flutterState.applicationContext,
            VideoPlayerEventCallbacks.bindTo(flutterState.binaryMessenger, streamInstance),
            videoAsset,
            sharedOptions);

    registerPlayerInstance(videoPlayer, id, null);
    return id;
  }

  static boolean useSurfaceTexture(int sdk, String primaryAbi) {
    // Avoid ImageReader output backpressure on x86. Flutter already uses GL below API 29.
    return sdk >= Build.VERSION_CODES.Q && primaryAbi.startsWith("x86");
  }

  @OptIn(markerClass = UnstableApi.class)
  @Override
  public @NonNull TexturePlayerIds createForTextureView(@NonNull CreationOptions options) {
    final VideoAsset videoAsset = videoAssetWithOptions(options);
    if (videoAsset instanceof HttpVideoAsset http && http.pausedTransfer != null) {
      HlsSegmentSource.Window window = http.pausedTransfer.window;
      if (http.cacheScope != null && !http.cacheScope.isEmpty()) {
        if (segments == null || !segments.scope.equals(http.cacheScope)) {
          segments = new HlsSegmentSource.SegmentCache(http.cacheScope);
          foregroundReady = nextSelected = null;
        }
        window.cache = segments;
      }
      if (http.preload) {
        window.distant = http.distant;
        // A prepared second episode does not mean the viewer has left the first.
        window.foreground = http.distant && nextSelected != null ? nextSelected : foregroundReady;
        if (!http.distant) nextSelected = window.selected;
      } else {
        foregroundReady = window.ready;
        nextSelected = null;
      }
    }

    long id = nextPlayerIdentifier++;
    final String streamInstance = Long.toString(id);
    TextureRegistry registry = flutterState.textureRegistry;
    TextureRegistry.TextureEntry handle =
        useSurfaceTexture(Build.VERSION.SDK_INT, Build.SUPPORTED_ABIS[0])
            ? registry.createSurfaceTexture()
            : registry.createSurfaceProducer();
    VideoPlayer videoPlayer =
        TextureVideoPlayer.create(
            flutterState.applicationContext,
            VideoPlayerEventCallbacks.bindTo(flutterState.binaryMessenger, streamInstance),
            handle,
            videoAsset,
            sharedOptions);

    registerPlayerInstance(videoPlayer, id,
        videoAsset instanceof HttpVideoAsset http ? http.pausedTransfer : null);
    return new TexturePlayerIds(id, handle.id());
  }

  private @NonNull VideoAsset videoAssetWithOptions(@NonNull CreationOptions options) {
    final @NonNull String uri = options.getUri();
    if (uri.startsWith("asset:")) {
      return VideoAsset.fromAssetUrl(uri);
    } else if (uri.startsWith("rtsp:")) {
      return VideoAsset.fromRtspUrl(uri);
    } else {
      VideoAsset.StreamingFormat streamingFormat = VideoAsset.StreamingFormat.UNKNOWN;
      PlatformVideoFormat formatHint = options.getFormatHint();
      if (formatHint != null) {
        switch (formatHint) {
          case SS:
            streamingFormat = VideoAsset.StreamingFormat.SMOOTH;
            break;
          case DASH:
            streamingFormat = VideoAsset.StreamingFormat.DYNAMIC_ADAPTIVE;
            break;
          case HLS:
            streamingFormat = VideoAsset.StreamingFormat.HTTP_LIVE;
            break;
        }
      }
      return VideoAsset.fromRemoteUrl(
          uri, streamingFormat, options.getHttpHeaders(), options.getUserAgent());
    }
  }

  @OptIn(markerClass = UnstableApi.class)
  private void registerPlayerInstance(
      VideoPlayer player, long id, @Nullable HttpVideoAsset.PausedTransfer transfer) {
    if (transfer != null) player.getExoPlayer().addListener(transfer);
    // Set up the instance-specific API handler, and make sure it is removed when the player is
    // disposed.
    BinaryMessenger messenger = flutterState.binaryMessenger;
    final String channelSuffix = Long.toString(id);
    VideoPlayerInstanceApi.Companion.setUp(messenger, player, channelSuffix);
    MethodChannel quality = new MethodChannel(messenger, "reelmax/video_quality/" + id);
    quality.setMethodCallHandler(
        (call, result) -> {
          if (call.method.equals("previewTiming") && player instanceof TextureVideoPlayer preview) {
            result.success(preview.previewTiming());
          } else if (call.method.equals("park")) {
            if (transfer != null && !player.exoPlayer.getPlayWhenReady()) {
              boolean started = player.exoPlayer.getCurrentPosition() > 0;
              transfer.park(started && player.exoPlayer.getPlaybackState() == Player.STATE_BUFFERING,
                  started ? player.exoPlayer.getTotalBufferedDuration() : C.TIME_UNSET);
            }
            result.success(null);
          } else if (call.method.equals("resumeTransfer")) {
            if (transfer != null) transfer.resume();
            result.success(null);
          } else if (!(player.trackSelector instanceof ReelMaxTrackSelector selector)) {
            result.notImplemented();
          } else if (call.method.equals("variants")) {
            result.success(selector.variants(player.exoPlayer.getCurrentManifest()));
          } else if (call.method.equals("select") || call.method.equals("preselect")) {
            boolean selected =
                selector.select(player.exoPlayer.getCurrentManifest(), (String) call.arguments);
            // Only refresh an unused neighbour. Never flush the current episode's buffer.
            if (selected
                && call.method.equals("preselect")
                && !player.exoPlayer.getPlayWhenReady()
                && player.exoPlayer.getCurrentPosition() == 0) {
              player.exoPlayer.stop();
              player.exoPlayer.prepare();
            }
            result.success(selected);
          } else {
            result.notImplemented();
          }
        });
    player.setDisposeHandler(
        () -> {
          if (transfer != null) {
            transfer.window.release();
            transfer.resume();
          }
          quality.setMethodCallHandler(null);
          VideoPlayerInstanceApi.Companion.setUp(messenger, null, channelSuffix);
        });

    videoPlayers.put(id, player);
  }

  @NonNull
  private VideoPlayer getPlayer(long playerId) {
    VideoPlayer player = videoPlayers.get(playerId);

    // Avoid a very ugly un-debuggable NPE that results in returning a null player.
    if (player == null) {
      String message = "No player found with playerId <" + playerId + ">";
      if (videoPlayers.size() == 0) {
        message += " and no active players created by the plugin.";
      }
      throw new IllegalStateException(message);
    }

    return player;
  }

  @Override
  public void dispose(long playerId) {
    VideoPlayer player = getPlayer(playerId);
    player.dispose();
    videoPlayers.remove(playerId);
    if (videoPlayers.size() == 0) {
      segments = null;
      foregroundReady = nextSelected = null;
    }
  }

  @Override
  public void setMixWithOthers(boolean mixWithOthers) {
    sharedOptions.mixWithOthers = mixWithOthers;
  }

  @Override
  public @NonNull String getLookupKeyForAsset(@NonNull String asset, @Nullable String packageName) {
    return packageName == null
        ? flutterState.keyForAsset.get(asset)
        : flutterState.keyForAssetAndPackageName.get(asset, packageName);
  }

  private interface KeyForAssetFn {
    String get(String asset);
  }

  private interface KeyForAssetAndPackageName {
    String get(String asset, String packageName);
  }

  private static final class FlutterState {
    final Context applicationContext;
    final BinaryMessenger binaryMessenger;
    final KeyForAssetFn keyForAsset;
    final KeyForAssetAndPackageName keyForAssetAndPackageName;
    final TextureRegistry textureRegistry;

    FlutterState(
        Context applicationContext,
        BinaryMessenger messenger,
        KeyForAssetFn keyForAsset,
        KeyForAssetAndPackageName keyForAssetAndPackageName,
        TextureRegistry textureRegistry) {
      this.applicationContext = applicationContext;
      this.binaryMessenger = messenger;
      this.keyForAsset = keyForAsset;
      this.keyForAssetAndPackageName = keyForAssetAndPackageName;
      this.textureRegistry = textureRegistry;
    }

    void startListening(VideoPlayerPlugin methodCallHandler, BinaryMessenger messenger) {
      AndroidVideoPlayerApi.Companion.setUp(messenger, methodCallHandler);
    }

    void stopListening(BinaryMessenger messenger) {
      AndroidVideoPlayerApi.Companion.setUp(messenger, null);
    }
  }
}
