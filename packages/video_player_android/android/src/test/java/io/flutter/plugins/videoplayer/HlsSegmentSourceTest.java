package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.timeout;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import android.net.Uri;
import android.os.SystemClock;
import androidx.media3.datasource.ByteArrayDataSource;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import androidx.media3.exoplayer.hls.playlist.HlsMediaPlaylist;
import androidx.media3.exoplayer.hls.playlist.HlsPlaylistParser;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

@RunWith(RobolectricTestRunner.class)
public final class HlsSegmentSourceTest {
  private static final Uri FIRST = Uri.parse("https://cdn.example/show/a.ts");
  private static final Uri NEXT = Uri.parse("https://cdn.example/show/b.ts?part=2");
  private static final Uri LIST = Uri.parse("https://cdn.example/show/playlist.m3u8");
  private static final String VOD =
      "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:0\n"
          + "#EXT-X-PLAYLIST-TYPE:VOD\n";

  private static Uri firstSegment(Uri base, String prefix) {
    byte[] data = prefix.getBytes(StandardCharsets.UTF_8);
    return new HlsSegmentSource.VodPrefix(base, 0).read(data, 0, data.length);
  }

  @Test
  public void resumeMatchesExactBoundaryAcrossReadsWithoutOpeningTheBeginning() {
    String text = VOD + "#EXTINF:1.75,\r\na.ts\r\n#EXTINF:2,\nb.ts?part=2\n";
    byte[] data = text.getBytes(StandardCharsets.UTF_8);
    HlsSegmentSource.VodPrefix prefix = new HlsSegmentSource.VodPrefix(LIST, 1750);
    for (int i = 0; i < data.length - 1; i++) assertNull(prefix.read(data, i, 1));
    assertEquals(NEXT, prefix.read(data, data.length - 1, 1));
    assertNull(prefix.read(data, 0, data.length));
    assertEquals(FIRST, new HlsSegmentSource.VodPrefix(LIST, 1749).read(data, 0, data.length));
    assertNull(new HlsSegmentSource.VodPrefix(LIST, 3750).read(data, 0, data.length));
    for (String extra : new String[] {"#EXT-X-GAP\n", "#EXT-X-KEY:METHOD=AES-128\n",
        "#EXT-X-DISCONTINUITY\n", "#EXTINF:bad,\n", "#EXTINF:0,\n"}) {
      byte[] bad = text.replace("#EXTINF:2,", extra + "#EXTINF:2,").getBytes(StandardCharsets.UTF_8);
      assertNull(new HlsSegmentSource.VodPrefix(LIST, 1800).read(bad, 0, bad.length));
    }
  }

  @Test
  public void firstSegmentNeedsCompleteClearSameOriginVodPrefix() {
    String tail = "#EXTINF:2,\na.ts\n";
    assertEquals(FIRST, firstSegment(LIST, VOD + tail));
    assertEquals(NEXT, firstSegment(LIST, VOD + "#EXTINF:2,\n" + NEXT + "\n"));
    assertNull(firstSegment(LIST, VOD + "#EXTINF:2,\na.ts"));
    assertNull(firstSegment(LIST, VOD.replace("VOD", "EVENT") + tail));
    assertNull(firstSegment(LIST, VOD + "#EXT-X-KEY:METHOD=AES-128\n" + tail));
    assertNull(firstSegment(LIST, VOD + "#EXT-X-MAP:URI=\"init\"\n" + tail));
    assertNull(firstSegment(LIST, VOD + "#EXTINF:2,\n#EXT-X-BYTERANGE:80@0\na.ts\n"));
    assertNull(firstSegment(LIST, VOD + "#EXTINF:2,\nhttps://elsewhere/a.ts\n"));
    assertNull(firstSegment(LIST, VOD + "#EXTINF:2,\nhttp://cdn.example/a.ts\n"));
  }

  @Test
  public void firstHeaderOpensDuringPlaylistAndIsConsumedOnce() throws Exception {
    checkFirstHeader(new HlsSegmentSource.SegmentCache("first"));
  }

  @Test
  public void previewOpensFirstHeaderWithoutSharingEpisodeCache() throws Exception {
    checkFirstHeader(null);
  }

