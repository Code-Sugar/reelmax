package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import android.net.Uri;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.TrackGroup;
import androidx.media3.exoplayer.source.chunk.MediaChunkIterator;
import androidx.media3.exoplayer.trackselection.AdaptiveTrackSelection;
import androidx.media3.exoplayer.upstream.BandwidthMeter;
import com.google.common.collect.ImmutableList;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

@RunWith(RobolectricTestRunner.class)
public final class ReelMaxTrackSelectorTest {
  private static Format video(String id, int bitrate) {
    return new Format.Builder()
        .setId(id)
        .setSampleMimeType(MimeTypes.VIDEO_H264)
        .setAverageBitrate(bitrate)
        .build();
  }

  @Test
  public void initialQualityMatchesPortraitAndSignedPlaylists() {
    Format unknown = video("0", 2928000);
    Uri signed = Uri.parse("https://api/play?playlist=NzIwcC5tM3U4&sig=test");
    assertTrue(ReelMaxTrackSelector.matches(unknown, signed, "720"));
    assertFalse(ReelMaxTrackSelector.matches(unknown, signed, "360"));
    Format portrait = unknown.buildUpon().setWidth(480).setHeight(854).build();
    assertTrue(ReelMaxTrackSelector.matches(portrait, signed, "480"));
    assertFalse(ReelMaxTrackSelector.matches(portrait, signed, "720"));
  }

  @Test
  public void autoStartsLowAndRecoversWhenBuffered() {
    Format low = video("0", 500000);
    Format high = video("1", 1500000);
    BandwidthMeter meter = mock(BandwidthMeter.class);
    when(meter.getBitrateEstimate()).thenReturn(10_000_000L);
    ReelMaxTrackSelector.VideoFactory factory = new ReelMaxTrackSelector.VideoFactory(false);
    AdaptiveTrackSelection selection = factory.createAdaptiveTrackSelection(
        new TrackGroup(low, high), new int[] {0, 1}, 0, meter, ImmutableList.of());
    MediaChunkIterator[] it = {MediaChunkIterator.EMPTY, MediaChunkIterator.EMPTY};
    selection.updateSelectedTrack(0, 0, C.TIME_UNSET, ImmutableList.of(), it);
    assertEquals(low, selection.getSelectedFormat());
    selection.updateSelectedTrack(0, 6000000, C.TIME_UNSET, ImmutableList.of(), it);
    assertEquals(high, selection.getSelectedFormat());
    selection.updateSelectedTrack(0, 500000, C.TIME_UNSET, ImmutableList.of(), it);
    assertEquals(low, selection.getSelectedFormat());
    factory.manual = high;
    assertEquals(high, selection.getSelectedFormat());
  }

  @Test
  public void manualSelectionUsesSupportedTracksAndRestoresEmulatorAutoLimit() {
    Format low = video("0", 896000);
    Format high = video("1", 2928000);
    Format unsupported = video("2", 5192000);
    BandwidthMeter meter = mock(BandwidthMeter.class);
    when(meter.getBitrateEstimate()).thenReturn(20_000_000L);
    ReelMaxTrackSelector.VideoFactory factory = new ReelMaxTrackSelector.VideoFactory(true);
    AdaptiveTrackSelection selection =
        factory.createAdaptiveTrackSelection(
            new TrackGroup(low, high, unsupported), new int[] {0, 1}, 0, meter, ImmutableList.of());
    selection.updateSelectedTrack(
        0, 0, C.TIME_UNSET, ImmutableList.of(),
        new MediaChunkIterator[] {MediaChunkIterator.EMPTY, MediaChunkIterator.EMPTY});
    assertEquals(low, selection.getSelectedFormat());
    assertTrue(factory.supports(high));
    assertFalse(factory.supports(unsupported));
    factory.manual = high;
    assertEquals(high, selection.getSelectedFormat());
    assertEquals(1, selection.getSelectedIndexInTrackGroup());
    factory.manual = null;
    assertEquals(low, selection.getSelectedFormat());
    factory.manual = high;
    assertTrue(selection.excludeTrack(selection.getSelectedIndex(), 1000));
    assertEquals(low, selection.getSelectedFormat());
  }
}
