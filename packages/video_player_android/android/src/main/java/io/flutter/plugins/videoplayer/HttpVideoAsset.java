// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package io.flutter.plugins.videoplayer;

import android.content.Context;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.annotation.VisibleForTesting;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.Player;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.DefaultDataSource;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.datasource.TransferListener;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import androidx.media3.exoplayer.hls.HlsManifest;
import androidx.media3.exoplayer.hls.HlsMediaSource;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.exoplayer.source.MediaSource;
import java.util.Map;
import okhttp3.OkHttpClient;

final class HttpVideoAsset extends VideoAsset {
  // Initialize off the UI thread. Manifests and segments share an HTTP/2 connection.
  private static final class HlsClient {
    static final OkHttpClient client = new OkHttpClient.Builder().followSslRedirects(false).build();
  }

  static OkHttpClient hlsClient() {
    return HlsClient.client;
  }

  @NonNull private final StreamingFormat streamingFormat;
  @NonNull private final Map<String, String> httpHeaders;
  @Nullable private final String userAgent;
  @Nullable final PausedTransfer pausedTransfer;
  final boolean preload;
  final boolean distant;
  @Nullable final String cacheScope;
  private final long startPositionMs;

  HttpVideoAsset(
      @Nullable String assetUrl,
      @NonNull StreamingFormat streamingFormat,
      @NonNull Map<String, String> httpHeaders,
      @Nullable String userAgent) {
    super(assetUrl);
    this.streamingFormat = streamingFormat;
    pausedTransfer = streamingFormat == StreamingFormat.HTTP_LIVE ? new PausedTransfer() : null;
    this.httpHeaders = httpHeaders;
    // VideoAsset.fromRemoteUrl passes a private copy. Keep player options off the wire.
    initialQuality = httpHeaders.remove("X-ReelMax-Initial-Quality");
    mutedPreview = "1".equals(httpHeaders.remove("X-ReelMax-Muted-Preview"));
    String priority = httpHeaders.remove("X-ReelMax-Preload");
    distant = "2".equals(priority) || "3".equals(priority);
    preload = distant || "1".equals(priority);
    cacheScope = httpHeaders.remove("X-ReelMax-Cache-Scope");
    startPositionMs = parseStartPosition(httpHeaders.remove("X-ReelMax-Start-Ms"));
    if (pausedTransfer != null) {
      pausedTransfer.window.startPositionMs = startPositionMs;
    }
    if (pausedTransfer != null && "3".equals(priority)) {
      pausedTransfer.window.playlistsOnly = true;
    }
    this.userAgent = userAgent;
  }

  private static long parseStartPosition(@Nullable String value) {
    if (value == null) return 0;
    try {
      return Math.max(0, Long.parseLong(value));
    } catch (NumberFormatException ignored) {
      return 0;
    }
  }

  @NonNull
  @Override
  public MediaItem getMediaItem() {
    MediaItem.Builder builder = new MediaItem.Builder().setUri(assetUrl);
    // Keep the offset with this item, never in the shared player options.
    if (startPositionMs > 0) builder.setTag(startPositionMs);
    String mimeType = null;
    switch (streamingFormat) {
      case SMOOTH:
        mimeType = MimeTypes.APPLICATION_SS;
        break;
      case DYNAMIC_ADAPTIVE:
        mimeType = MimeTypes.APPLICATION_MPD;
        break;
      case HTTP_LIVE:
        mimeType = MimeTypes.APPLICATION_M3U8;
        break;
    }
    if (mimeType != null) {
      builder.setMimeType(mimeType);
    }
    return builder.build();
  }

  @NonNull
  @Override
  public MediaSource.Factory getMediaSourceFactory(@NonNull Context context) {
    return getMediaSourceFactory(context, new DefaultHttpDataSource.Factory());
  }