  private void checkFirstHeader(HlsSegmentSource.SegmentCache cache) throws Exception {
    DataSource.Factory factory = mock(DataSource.Factory.class);
    DataSource manifest = mock(DataSource.class);
    DataSource network = mock(DataSource.class);
    when(factory.createDataSource()).thenReturn(manifest, network);
    when(manifest.getUri()).thenReturn(LIST);
    byte[] prefix = (VOD + "#EXTINF:2,\na.ts\n").getBytes(StandardCharsets.UTF_8);
    when(manifest.read(any(), anyInt(), anyInt())).thenReturn(prefix.length);
    when(network.open(any())).thenReturn(123L);
    HlsSegmentSource.Window window = new HlsSegmentSource.Window();
    window.cache = cache;
    HlsSegmentSource list = new HlsSegmentSource(factory, window, true);
    HlsSegmentSource media = new HlsSegmentSource(factory, window);
    TransferListener meter = mock(TransferListener.class);
    media.addTransferListener(meter);
    DataSpec spec = new DataSpec.Builder().setUri(LIST).setFlags(DataSpec.FLAG_ALLOW_GZIP).build();
    try {
      window.openInitial(factory, spec);
      verify(manifest, timeout(1000)).open(spec);
      list.open(spec);
      list.read(prefix, 0, prefix.length);
      verify(network, timeout(1000)).open(any());
      verify(network, never()).read(any(), anyInt(), anyInt());
      DataSpec first = new DataSpec(FIRST);
      assertEquals(123L, media.open(first));
      verify(meter).onTransferStart(network, first, true);
      verify(network).addTransferListener(meter);
      verify(factory, times(2)).createDataSource();
    } finally {
      list.close();
      media.close();
      window.release();
    }
  }

  @Test
  public void thirdVariantYieldsUntilPromotedAndNeverStartsFirstSegment() throws Exception {
    HlsSegmentSource.Window third = new HlsSegmentSource.Window();
    third.cache = new HlsSegmentSource.SegmentCache("third");
    third.cache.firstReady = new CountDownLatch(1);
    third.foreground = new CountDownLatch(1);
    third.distant = third.playlistsOnly = true;
    DataSource.Factory factory = mock(DataSource.Factory.class);
    DataSource manifest = mock(DataSource.class);
    when(factory.createDataSource()).thenReturn(manifest);
    when(manifest.getUri()).thenReturn(LIST);
    byte[] prefix = (VOD + "#EXTINF:2,\na.ts\n").getBytes(StandardCharsets.UTF_8);
    when(manifest.read(any(), anyInt(), anyInt())).thenReturn(prefix.length);
    HlsSegmentSource list = new HlsSegmentSource(factory, third, true);
    try {
      third.manifestOpened();
      java.util.concurrent.FutureTask<Long> open = new java.util.concurrent.FutureTask<>(
          () -> list.open(new DataSpec(LIST)));
      new Thread(open).start();
      verify(manifest, timeout(1000)).open(any());
      org.junit.Assert.assertFalse(open.isDone());
      third.promote();
      open.get(1, TimeUnit.SECONDS);
      list.read(prefix, 0, prefix.length);
      verify(factory).createDataSource();
    } finally {
      list.close();
      third.release();
    }
  }

  @Test
  public void changedSignatureDiscardsInitialConnection() throws Exception {
    DataSource.Factory factory = mock(DataSource.Factory.class);
    DataSource unused = mock(DataSource.class);
    DataSource correct = mock(DataSource.class);
    when(factory.createDataSource()).thenReturn(unused, correct);
    when(correct.open(any())).thenReturn(321L);
    HlsSegmentSource.Window window = new HlsSegmentSource.Window();
    HlsSegmentSource media = new HlsSegmentSource(factory, window);
    try {
      window.openInitial(factory, new DataSpec(FIRST));
      DataSpec changed = new DataSpec(FIRST.buildUpon().query("new").build());
      assertEquals(321L, media.open(changed));
      verify(unused, timeout(1000)).close();
      verify(correct).open(changed);
    } finally {
      media.close();
      window.release();
    }
  }

  private static HlsMediaPlaylist playlist(String tail) throws IOException {
    String text = "#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2,\na.ts\n#EXTINF:2,\n" + tail;
    return (HlsMediaPlaylist) new HlsPlaylistParser().parse(
        Uri.parse("https://cdn.example/show/playlist.m3u8"),
        new ByteArrayInputStream(text.getBytes(StandardCharsets.UTF_8)));
  }

  @Test
  public void followsOnlyClearSameOriginVodSegments() throws Exception {
    String tail = "b.ts?part=2\n#EXT-X-ENDLIST\n";
    assertEquals(NEXT, HlsSegmentSource.following(playlist(tail), FIRST));
    assertNull(HlsSegmentSource.following(playlist(tail), NEXT));
    assertNull(HlsSegmentSource.following(playlist("b.ts\n"), FIRST));
    assertNull(HlsSegmentSource.following(playlist("https://other.example/" + tail), FIRST));
    assertNull(HlsSegmentSource.following(playlist("#EXT-X-GAP\n" + tail), FIRST));
    assertNull(HlsSegmentSource.following(playlist("#EXT-X-BYTERANGE:100@0\n" + tail), FIRST));
    assertNull(HlsSegmentSource.following(
        playlist("#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\n" + tail), FIRST));
  }

