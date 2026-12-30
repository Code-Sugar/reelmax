// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;
import static org.robolectric.Shadows.shadowOf;

import android.graphics.SurfaceTexture;
import android.os.Looper;
import android.view.Surface;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.VideoSize;
import androidx.media3.exoplayer.DecoderCounters;
import androidx.media3.exoplayer.ExoPlayer;
import io.flutter.plugins.videoplayer.texture.TextureVideoPlayer;
import io.flutter.view.TextureRegistry;
import java.util.concurrent.TimeUnit;
import org.junit.Before;
import org.junit.Rule;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Captor;
import org.mockito.InOrder;
import org.mockito.Mock;
import org.mockito.junit.MockitoJUnit;
import org.mockito.junit.MockitoRule;
import org.robolectric.RobolectricTestRunner;

/**
 * Unit tests for {@link TextureVideoPlayer}.
 *
 * <p>This test suite <em>narrowly verifies</em> that {@link TextureVideoPlayer} interfaces with the
 * {@link ExoPlayer} interface <em>exactly</em> as it did when the test suite was created. That is,
 * if the behavior changes, this test will need to change. However, this suite should catch bugs
 * related to <em>"this is a safe refactor with no behavior changes"</em>.
 */
@RunWith(RobolectricTestRunner.class)
public final class TextureVideoPlayerTest {
  private static final String FAKE_ASSET_URL = "https://flutter.dev/movie.mp4";
  private FakeVideoAsset fakeVideoAsset;

  @Mock private VideoPlayerCallbacks mockEvents;
  @Mock private TextureRegistry.SurfaceProducer mockProducer;
  @Mock private ExoPlayer mockExoPlayer;
  @Captor private ArgumentCaptor<AudioAttributes> attributesCaptor;
  @Captor private ArgumentCaptor<TextureRegistry.SurfaceProducer.Callback> callbackCaptor;
  @Captor private ArgumentCaptor<Player.Listener> listenerCaptor;

  @Rule public MockitoRule initRule = MockitoJUnit.rule();

  @Before
  public void setUp() {
    fakeVideoAsset = new FakeVideoAsset(FAKE_ASSET_URL);
    when(mockProducer.getSurface()).thenReturn(mock(Surface.class));
    when(mockProducer.handlesCropAndRotation()).thenReturn(true);
  }

  private VideoPlayer createVideoPlayer() {
    return createVideoPlayer(new VideoPlayerOptions());
  }

  private TextureVideoPlayer createVideoPlayer(VideoPlayerOptions options) {
    return new TextureVideoPlayer(
        mockEvents, mockProducer, fakeVideoAsset.getMediaItem(), options, () -> mockExoPlayer);
  }

  @Test
  public void surfaceTextureOutputIsAttachedAndReleasedAfterPlayer() {
    TextureRegistry.SurfaceTextureEntry entry = mock(TextureRegistry.SurfaceTextureEntry.class);
    SurfaceTexture texture = new SurfaceTexture(0);
    when(entry.surfaceTexture()).thenReturn(texture);
    TextureVideoPlayer player =
        new TextureVideoPlayer(
            mockEvents,
            entry,
            fakeVideoAsset.getMediaItem(),
            new VideoPlayerOptions(),
            () -> mockExoPlayer);

    InOrder order = inOrder(mockExoPlayer, entry);
    order.verify(mockExoPlayer).setVideoSurface(notNull());
    player.dispose();
    order.verify(mockExoPlayer).release();
    order.verify(entry).release();
    texture.release();
  }

