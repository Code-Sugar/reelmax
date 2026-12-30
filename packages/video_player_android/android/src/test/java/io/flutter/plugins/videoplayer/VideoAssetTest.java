// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import android.net.Uri;
import android.os.SystemClock;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.Player;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.exoplayer.LoadControl;
import androidx.media3.exoplayer.analytics.PlayerId;
import androidx.media3.exoplayer.source.MediaSource;
import androidx.media3.exoplayer.source.SinglePeriodTimeline;
import androidx.test.core.app.ApplicationProvider;
import java.util.HashMap;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/**
 * Unit tests for {@link VideoAsset}.
 *
 * <p>This test suite <em>narrowly verifies</em> that the {@link VideoAsset} factory methods, {@link
 * VideoAsset#fromRemoteUrl(String, VideoAsset.StreamingFormat, Map)} and {@link
 * VideoAsset#fromAssetUrl(String)} follow the contract they have documented.
 *
 * <p>In other tests of the player, a fake asset is likely to be used.
 */
@RunWith(RobolectricTestRunner.class)
public final class VideoAssetTest {
  @Test
  public void pausedHlsTransferYieldsUntilPlaybackResumes() throws Exception {
    HttpVideoAsset.PausedTransfer transfer = new HttpVideoAsset.PausedTransfer();
    DataSource source = mock(DataSource.class);
    DataSpec spec = new DataSpec(Uri.parse("https://cdn/segment.ts"));
    // A never-played neighbour can still prepare its first segment.
    transfer.onBytesTransferred(source, spec, true, 1024);
    transfer.onPlayWhenReadyChanged(false, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST);
    // Manual pause keeps buffering. Only leaving the episode parks the transfer.
    transfer.onBytesTransferred(source, spec, true, 1024);
    transfer.park(false, 350);
    CountDownLatch started = new CountDownLatch(1);
    FutureTask<Void> read = new FutureTask<>(() -> {
      // Leave only a bounded tail for a rapid return, then yield to the foreground.
      transfer.onBytesTransferred(source, spec, true, 8192);
      transfer.onBytesTransferred(source, spec, true, 8192);
      started.countDown();
      transfer.onBytesTransferred(source, spec, true, 1024);
      return null;
    });
    new Thread(read).start();
    try {
      assertTrue(started.await(1, TimeUnit.SECONDS));
      assertThrows(TimeoutException.class, () -> read.get(50, TimeUnit.MILLISECONDS));
    } finally {
      transfer.onPlayWhenReadyChanged(true, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST);
    }
    read.get(1, TimeUnit.SECONDS);
  }

  @Test
  public void localVideoRequiresAssetUrl() {
    assertThrows(
        IllegalArgumentException.class,
        () -> VideoAsset.fromAssetUrl("https://not.local/video.mp4"));
  }

  @Test
  public void localVideoCreatesMediaItem() {
    VideoAsset asset = VideoAsset.fromAssetUrl("asset:///asset-key");
    MediaItem mediaItem = asset.getMediaItem();

    assert mediaItem.localConfiguration != null;
    assertEquals(mediaItem.localConfiguration.uri, Uri.parse("asset:///asset-key"));
  }

  private static DefaultHttpDataSource.Factory mockHttpFactory() {
    DefaultHttpDataSource.Factory httpFactory = mock(DefaultHttpDataSource.Factory.class);
    when(httpFactory.setUserAgent(any())).thenReturn(httpFactory);
    when(httpFactory.setAllowCrossProtocolRedirects(anyBoolean())).thenReturn(httpFactory);
    when(httpFactory.setDefaultRequestProperties(anyMap())).thenReturn(httpFactory);
    return httpFactory;
  }