  @Test
  public void reusesOnlyCompleteSegmentsWithinOneSession() throws Exception {
    DataSource.Factory factory = mock(DataSource.Factory.class);
    DataSource network = mock(DataSource.class);
    when(factory.createDataSource()).thenReturn(network);
    when(network.open(any())).thenReturn(100L);
    when(network.getUri()).thenReturn(FIRST);
    when(network.read(any(), anyInt(), anyInt())).thenReturn(50);
    HlsSegmentSource.Window window = new HlsSegmentSource.Window();
    window.cache = new HlsSegmentSource.SegmentCache("one");
    HlsSegmentSource source = new HlsSegmentSource(factory, window);
    DataSpec spec = new DataSpec(FIRST);
    byte[] bytes = new byte[100];
    try {
      source.open(spec);
      source.read(bytes, 0, 50);
      source.close();
      assertNull(window.cache.get(FIRST));
      source.open(spec);
      source.read(bytes, 0, 50);
      source.read(bytes, 50, 50);
      source.close();
      source = new HlsSegmentSource(factory, window);
      assertEquals(100, source.open(spec));
      assertEquals(100, source.read(bytes, 0, 100));
      source.close();
      verify(network, times(2)).open(any());
      source.open(spec.subrange(50));
      source.close();
      source.open(new DataSpec(FIRST.buildUpon().query("new").build()));
      source.close();
      window.cache = new HlsSegmentSource.SegmentCache("two");
      source.open(spec);
      verify(network, times(5)).open(any());
    } finally {
      source.close();
      window.release();
    }
  }

  @Test
  public void readAheadPreservesShortReadsAndOnlyCachesConsumedSegments() throws Exception {
    byte[] payload = new byte[25004];
    new java.util.Random(4).nextBytes(payload);
    HlsSegmentSource.Window window = new HlsSegmentSource.Window();
    window.cache = new HlsSegmentSource.SegmentCache("active");
    window.update(playlist("b.ts\n#EXT-X-ENDLIST\n"));
    HlsSegmentSource source =
        new HlsSegmentSource(() -> new ByteArrayDataSource(payload), window);
    try {
      source.open(new DataSpec(FIRST));
      byte[] data = new byte[payload.length];
      assertEquals(0, source.read(data, 0, 0));
      assertEquals(10, source.read(data, 0, 10));
      assertFalse(window.slowStart);
      source.close();
      assertNull(window.cache.get(FIRST));
      source.open(new DataSpec(FIRST));
      SystemClock.sleep(500);
      for (int offset = 0; offset < data.length; ) {
        int n = source.read(data, offset, Math.min(188, data.length - offset));
        assertTrue(n > 0);
        offset += n;
      }
      assertEquals(-1, source.read(data, 0, 1));
      assertTrue(window.slowStart);
      assertArrayEquals(payload, data);
      assertArrayEquals(payload, window.cache.get(FIRST));
    } finally {
      source.close();
      window.release();
    }
  }

  @Test
  public void closingInterruptsAnOutstandingReadBeforeClosingTheSource() throws Exception {
    checkOutstandingRead(false);
  }

  @Test
  public void foregroundReadsAheadBeforeTheFirstFrameAndCancelsOnClose() throws Exception {
    checkOutstandingRead(true);
  }

  private void checkOutstandingRead(boolean starting) throws Exception {
    DataSource network = mock(DataSource.class);
    when(network.open(any())).thenReturn(20000L);
    CountDownLatch reading = new CountDownLatch(1);
    CountDownLatch stopped = new CountDownLatch(1);
    when(network.read(any(), anyInt(), anyInt())).thenReturn(8192).thenAnswer(call -> {
      reading.countDown();
      try {
        new CountDownLatch(1).await(3, TimeUnit.SECONDS);
      } catch (InterruptedException cancelled) {
        stopped.countDown();
      }
      return -1;
    });
    HlsSegmentSource.Window window = new HlsSegmentSource.Window();
    window.cache = new HlsSegmentSource.SegmentCache("active");
    if (starting) {
      window.cache.firstReady = window.ready;
    } else {
      window.update(playlist("b.ts\n#EXT-X-ENDLIST\n"));
    }
    HlsSegmentSource source = new HlsSegmentSource(() -> network, window);
    try {
      source.open(new DataSpec(FIRST));
      if (!starting) SystemClock.sleep(250);
      assertEquals(10, source.read(new byte[10], 0, 10));
      assertTrue(reading.await(2, TimeUnit.SECONDS));
    } finally {
      source.close();
      window.release();
    }
    assertEquals(0, stopped.getCount());
    verify(network).close();
  }