  @Test
  public void surfaceProducerRecoversFrozenFramesOnlyWithAnAttachedSurface() {
    TextureVideoPlayer player = createVideoPlayer(new VideoPlayerOptions());
    DecoderCounters counters = new DecoderCounters();
    counters.renderedOutputBufferCount = 42;
    when(mockExoPlayer.getVideoDecoderCounters()).thenReturn(counters);
    when(mockExoPlayer.isPlaying()).thenReturn(true);
    when(mockExoPlayer.getCurrentPosition()).thenReturn(1000L);
    verify(mockExoPlayer, atLeastOnce()).addListener(listenerCaptor.capture());
    for (Player.Listener listener : listenerCaptor.getAllValues()) {
      listener.onIsPlayingChanged(true);
    }
    shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS);
    player.onSurfaceCleanup();
    when(mockExoPlayer.getCurrentPosition()).thenReturn(5000L);
    shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS);
    verify(mockExoPlayer, never()).seekTo(anyLong());
    player.onSurfaceAvailable();
    shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS);
    when(mockExoPlayer.getCurrentPosition()).thenReturn(8500L);
    shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS);
    verify(mockExoPlayer).seekTo(5000L);
    player.dispose();
  }

  @Test
  public void stalledTextureReturnsToTheLastPlayingFrameOnlyOnce() {
    TextureRegistry.SurfaceTextureEntry entry = mock(TextureRegistry.SurfaceTextureEntry.class);
    SurfaceTexture texture = new SurfaceTexture(0);
    when(entry.surfaceTexture()).thenReturn(texture);
    DecoderCounters counters = new DecoderCounters();
    counters.renderedOutputBufferCount = 20;
    when(mockExoPlayer.getVideoDecoderCounters()).thenReturn(counters);
    when(mockExoPlayer.getCurrentPosition()).thenReturn(7000L);
    when(mockExoPlayer.isPlaying()).thenReturn(true);
    TextureVideoPlayer player =
        new TextureVideoPlayer(
            mockEvents,
            entry,
            fakeVideoAsset.getMediaItem(),
            new VideoPlayerOptions(),
            () -> mockExoPlayer);
    verify(mockExoPlayer, atLeastOnce()).addListener(listenerCaptor.capture());
    for (Player.Listener listener : listenerCaptor.getAllValues()) {
      listener.onIsPlayingChanged(true);
    }
    shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS);
    // A user seek can advance the clock by seconds without an intervening frame.
    for (Player.Listener listener : listenerCaptor.getAllValues()) {
      listener.onPositionDiscontinuity(
          mock(Player.PositionInfo.class),
          mock(Player.PositionInfo.class),
          Player.DISCONTINUITY_REASON_SEEK);
    }
    when(mockExoPlayer.getCurrentPosition()).thenReturn(15000L);
    shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS);
    verify(mockExoPlayer, never()).seekTo(anyLong());
    counters.renderedOutputBufferCount++;
    when(mockExoPlayer.getCurrentPosition()).thenReturn(16000L);
    shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS);
    verify(mockExoPlayer, never()).seekTo(anyLong());
    when(mockExoPlayer.getCurrentPosition()).thenReturn(19500L);
    shadowOf(Looper.getMainLooper()).idleFor(7, TimeUnit.SECONDS);
    verify(mockExoPlayer, times(1)).seekTo(16000L);
    player.dispose();
    clearInvocations(mockExoPlayer);
    shadowOf(Looper.getMainLooper()).idleFor(1, TimeUnit.SECONDS);
    verifyNoInteractions(mockExoPlayer);
    texture.release();
  }

  @Test
  public void loadsAndPreparesProvidedMediaEnablesAudioFocusByDefault() {
    VideoPlayer videoPlayer = createVideoPlayer();

    verify(mockExoPlayer).setMediaItem(fakeVideoAsset.getMediaItem());
    verify(mockExoPlayer).prepare();
    verify(mockProducer).getSurface();
    verify(mockExoPlayer).setVideoSurface(any());

    verify(mockExoPlayer).setAudioAttributes(attributesCaptor.capture(), eq(true));
    assertEquals(C.AUDIO_CONTENT_TYPE_MOVIE, attributesCaptor.getValue().contentType);

    videoPlayer.dispose();
  }

  @Test
  public void onSurfaceProducerCleanupAndAvailableRemovesAndRestoresSurface() {
    VideoPlayer videoPlayer = createVideoPlayer();

    verify(mockProducer).setCallback(callbackCaptor.capture());
    verify(mockExoPlayer).setVideoSurface(notNull());
    verify(mockExoPlayer, never()).release();

    when(mockExoPlayer.getCurrentPosition()).thenReturn(10L);
    when(mockExoPlayer.getRepeatMode()).thenReturn(Player.REPEAT_MODE_ALL);
    when(mockExoPlayer.getVolume()).thenReturn(0.5f);
    when(mockExoPlayer.getPlaybackParameters()).thenReturn(new PlaybackParameters(2.5f));

    TextureRegistry.SurfaceProducer.Callback producerLifecycle = callbackCaptor.getValue();
    producerLifecycle.onSurfaceCleanup();

    verify(mockExoPlayer).setVideoSurface(null);

    reset(mockExoPlayer);
    producerLifecycle.onSurfaceAvailable();

    verify(mockExoPlayer).setVideoSurface(notNull());

    videoPlayer.dispose();
  }

  @Test
  public void onSurfaceProducerCleanupDoesNotStopOrPauseVideo() {
    VideoPlayer videoPlayer = createVideoPlayer();

    verify(mockProducer).setCallback(callbackCaptor.capture());
    TextureRegistry.SurfaceProducer.Callback producerLifecycle = callbackCaptor.getValue();
    producerLifecycle.onSurfaceCleanup();

    verify(mockExoPlayer, never()).stop();
    verify(mockExoPlayer, never()).pause();
    verify(mockExoPlayer, never()).setPlayWhenReady(anyBoolean());

    videoPlayer.dispose();
  }

  @Test
  public void onInitializedCalledWhenVideoPlayerInitiallyCreated() {
    VideoPlayer videoPlayer = createVideoPlayer();

    // Pretend we have a video, and capture the registered event listener.
    when(mockExoPlayer.getVideoSize()).thenReturn(new VideoSize(300, 200));
    verify(mockExoPlayer, times(2)).addListener(listenerCaptor.capture());
    for (Player.Listener listener : listenerCaptor.getAllValues()) {
      listener.onPlaybackStateChanged(Player.STATE_READY);
    }
    verify(mockEvents).onInitialized(anyInt(), anyInt(), anyLong(), anyInt());

    videoPlayer.dispose();
  }

  @Test
  public void onSurfaceAvailableDoesNotSendInitializeEventAgain() {
    // The VideoPlayer contract assumes that the event "initialized" is sent exactly once
    // (duplicate events cause an error to be thrown at the shared Dart layer). This test verifies
    // that the onInitialized event is sent exactly once per player.
    //
    // Regression test for https://github.com/flutter/flutter/issues/154602.
    VideoPlayer videoPlayer = createVideoPlayer();
    when(mockExoPlayer.getVideoSize()).thenReturn(new VideoSize(300, 200));

    // Capture the lifecycle events so we can simulate onSurfaceAvailable/Cleanup.
    verify(mockProducer).setCallback(callbackCaptor.capture());
    TextureRegistry.SurfaceProducer.Callback producerLifecycle = callbackCaptor.getValue();

    verify(mockExoPlayer, times(2)).addListener(listenerCaptor.capture());
    for (Player.Listener listener : listenerCaptor.getAllValues()) {
      listener.onPlaybackStateChanged(Player.STATE_READY);
    }
    verify(mockEvents).onInitialized(anyInt(), anyInt(), anyLong(), anyInt());

    // Trigger cleanup/available.
    producerLifecycle.onSurfaceCleanup();
    producerLifecycle.onSurfaceAvailable();

    // It should still only have been called the one time.
    verify(mockEvents).onInitialized(anyInt(), anyInt(), anyLong(), anyInt());

    videoPlayer.dispose();
  }

  @Test
  public void onSurfaceAvailableWithoutCleanupDoesNotRecreate() {
    // Initially create the video player, which creates the initial surface.
    VideoPlayer videoPlayer = createVideoPlayer();
    verify(mockProducer).getSurface();
    verify(mockProducer).handlesCropAndRotation();

    // Capture the lifecycle events so we can simulate onSurfaceAvailable/Cleanup.
    verify(mockProducer).setCallback(callbackCaptor.capture());
    TextureRegistry.SurfaceProducer.Callback producerLifecycle = callbackCaptor.getValue();

    // Calling onSurfaceAvailable does not do anything, since the surface was never cleaned up.
    producerLifecycle.onSurfaceAvailable();
    verifyNoMoreInteractions(mockProducer);

    videoPlayer.dispose();
  }

  @Test
  public void disposeReleasesExoPlayerBeforeTexture() {
    VideoPlayer videoPlayer = createVideoPlayer();

    videoPlayer.dispose();

    // Regression test for https://github.com/flutter/flutter/issues/156158.
    // The player must be destroyed before the surface it is writing to.
    InOrder inOrder = inOrder(mockExoPlayer, mockProducer);
    inOrder.verify(mockExoPlayer).release();
    inOrder.verify(mockProducer).release();
  }
}