  @Test
  public void remoteVideoSetsUserAgentAndCrossProtocolRedirects() {
    final String userAgent = "A User Agent";
    VideoAsset asset =
        VideoAsset.fromRemoteUrl(
            "https://flutter.dev/video.mp4",
            VideoAsset.StreamingFormat.UNKNOWN,
            new HashMap<>(),
            userAgent);

    DefaultHttpDataSource.Factory mockFactory = mockHttpFactory();

    // Cast to HttpVideoAsset to call a testing-only method to intercept calls.
    ((HttpVideoAsset) asset)
        .getMediaSourceFactory(ApplicationProvider.getApplicationContext(), mockFactory);

    verify(mockFactory).setUserAgent(userAgent);
    verify(mockFactory).setAllowCrossProtocolRedirects(true);
    verify(mockFactory, never()).setDefaultRequestProperties(anyMap());
  }

  // This tests that without using the overrides we get a working, non-mocked object.
  //
  // I guess you could also start a local HTTP server, and try fetching with it, YMMV.
  @Test
  public void remoteVideoGetMediaSourceFactoryInProductionReturnsRealMediaSource() {
    VideoAsset asset =
        VideoAsset.fromRemoteUrl(
            "https://flutter.dev/video.mp4",
            VideoAsset.StreamingFormat.UNKNOWN,
            new HashMap<>(),
            null);

    MediaSource source =
        asset
            .getMediaSourceFactory(ApplicationProvider.getApplicationContext())
            .createMediaSource(asset.getMediaItem());
    assertEquals(
        Uri.parse("https://flutter.dev/video.mp4"),
        Objects.requireNonNull(source.getMediaItem().localConfiguration).uri);
  }

  @Test
  public void remoteVideoSetsAdditionalHttpHeadersIfProvided() {
    Map<String, String> headers = new HashMap<>();
    headers.put("X-Cache-Forever", "true");

    VideoAsset asset =
        VideoAsset.fromRemoteUrl(
            "https://flutter.dev/video.mp4", VideoAsset.StreamingFormat.UNKNOWN, headers, null);

    DefaultHttpDataSource.Factory mockFactory = mockHttpFactory();

    // Cast to HttpVideoAsset to call a testing-only method to intercept calls.
    ((HttpVideoAsset) asset)
        .getMediaSourceFactory(ApplicationProvider.getApplicationContext(), mockFactory);

    verify(mockFactory).setAllowCrossProtocolRedirects(true);
    verify(mockFactory).setDefaultRequestProperties(headers);
  }

  @Test
  public void playbackOptionsStayLocalToThePlayer() {
    Map<String, String> headers = new HashMap<>();
    headers.put("X-ReelMax-Start-Ms", "100432");
    headers.put("X-ReelMax-Initial-Quality", "720");
    headers.put("X-ReelMax-Preload", "2");
    headers.put("X-ReelMax-Muted-Preview", "1");
    headers.put("X-ReelMax-Cache-Scope", "scope");
    HttpVideoAsset asset =
        (HttpVideoAsset)
            VideoAsset.fromRemoteUrl(
                "https://cdn/master.m3u8", VideoAsset.StreamingFormat.HTTP_LIVE, headers, null);
    DefaultHttpDataSource.Factory factory = mockHttpFactory();
    asset.getMediaSourceFactory(ApplicationProvider.getApplicationContext(), factory);
    assertEquals("720", asset.getInitialQuality());
    assertTrue(asset.isMutedPreview());
    assertTrue(asset.preload);
    assertTrue(asset.distant);
    assertEquals("scope", asset.cacheScope);
    verify(factory, never()).setDefaultRequestProperties(anyMap());
  }

  private static LoadControl.Parameters buffer(long millis, boolean rebuffering, long stalledMs) {
    return buffer(millis, rebuffering, stalledMs, 0);
  }

