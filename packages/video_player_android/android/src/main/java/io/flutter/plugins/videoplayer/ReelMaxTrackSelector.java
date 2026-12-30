package io.flutter.plugins.videoplayer;

import android.content.Context;
import android.net.Uri;
import android.os.SystemClock;
import android.util.Base64;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.Timeline;
import androidx.media3.common.TrackGroup;
import androidx.media3.common.util.Clock;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.hls.HlsManifest;
import androidx.media3.exoplayer.hls.playlist.HlsMultivariantPlaylist;
import androidx.media3.exoplayer.source.chunk.MediaChunk;
import androidx.media3.exoplayer.source.chunk.MediaChunkIterator;
import androidx.media3.exoplayer.trackselection.AdaptiveTrackSelection;
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector;
import androidx.media3.exoplayer.upstream.BandwidthMeter;
import com.google.common.collect.ImmutableList;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Keep the same HLS sample queue when the viewer changes video quality. */
@UnstableApi
public final class ReelMaxTrackSelector extends DefaultTrackSelector {
  private final VideoFactory factory;

  public ReelMaxTrackSelector(Context context, boolean limitAuto, @Nullable String initialQuality) {
    this(context, new VideoFactory(limitAuto), initialQuality);
  }

  private ReelMaxTrackSelector(
      Context context, VideoFactory factory, @Nullable String initialQuality) {
    super(
        context,
        (definitions, meter, period, timeline) -> {
          // Choose on the playback thread, before the first buffer is filled.
          if (initialQuality != null
              && factory.video == null
              && !timeline.isEmpty()
              && timeline.getWindow(0, new Timeline.Window()).manifest instanceof HlsManifest hls) {
            for (HlsMultivariantPlaylist.Variant variant : hls.multivariantPlaylist.variants) {
              if (matches(variant.format, variant.url, initialQuality)) {
                factory.manual = variant.format;
                break;
              }
            }
          }
          return factory.createTrackSelections(definitions, meter, period, timeline);
        });
    this.factory = factory;
  }

  static boolean matches(Format format, Uri url, String pixels) {
    int edge = Math.min(format.width, format.height);
    if (edge > 0) return pixels.equals(Integer.toString(edge));
    if (url.isOpaque()) return false;
    String filename = url.getQueryParameter("playlist");
    if (filename == null) {
      filename = url.getLastPathSegment();
    } else if (!filename.endsWith(".m3u8")) {
      try {
        filename = new String(Base64.decode(filename, Base64.URL_SAFE), StandardCharsets.UTF_8);
      } catch (IllegalArgumentException ignored) {
        return false;
      }
    }
    String name = pixels + "p.m3u8";
    return filename != null
        && name.equalsIgnoreCase(filename.substring(filename.lastIndexOf('/') + 1));
  }

  // The master can omit dimensions. Dart also understands the signed playlist filenames.
  Map<String, Integer> variants(@Nullable Object manifest) {
    Map<String, Integer> options = new LinkedHashMap<>();
    if (manifest instanceof HlsManifest hls) {
      for (HlsMultivariantPlaylist.Variant variant : hls.multivariantPlaylist.variants) {
        Format format = variant.format;
        if (factory.supports(format)) {
          options.put(variant.url.toString(), Math.min(format.width, format.height));
        }
      }
    }
    return options;
  }

  boolean select(@Nullable Object manifest, @Nullable String url) {
    if (url == null) {
      factory.manual = null;
      return true;
    }
    if (manifest instanceof HlsManifest hls) {
      for (HlsMultivariantPlaylist.Variant variant : hls.multivariantPlaylist.variants) {
        if (url.equals(variant.url.toString()) && factory.supports(variant.format)) {
          factory.manual = variant.format;
          return true;
        }
      }
    }
    return false;
  }

  static final class VideoFactory extends AdaptiveTrackSelection.Factory {
    private final boolean limitAuto;
    // Flutter writes on the application thread. Media3 reads on its playback thread.
    @Nullable volatile Format manual;
    @Nullable private volatile AdaptiveTrackSelection video;

    VideoFactory(boolean limitAuto) {
      this.limitAuto = limitAuto;
    }

    static int indexOfVariant(AdaptiveTrackSelection tracks, Format variant) {
      for (int i = 0; i < tracks.length(); i++) {
        Format track = tracks.getFormat(i);
        if (variant.id != null && variant.id.equals(track.id)) return i;
      }
      return C.INDEX_UNSET;
    }

    boolean supports(Format variant) {
      AdaptiveTrackSelection tracks = video;
      return tracks != null && indexOfVariant(tracks, variant) != C.INDEX_UNSET;
    }

    @Override
    protected AdaptiveTrackSelection createAdaptiveTrackSelection(
        TrackGroup group,
        int[] tracks,
        int type,
        BandwidthMeter meter,
        ImmutableList<AdaptiveTrackSelection.AdaptationCheckpoint> checkpoints) {
      if (group.type != C.TRACK_TYPE_VIDEO) {
        return super.createAdaptiveTrackSelection(group, tracks, type, meter, checkpoints);
      }
      AdaptiveTrackSelection selection = new AdaptiveTrackSelection(
          group, tracks, type, meter, 5000, 10000, 10000, 1279, 719,
          0.7f, 0.75f, checkpoints, Clock.DEFAULT) {
        private boolean lowBuffer;

        @Override
        public void updateSelectedTrack(
            long positionUs, long bufferedUs, long availableUs,
            List<? extends MediaChunk> queue, MediaChunkIterator[] iterators) {
          // Start Auto conservatively. Media3 requires 5s queued before upgrading.
          lowBuffer = bufferedUs < 1_500_000;
          super.updateSelectedTrack(positionUs, bufferedUs, availableUs, queue, iterators);
        }

        @Override
        protected boolean canSelectFormat(Format format, int bitrate, long bandwidth) {
          // Apply the emulator limit to automatic choices only, leaving manual tracks available.
          return !lowBuffer && (!limitAuto || bitrate <= 1_900_000)
              && super.canSelectFormat(format, bitrate, bandwidth);
        }

        @Override
        public int getSelectedIndex() {
          Format requested = manual;
          if (requested != null) {
            int index = indexOfVariant(this, requested);
            if (index != C.INDEX_UNSET && !isTrackExcluded(index, SystemClock.elapsedRealtime())) {
              return index;
            }
          }
          return super.getSelectedIndex();
        }
      };
      video = selection;
      return selection;
    }
  }
}