  /**
   * Returns a configured media source factory, starting at the provided factory.
   *
   * <p>This method is provided for ease of testing without making real HTTP calls.
   *
   * @param context application context.
   * @param initialFactory initial factory, to be configured.
   * @return configured factory, or {@code null} if not needed for this asset type.
   */
  @VisibleForTesting
  MediaSource.Factory getMediaSourceFactory(
      Context context, DefaultHttpDataSource.Factory initialFactory) {
    unstableUpdateDataSourceFactory(initialFactory, httpHeaders, userAgent);
    boolean scoped = pausedTransfer != null && pausedTransfer.window.cache != null
        && httpHeaders.isEmpty();
    DataSource.Factory network = scoped
        ? new OkHttpDataSource.Factory(hlsClient()).setUserAgent(userAgent)
        : initialFactory;
    DefaultDataSource.Factory dataSourceFactory = new DefaultDataSource.Factory(context, network);
    if (pausedTransfer != null) {
      dataSourceFactory.setTransferListener(pausedTransfer);
      if (httpHeaders.isEmpty()) {
        HlsSegmentSource.Window window = pausedTransfer.window;
        // Overlap preview handshakes without creating a shared segment cache.
        boolean start = (scoped || mutedPreview) && !preload && initialQuality == null && assetUrl != null;
        if (start) {
          window.openInitial(dataSourceFactory, new DataSpec.Builder().setUri(assetUrl)
              .setFlags(DataSpec.FLAG_ALLOW_GZIP).build());
        }
        return new HlsMediaSource.Factory(type -> {
          if (type == C.DATA_TYPE_MEDIA) return new HlsSegmentSource(dataSourceFactory, window);
          if ((start || (scoped && preload)) && type == C.DATA_TYPE_MANIFEST) {
            return new HlsSegmentSource(dataSourceFactory, window, true);
          }
          return dataSourceFactory.createDataSource();
        });
      }
    }
    return new DefaultMediaSourceFactory(context).setDataSourceFactory(dataSourceFactory);
  }

  // LoadControl cannot stop a segment already in flight. Give a newly selected
  // episode the network while retaining this one's decoder and partial segment.
  static final class PausedTransfer implements Player.Listener, TransferListener {
    private boolean parked;
    private int remainingBeforePark;
    volatile boolean parkedDuringStall;
    final HlsSegmentSource.Window window = new HlsSegmentSource.Window();

    @Override
    public void onPlaybackStateChanged(int state) {
      if (state == Player.STATE_READY || state == Player.STATE_IDLE) {
        parkedDuringStall = false;
        window.ready.countDown();
      }
    }

    @Override
    public void onEvents(Player player, Player.Events events) {
      if (events.containsAny(Player.EVENT_PLAY_WHEN_READY_CHANGED, Player.EVENT_TIMELINE_CHANGED)) {
        window.update(player.getPlayWhenReady() && player.getCurrentManifest() instanceof HlsManifest hls
            ? hls.mediaPlaylist : null);
      }
    }

    synchronized void park(boolean stalled, long bufferedMs) {
      parkedDuringStall = stalled;
      // A READY player near starvation can still lack the next decodable frame.
      // Pass a small tail to the extractor before blocking the media loader.
      remainingBeforePark = bufferedMs >= 0 && bufferedMs < 450 ? 16 * 1024 : 0;
      parked = true;
    }

    synchronized void resume() {
      window.promote();
      parked = false;
      notifyAll();
    }

    @Override
    public void onPlayWhenReadyChanged(boolean play, int reason) {
      if (play) {
        window.selected.countDown();
        if (window.cache != null) window.cache.playing.countDown();
        resume();
      }
    }

    @Override
    public void onPositionDiscontinuity(
        Player.PositionInfo oldPosition, Player.PositionInfo newPosition, int reason) {
      parkedDuringStall = false;
      window.discard();
      resume();
    }

    @Override
    public synchronized void onBytesTransferred(
        DataSource source, DataSpec spec, boolean network, int count) {
      // Only the media loader waits. Release interrupts it, and play/seek wakes it.
      while (network && parked) {
        if (count <= remainingBeforePark) {
          remainingBeforePark -= count;
          return;
        }
        try {
          wait();
        } catch (InterruptedException cancelled) {
          Thread.currentThread().interrupt();
          return;
        }
      }
    }

    public void onTransferInitializing(DataSource source, DataSpec spec, boolean network) {}
    public void onTransferStart(DataSource source, DataSpec spec, boolean network) {}
    public void onTransferEnd(DataSource source, DataSpec spec, boolean network) {}
  }

  // TODO: Migrate to stable API, see https://github.com/flutter/flutter/issues/147039.
  @OptIn(markerClass = UnstableApi.class)
  private static void unstableUpdateDataSourceFactory(
      @NonNull DefaultHttpDataSource.Factory factory,
      @NonNull Map<String, String> httpHeaders,
      @Nullable String userAgent) {
    factory.setUserAgent(userAgent).setAllowCrossProtocolRedirects(true);
    if (!httpHeaders.isEmpty()) {
      factory.setDefaultRequestProperties(httpHeaders);
    }
  }
}