  private static LoadControl.Parameters buffer(
      long millis, boolean rebuffering, long stalledMs, long positionMs) {
    SinglePeriodTimeline timeline = new SinglePeriodTimeline(
        30_000_000L, true, false, false, null, MediaItem.fromUri("https://cdn/playlist.m3u8"));
    return new LoadControl.Parameters(
        PlayerId.UNSET, timeline, new MediaSource.MediaPeriodId(timeline.getUidOfPeriod(0)),
        positionMs * 1000, millis * 1000, 1f, rebuffering || positionMs > 0, rebuffering, C.TIME_UNSET,
        rebuffering ? SystemClock.elapsedRealtime() - stalledMs : C.TIME_UNSET);
  }

  @Test
  public void slowResumeUsesAShorterReserveOnlyUntilReady() {
    Map<String, String> headers = new HashMap<>();
    headers.put("X-ReelMax-Start-Ms", "10000");
    HttpVideoAsset asset = (HttpVideoAsset) VideoAsset.fromRemoteUrl(
        "https://cdn/show.m3u8", VideoAsset.StreamingFormat.HTTP_LIVE, headers, null);
    LoadControl control = ReelMaxLoadControl.create(asset);
    control.onPrepared(PlayerId.UNSET);
    LoadControl.Parameters resume = buffer(1150, false, 0, 10000);
    assertFalse(control.shouldStartPlayback(resume));
    asset.pausedTransfer.window.slowStart = true;
    assertFalse(control.shouldStartPlayback(buffer(1149, false, 0, 10000)));
    assertTrue(control.shouldStartPlayback(resume));
    asset.pausedTransfer.window.handshakeLeadMs = 150;
    assertFalse(control.shouldStartPlayback(resume));
    assertTrue(control.shouldStartPlayback(buffer(1280, false, 0, 10000)));
    SystemClock.sleep(150);
    assertTrue(control.shouldStartPlayback(resume));
    assertFalse(control.shouldStartPlayback(buffer(1150, true, 100, 10000)));
    asset.pausedTransfer.onPlaybackStateChanged(Player.STATE_READY);
    assertFalse(control.shouldStartPlayback(resume));

    for (String option : new String[] {"X-ReelMax-Initial-Quality", "X-ReelMax-Preload"}) {
      Map<String, String> options = new HashMap<>(headers);
      options.put(option, option.equals("X-ReelMax-Preload") ? "1" : "720");
      HttpVideoAsset other = (HttpVideoAsset) VideoAsset.fromRemoteUrl(
          "https://cdn/show.m3u8", VideoAsset.StreamingFormat.HTTP_LIVE, options, null);
      other.pausedTransfer.window.slowStart = true;
      LoadControl otherControl = ReelMaxLoadControl.create(other);
      otherControl.onPrepared(PlayerId.UNSET);
      assertFalse(otherControl.shouldStartPlayback(resume));
    }
  }

  @Test
  public void onlyAParkedStallGetsTheShortReturnThreshold() {
    HttpVideoAsset asset = (HttpVideoAsset) VideoAsset.fromRemoteUrl(
        "https://cdn/show.m3u8", VideoAsset.StreamingFormat.HTTP_LIVE, new HashMap<>(), null);
    LoadControl control = ReelMaxLoadControl.create(asset);
    control.onPrepared(PlayerId.UNSET);
    LoadControl.Parameters resume = buffer(350, false, 0, 855);
    assertFalse(control.shouldStartPlayback(resume));
    asset.pausedTransfer.park(false, 800);
    asset.pausedTransfer.resume();
    assertFalse(control.shouldStartPlayback(resume));
    asset.pausedTransfer.park(true, 350);
    asset.pausedTransfer.resume();
    assertFalse(control.shouldStartPlayback(buffer(200, false, 0, 855)));
    assertFalse(control.shouldStartPlayback(buffer(350, false, 0)));
    assertTrue(control.shouldStartPlayback(resume));
    asset.pausedTransfer.onPlaybackStateChanged(Player.STATE_READY);
    assertFalse(control.shouldStartPlayback(resume));
  }

