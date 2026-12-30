// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package io.flutter.plugins.videoplayer.texture;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.annotation.RestrictTo;
import androidx.annotation.VisibleForTesting;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.Player;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.DecoderCounters;
import androidx.media3.exoplayer.ExoPlayer;
import io.flutter.plugins.videoplayer.ExoPlayerEventListener;
import io.flutter.plugins.videoplayer.ReelMaxLoadControl;
import io.flutter.plugins.videoplayer.ReelMaxTrackSelector;
import io.flutter.plugins.videoplayer.VideoAsset;
import io.flutter.plugins.videoplayer.VideoPlayer;
import io.flutter.plugins.videoplayer.VideoPlayerCallbacks;
import io.flutter.plugins.videoplayer.VideoPlayerOptions;
import io.flutter.view.TextureRegistry.SurfaceProducer;
import io.flutter.view.TextureRegistry.SurfaceTextureEntry;
import io.flutter.view.TextureRegistry.TextureEntry;

/**
 * A subclass of {@link VideoPlayer} that adds functionality related to texture view as a way of
 * displaying the video in the app.
 *
 * <p>It manages the lifecycle of the texture and ensures that the video is properly displayed on
 * the texture.
 */
public final class TextureVideoPlayer extends VideoPlayer implements SurfaceProducer.Callback {
  @NonNull private final TextureEntry texture;
  @Nullable private final Surface ownedSurface;
  @NonNull private final FrameMonitor frameMonitor = new FrameMonitor();