  @Test
  public void slowForegroundSetsOneDeadlineAndDoesNotExtendItOnEachRead() throws Exception {
    HlsSegmentSource.Window first = new HlsSegmentSource.Window();
    first.cache = new HlsSegmentSource.SegmentCache("start");
    first.cache.firstReady = first.ready;
    HlsSegmentSource media =
        new HlsSegmentSource(() -> new ByteArrayDataSource(new byte[32768]), first);
    byte[] block = new byte[8192];
    try {
      media.open(new DataSpec(FIRST));
      media.read(block, 0, block.length);
      assertEquals(0, first.cache.protectUntilMs);
      SystemClock.sleep(500);
      media.read(block, 0, block.length);
      long deadline = first.cache.protectUntilMs;
      assertTrue(deadline > SystemClock.elapsedRealtime());
      SystemClock.sleep(5000);
      media.read(block, 0, block.length);
      assertEquals(deadline, first.cache.protectUntilMs);
      assertTrue(deadline <= SystemClock.elapsedRealtime());
    } finally {
      media.close();
      first.release();
    }
  }

  @Test
  public void slowFirstEpisodeKeepsOnlyAWarmPrefixUntilSwipe() throws Exception {
    HlsSegmentSource.Window next = new HlsSegmentSource.Window();
    next.cache = new HlsSegmentSource.SegmentCache("slow");
    next.foreground = next.cache.firstReady = new CountDownLatch(0);
    next.cache.protectUntilMs = SystemClock.elapsedRealtime() + 5000;
    byte[] block = new byte[8192];
    HlsSegmentSource media =
        new HlsSegmentSource(() -> new ByteArrayDataSource(new byte[65536]), next);
    try {
      media.open(new DataSpec(FIRST));
      for (int i = 0; i < 3; i++) assertEquals(block.length, media.read(block, 0, block.length));
      CountDownLatch started = new CountDownLatch(1);
      FutureTask<Integer> read = new FutureTask<>(() -> {
        started.countDown();
        return media.read(block, 0, block.length);
      });
      new Thread(read).start();
      assertTrue(started.await(1, TimeUnit.SECONDS));
      assertThrows(TimeoutException.class, () -> read.get(50, TimeUnit.MILLISECONDS));
      next.promote();
      assertEquals(block.length, (int) read.get(1, TimeUnit.SECONDS));
    } finally {
      next.release();
      media.close();
    }
  }

  @Test
  public void previousSlowStartDoesNotLimitAnotherForeground() throws Exception {
    HlsSegmentSource.Window next = new HlsSegmentSource.Window();
    next.cache = new HlsSegmentSource.SegmentCache("same-route");
    next.cache.protectUntilMs = SystemClock.elapsedRealtime() + 5000;
    next.cache.firstReady = new CountDownLatch(0);
    next.foreground = new CountDownLatch(0);
    try {
      assertEquals(0, next.yieldFirstRead());
    } finally {
      next.release();
    }
  }

  @Test
  public void weakStartDefersDistantVariantUntilNextSelection() throws Exception {
    HlsSegmentSource.Window third = new HlsSegmentSource.Window();
    third.cache = new HlsSegmentSource.SegmentCache("slow");
    third.cache.firstReady = new CountDownLatch(0);
    third.cache.protectUntilMs = SystemClock.elapsedRealtime() + 5000;
    third.foreground = new CountDownLatch(1);
    third.distant = true;
    try {
      assertFalse(third.manifestOpened());
      FutureTask<Boolean> variant = new FutureTask<>(third::manifestOpened);
      new Thread(variant).start();
      assertThrows(TimeoutException.class, () -> variant.get(50, TimeUnit.MILLISECONDS));
      third.foreground.countDown();
      assertTrue(variant.get(1, TimeUnit.SECONDS));
    } finally {
      third.promote();
      third.release();
    }
  }