  @Test
  public void hlsUsesDifferentReservesForColdStartsPreloadsAndRelapses() {
    Map<String, String> headers = new HashMap<>();
    String url = "https://cdn/playlist.m3u8";
    HttpVideoAsset first = (HttpVideoAsset) VideoAsset.fromRemoteUrl(
        url, VideoAsset.StreamingFormat.HTTP_LIVE, headers, null);
    LoadControl cold = ReelMaxLoadControl.create(first);
    headers.put("X-ReelMax-Preload", "1");
    HttpVideoAsset preload = (HttpVideoAsset) VideoAsset.fromRemoteUrl(
        url, VideoAsset.StreamingFormat.HTTP_LIVE, headers, null);
    LoadControl next = ReelMaxLoadControl.create(preload);
    cold.onPrepared(PlayerId.UNSET);
    next.onPrepared(PlayerId.UNSET);
    assertFalse(cold.shouldStartPlayback(buffer(749, false, 0)));
    assertTrue(cold.shouldStartPlayback(buffer(750, false, 0)));
    first.pausedTransfer.window.slowStart = true;
    assertFalse(cold.shouldStartPlayback(buffer(949, false, 0)));
    assertTrue(cold.shouldStartPlayback(buffer(950, false, 0)));
    preload.pausedTransfer.window.slowStart = true;
    assertFalse(next.shouldStartPlayback(buffer(449, false, 0)));
    assertTrue(next.shouldStartPlayback(buffer(450, false, 0)));
    headers.put("X-ReelMax-Initial-Quality", "720");
    LoadControl manual = ReelMaxLoadControl.create(
        VideoAsset.fromRemoteUrl(url, VideoAsset.StreamingFormat.HTTP_LIVE, headers, null));
    manual.onPrepared(PlayerId.UNSET);
    assertFalse(manual.shouldStartPlayback(buffer(700, false, 0)));
    assertFalse(next.shouldStartPlayback(buffer(200, true, 100)));
    assertFalse(next.shouldStartPlayback(buffer(1199, true, 400)));
    assertTrue(next.shouldStartPlayback(buffer(1200, true, 400)));
    assertFalse(next.shouldStartPlayback(buffer(1200, true, 400)));
    assertFalse(next.shouldStartPlayback(buffer(1399, true, 750)));
    assertTrue(next.shouldStartPlayback(buffer(1400, true, 750)));
    assertFalse(next.shouldStartPlayback(buffer(500, true, 779)));
    assertFalse(next.shouldStartPlayback(buffer(499, true, 780)));
    assertTrue(next.shouldStartPlayback(buffer(500, true, 780)));
    assertTrue(next.shouldStartPlayback(buffer(450, true, 2000)));
    SystemClock.sleep(5600);
    assertTrue(next.shouldStartPlayback(buffer(1200, true, 500)));
    assertFalse(next.shouldStartPlayback(buffer(300, true, 3500)));
    assertTrue(next.shouldStartPlayback(buffer(500, true, 3500)));
    LoadControl other = ReelMaxLoadControl.create();
    other.onPrepared(PlayerId.UNSET);
    assertFalse(other.shouldStartPlayback(buffer(800, false, 0)));
    assertFalse(other.shouldStartPlayback(buffer(650, true, 900)));
  }

  @Test
  public void rtspVideoRequiresRtspUrl() {
    assertThrows(
        IllegalArgumentException.class, () -> VideoAsset.fromRtspUrl("https://not.rtsp/video.mp4"));
  }

  @Test
  public void rtspVideoCreatesMediaItem() {
    VideoAsset asset = VideoAsset.fromRtspUrl("rtsp://test:pass@flutter.dev/stream");
    MediaItem mediaItem = asset.getMediaItem();

    assert mediaItem.localConfiguration != null;
    assertEquals(
        mediaItem.localConfiguration.uri, Uri.parse("rtsp://test:pass@flutter.dev/stream"));
  }
}