  // True when the ExoPlayer instance has a null surface.
  private boolean needsSurface = true;
  /**
   * Creates a texture video player.
   *
   * @param context application context.
   * @param events event callbacks.
   * @param texture a SurfaceProducer or SurfaceTextureEntry to render to.
   * @param asset asset to play.
   * @param options options for playback.
   * @return a video player instance.
   */
  // TODO: Migrate to stable API, see https://github.com/flutter/flutter/issues/147039.
  @UnstableApi
  @NonNull
  public static TextureVideoPlayer create(
      @NonNull Context context,
      @NonNull VideoPlayerCallbacks events,
      @NonNull TextureEntry texture,
      @NonNull VideoAsset asset,
      @NonNull VideoPlayerOptions options) {
    TextureVideoPlayer player = new TextureVideoPlayer(
        events,
        texture,
        asset.getMediaItem(),
        options,
        () -> {
          var mediaSourceFactory = asset.getMediaSourceFactory(context);
          ReelMaxTrackSelector trackSelector =
              new ReelMaxTrackSelector(
                  context, texture instanceof SurfaceTextureEntry, asset.getInitialQuality());
          if (asset.isMutedPreview()) {
            trackSelector.setParameters(
                trackSelector.buildUponParameters().setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true));
          }
          ExoPlayer.Builder builder =
              new ExoPlayer.Builder(context)
                  .setLoadControl(ReelMaxLoadControl.create(asset))
                  .setTrackSelector(trackSelector)
                  .setMediaSourceFactory(mediaSourceFactory);
          return builder.build();
        });
    if (asset.isMutedPreview()) {
      player.exoPlayer.setVideoFrameMetadataListener(
          (pts, release, format, mediaFormat) -> player.sampleFrame(pts, release));
    }
    return player;
  }

  private long lastPts = C.TIME_UNSET;
  private volatile long intervalUs;
  private volatile long releaseNs;

  private void sampleFrame(long pts, long release) {
    long delta = pts - lastPts;
    if (lastPts != C.TIME_UNSET && delta >= 8000 && delta <= 85000) {
      intervalUs = delta;
    }
    lastPts = pts;
    releaseNs = release;
  }

  @UnstableApi
  public java.util.List<Long> previewTiming() {
    androidx.media3.common.Format format = exoPlayer.getVideoFormat();
    long period = intervalUs;
    if (period == 0 && format != null && format.frameRate >= 12 && format.frameRate <= 120) {
      period = Math.round(1_000_000d / format.frameRate);
    }
    return java.util.Arrays.asList(period, releaseNs / 1000);
  }

  // TODO: Migrate to stable API, see https://github.com/flutter/flutter/issues/147039.
  @UnstableApi
  @VisibleForTesting
  public TextureVideoPlayer(
      @NonNull VideoPlayerCallbacks events,
      @NonNull TextureEntry texture,
      @NonNull MediaItem mediaItem,
      @NonNull VideoPlayerOptions options,
      @NonNull ExoPlayerProvider exoPlayerProvider) {
    super(
        events,
        mediaItem,
        options,
        texture instanceof SurfaceProducer producer ? producer : null,
        exoPlayerProvider);
    this.texture = texture;
    Surface surface;
    if (surfaceProducer != null) {
      ownedSurface = null;
      surfaceProducer.setCallback(this);
      surface = surfaceProducer.getSurface();
    } else {
      ownedSurface = new Surface(((SurfaceTextureEntry) texture).surfaceTexture());
      surface = ownedSurface;
    }
    this.exoPlayer.setVideoSurface(surface);
    needsSurface = surface == null;
    exoPlayer.addListener(frameMonitor);
  }

  @NonNull
  @Override
  protected ExoPlayerEventListener createExoPlayerEventListener(
      @NonNull ExoPlayer exoPlayer, @Nullable SurfaceProducer surfaceProducer) {
    // A SurfaceTexture applies its own crop and rotation transform.
    boolean handlesRotation = surfaceProducer == null || surfaceProducer.handlesCropAndRotation();
    return new TextureExoPlayerEventListener(exoPlayer, videoPlayerEvents, handlesRotation);
  }

  @RestrictTo(RestrictTo.Scope.LIBRARY)
  public void onSurfaceAvailable() {
    if (needsSurface && surfaceProducer != null) {
      exoPlayer.setVideoSurface(surfaceProducer.getSurface());
      needsSurface = false;
    }
  }

  @RestrictTo(RestrictTo.Scope.LIBRARY)
  public void onSurfaceCleanup() {
    frameMonitor.lastFrame = -1;
    exoPlayer.setVideoSurface(null);
    needsSurface = true;
  }

  public void dispose() {
    exoPlayer.removeListener(frameMonitor);
    frameMonitor.handler.removeCallbacks(frameMonitor);
    // Release the player before the surface.
    super.dispose();

    if (ownedSurface != null) {
      ownedSurface.release();
    }
    texture.release();
  }

  // On either output path the audio clock can advance while video frames stop.
  private final class FrameMonitor implements Player.Listener, Runnable {
    private final Handler handler = new Handler(Looper.getMainLooper());
    private int lastFrame = -1;
    private int recoveredFrame = -1;
    private long lastPosition;

    @Override
    public void onIsPlayingChanged(boolean playing) {
      handler.removeCallbacks(this);
      lastFrame = -1;
      if (playing) {
        handler.postDelayed(this, 500);
      }
    }

    @Override
    public void onPositionDiscontinuity(
        @NonNull Player.PositionInfo oldPosition,
        @NonNull Player.PositionInfo newPosition,
        @Player.DiscontinuityReason int reason) {
      lastFrame = -1;
    }

    @Override
    @OptIn(markerClass = UnstableApi.class)
    public void run() {
      if (!exoPlayer.isPlaying()) {
        return;
      }
      handler.postDelayed(this, 500);
      DecoderCounters counters = exoPlayer.getVideoDecoderCounters();
      if (needsSurface || counters == null) {
        lastFrame = -1;
        return;
      }
      counters.ensureUpdated();
      int frame = counters.renderedOutputBufferCount;
      long position = exoPlayer.getCurrentPosition();
      if (frame != lastFrame || position < lastPosition) {
        lastFrame = frame;
        lastPosition = position;
      } else if (frame > 0 && frame != recoveredFrame && position - lastPosition >= 3000) {
        // Seek only once until the decoder produces another frame.
        recoveredFrame = frame;
        exoPlayer.seekTo(lastPosition);
      }
    }
  }
}
