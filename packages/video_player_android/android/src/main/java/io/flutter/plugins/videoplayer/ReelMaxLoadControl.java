package io.flutter.plugins.videoplayer;

import android.os.SystemClock;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.upstream.DefaultAllocator;
import java.util.Collections;

/** Bounds sample buffering when the app keeps adjacent episodes prepared. */
@UnstableApi
public final class ReelMaxLoadControl extends DefaultLoadControl {
  private static final long AUTO_START_US = 750_000;
  @Nullable private final HttpVideoAsset.PausedTransfer transfer;
  private final long startupUs;
  private long resumeDeadlineMs = C.TIME_UNSET;
  private long lastRecoveryMs = C.TIME_UNSET;

  private ReelMaxLoadControl(@Nullable HttpVideoAsset.PausedTransfer transfer, long startupUs) {
    // Media3 takes network/local pairs for min, max, startup and rebuffer.
    super(new DefaultAllocator(true, 65536),
        4500, 2000, 12000, 8000, 1550, 500, 1400, 1000,
        8 * 1024 * 1024, false, false, 0, false, Collections.emptyMap());
    this.transfer = transfer;
    this.startupUs = startupUs;
  }

  public static DefaultLoadControl create() {
    return new ReelMaxLoadControl(null, 0);
  }

  public static DefaultLoadControl create(VideoAsset asset) {
    if (asset instanceof HttpVideoAsset http && http.pausedTransfer != null) {
      long autoStartupUs = http.preload ? 450_000 : AUTO_START_US;
      return new ReelMaxLoadControl(http.pausedTransfer, http.getInitialQuality() == null ? autoStartupUs : 0);
    }
    return create();
  }

  @Override
  public boolean shouldStartPlayback(Parameters parameters) {
    // Only shorten the initial preparation, never a seek in a playing episode.
    if (transfer != null && startupUs > 0 && !parameters.playWhenReady && !parameters.rebuffering
        && parameters.playbackPositionUs == 0) {
      long targetUs = startupUs == AUTO_START_US && transfer.window.slowStart ? 950_000 : startupUs;
      if (parameters.bufferedDurationUs >= targetUs) return true;
    }
    // Keep more than a cold start's reserve on a slow, mid-segment resume.
    if (transfer != null && startupUs == AUTO_START_US && transfer.window.startPositionMs > 0
        && transfer.window.slowStart && transfer.window.ready.getCount() != 0
        && parameters.playWhenReady && !parameters.rebuffering && parameters.playbackPositionUs > 0) {
      // Spend at most the saved handshake time on one more group of samples.
      if (parameters.bufferedDurationUs >= 1_150_000 * parameters.playbackSpeed) {
        long leadMs = transfer.window.handshakeLeadMs;
        if (leadMs < 140 || parameters.bufferedDurationUs >= 1_280_000 * parameters.playbackSpeed) {
          return true;
        }
        long now = SystemClock.elapsedRealtime();
        if (resumeDeadlineMs == C.TIME_UNSET) resumeDeadlineMs = now + Math.min(leadMs, 180);
        return now >= resumeDeadlineMs;
      }
    }
    // Pausing a stalled player can clear Media3's rebuffering flag on a quick return.
    if (transfer != null && transfer.parkedDuringStall && parameters.playWhenReady
        && parameters.playbackPositionUs > 0
        && parameters.bufferedDurationUs >= 320_000 * parameters.playbackSpeed) {
      lastRecoveryMs = SystemClock.elapsedRealtime();
      return true;
    }
    if (transfer == null || !parameters.rebuffering || !parameters.playWhenReady) {
      return super.shouldStartPlayback(parameters);
    }
    // Keep the larger reserve for a relapse immediately after resuming.
    long now = SystemClock.elapsedRealtime();
    long stalledMs = parameters.lastRebufferRealtimeMs == C.TIME_UNSET
        ? 0 : now - parameters.lastRebufferRealtimeMs;
    boolean relapse = lastRecoveryMs != C.TIME_UNSET && now - stalledMs - lastRecoveryMs < 5000;
    long reserveUs = relapse ? 1_400_000 : 1_200_000;
    // Leave time for the next buffer sample, decoder and frame presentation.
    if (stalledMs >= 2000) reserveUs = 450_000;
    else if (stalledMs >= 780) reserveUs = 500_000;
    if (parameters.bufferedDurationUs >= reserveUs * parameters.playbackSpeed
        || super.shouldStartPlayback(parameters)) {
      lastRecoveryMs = now;
      return true;
    }
    return false;
  }

  @Override
  public boolean shouldContinueLoading(Parameters parameters) {
    // A paused neighbour only needs enough data to become ready.
    if (!parameters.playWhenReady && parameters.bufferedDurationUs >= 1_750_000) {
      return false;
    }
    // Leave room for the next episode during rapid swipes at the start.
    if (parameters.playbackPositionUs < 4_000_000 &&
        parameters.playbackPositionUs + parameters.bufferedDurationUs >= 5_500_000 &&
        parameters.bufferedDurationUs >= 2_500_000) {
      return false;
    }
    return super.shouldContinueLoading(parameters);
  }
}