  @Test
  public void distantReadWaitsForSelectionNotDecoderReadiness() throws Exception {
    HttpVideoAsset.PausedTransfer next = new HttpVideoAsset.PausedTransfer();
    HlsSegmentSource.Window third = new HlsSegmentSource.Window();
    third.foreground = next.window.selected;
    third.distant = true;
    try {
      next.onPlaybackStateChanged(androidx.media3.common.Player.STATE_READY);
      assertEquals(1, third.foreground.getCount());
      next.onPlayWhenReadyChanged(true, 1);
      assertEquals(0, third.foreground.getCount());
      third.yieldFirstRead();
      assertNull(third.foreground);
    } finally {
      next.window.release();
      third.release();
    }
  }

  @Test
  public void thirdEpisodeCannotOpenMediaUntilPlayback() throws Exception {
    DataSource.Factory factory = mock(DataSource.Factory.class);
    DataSource network = mock(DataSource.class);
    when(factory.createDataSource()).thenReturn(network);
    when(network.open(any())).thenReturn(100L);
    HttpVideoAsset.PausedTransfer first = new HttpVideoAsset.PausedTransfer();
    HlsSegmentSource.Window third = new HlsSegmentSource.Window();
    third.cache = first.window.cache = new HlsSegmentSource.SegmentCache("test");
    third.playlistsOnly = true;
    HlsSegmentSource source = new HlsSegmentSource(factory, third);
    java.util.concurrent.FutureTask<Long> open = new java.util.concurrent.FutureTask<>(
        () -> source.open(new DataSpec(FIRST)));
    try {
      new Thread(open).start();
      org.mockito.Mockito.verify(network, org.mockito.Mockito.after(80).never()).open(any());
      first.onPlayWhenReadyChanged(true, 0);
      assertEquals(100L, (long) open.get(2, TimeUnit.SECONDS));
    } finally {
      open.cancel(true);
      source.close();
      first.window.release();
      third.release();
    }
  }

  @Test
  public void preopensAfterPlaybackStartsPastSegmentMidpoint() throws Exception {
    DataSource.Factory factory = mock(DataSource.Factory.class);
    DataSource first = mock(DataSource.class);
    DataSource next = mock(DataSource.class);
    when(factory.createDataSource()).thenReturn(first, next);
    when(first.open(any())).thenReturn(100L);
    when(first.read(any(), anyInt(), anyInt())).thenReturn(60, 20);
    HlsSegmentSource.Window window = new HlsSegmentSource.Window();
    HlsSegmentSource source = new HlsSegmentSource(factory, window);
    try {
      source.open(new DataSpec(FIRST));
      SystemClock.sleep(400);
      source.read(new byte[60], 0, 60);
      verify(factory).createDataSource();
      window.update(playlist("b.ts?part=2\n#EXT-X-ENDLIST\n"));
      SystemClock.sleep(180);
      source.read(new byte[20], 0, 20);
      verify(factory, times(2)).createDataSource();
    } finally {
      source.close();
      window.release();
    }
  }

  @Test
  public void reusesOpenedConnectionWithoutReadingBodyAhead() throws Exception {
    checkNextRequest(false);
  }

  @Test
  public void rangeRetryClosesUnusedConnectionAndOpensNormally() throws Exception {
    checkNextRequest(true);
  }

  private static void checkNextRequest(boolean range) throws Exception {
    DataSource.Factory factory = mock(DataSource.Factory.class);
    DataSource first = mock(DataSource.class);
    DataSource next = mock(DataSource.class);
    DataSource retry = mock(DataSource.class);
    when(factory.createDataSource()).thenReturn(first, next, retry);
    when(first.open(any())).thenReturn(100L);
    when(first.read(any(), anyInt(), anyInt())).thenReturn(60);
    CountDownLatch opened = new CountDownLatch(1);
    when(next.open(any())).thenAnswer(call -> {
      opened.countDown();
      return 300L;
    });
    when(retry.open(any())).thenReturn(200L);
    HlsSegmentSource.Window window = new HlsSegmentSource.Window();
    HlsSegmentSource source = new HlsSegmentSource(factory, window);
    try {
      window.update(playlist("b.ts?part=2\n#EXT-X-ENDLIST\n"));
      source.open(new DataSpec(FIRST));
      SystemClock.sleep(700);
      source.read(new byte[60], 0, 60);
      assertTrue(opened.await(2, TimeUnit.SECONDS));
      source.close();
      verify(next, never()).read(any(), anyInt(), anyInt());
      DataSpec spec = new DataSpec(NEXT);
      assertEquals(range ? 200L : 300L, source.open(range ? spec.subrange(100) : spec));
      verify(factory, times(range ? 3 : 2)).createDataSource();
      verify(next).open(any());
    } finally {
      source.close();
      window.release();
    }
    verify(next, timeout(1000)).close();
  }
}
