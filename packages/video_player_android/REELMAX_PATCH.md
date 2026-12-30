# Reel Max Android playback

Vendored from video_player_android 2.9.5. Keep the upstream LICENSE and tests.
Both texture and platform-view player factories use ReelMaxLoadControl.

The app prepares adjacent episodes. Pausing ExoPlayer does not release its sample
buffers. On the reported emulator, concurrent buffering exhausted the 192 MiB
Java heap and caused a fatal OutOfMemoryError on ExoPlayer:Playback.

Use an 8 MiB sample-buffer target per player, prioritize size over time, buffer
4.5–12 seconds on the network or 2–8 seconds locally, and retain no back
buffer. A segment can overshoot the target. Keep the Dart controller cache
bounded as well.

API reference: https://developer.android.com/reference/androidx/media3/exoplayer/DefaultLoadControl.Builder

## HLS episode transitions

Scoped, header-free HLS playback uses Media3's OkHttp data source and a shared
connection pool. The engine warms the client off the UI thread without sending
a request. Auto starts open the authorized HTTPS manifest during player setup.
For a plain VOD playlist, a complete same-origin TS URL in the first read
(up to 768 bytes) can start a single HTTP open while the playlist finishes.
Media3 parses the full playlist and chooses the actual segment. Only a matching
whole GET with identical flags and signed URL can take that connection.
Unknown tags, keys, byte ranges and incomplete prefixes skip this optimization.
Never persist the manifests or signed URLs.

The next player waits up to 150 ms for a reusable connection so its playlist
can arrive during the foreground handshake. The distant player waits up to
420 ms. It can open its variant playlist but yields the body until the first
player is ready or 1.5 seconds elapse.

The Android texture player consumes the local `X-ReelMax-Preload` and
`X-ReelMax-Cache-Scope` options before sending HTTP requests. In Auto, a cold
foreground start targets 750 ms of samples. If the opening TS download runs
below 1 Mbps over at least 450 ms, this rises to 950 ms to cover early
starvation. A paused preload still needs 450 ms. Manual starts retain Media3's
configured 1.55 seconds. Neighbours can fetch playlists and open connections
while the visible player prepares. The next episode yields its first media
read to the foreground until it is ready or 1.2 seconds elapse. The second
forward slot waits up to 2.5 seconds for the next episode to be selected.
When prepared they park until selected or allowed to refill.

A slow foreground start opens one 5-second window for that session. During
this window the next player keeps roughly 24 KiB of its opening TS warm,
then yields at a block boundary. Selecting it resumes the same transfer.
The distant player also defers its variant body until the next episode is
selected or the window expires. On selection it can use the same validated
playlist prefix to overlap the segment handshake. Playlist-only mode never
starts a speculative media request. The two waits share a deadline.

For an explicitly free first episode, the Android detail route checks the
live episode list and prepares the first player paused. Only consecutive
free episodes can use the other slots. Option 1 prepares the next episode,
option 2 gives a second forward slot lower priority in the player, and
option 3 holds the third episode at the playlist stage in detail. Selection
or playback releases the media gate. The player takes ownership on tap.
Unused reservations expire after 30 seconds. Access checks and signed URLs
still apply to every episode.

Within one player route and account, an in-memory 3 MiB LRU stores complete
HTTPS TS responses up to 512 KiB each for at most 30 seconds. Lookups use
the full signed URL. Range requests, redirected responses, custom headers,
and partial downloads cannot populate it. It never stores playlists or keys.

On slow HLS reads, HlsSegmentSource can open one following segment while
Media3 finishes reading the current one. This applies to full HTTPS requests
for clear same-origin TS segments from a completed playlist without custom
headers. Media3 still chooses the segment and reads its bytes. A different
request, pause, seek or disposal discards the unused connection. Failed
opens fall back to the ordinary loader. Socket buffering may transfer some
unused bytes before a switch.

Scoped whole TS requests larger than 8 KiB use two 8 KiB buffers. The
foreground loader can read one block ahead from the first block of a cold
start, while Media3 parses the current block. During playback, read-ahead
starts after 200 ms or immediately for a segment preopened during a slow
transfer. Paused neighbours keep synchronous reads.
Closing cancels an outstanding read before closing its source.
Only bytes consumed by Media3 count toward a complete cache entry.

For a texture starting at a saved position, Media3 can render the target
frame before READY. Once the position and video metadata are valid, report
BUFFERING and initialize the texture once so Flutter can show that frame.
Keep the transfer active. Parking it at initialization can trigger the
shorter recovery threshold below.

For a slow foreground Auto HLS resume, the first play request can start
with 1.15 seconds of playable media until the first READY. On Pixel 4 at
800 Kbps the 950 ms cold-start reserve added a stall over 60 seconds.
Manual quality, neighbour preloads, later seeks and rebuffering keep their
existing thresholds.

Returning to a parked HLS episode that was buffering at a nonzero position
can resume at 320 ms of playable media. This handles Media3 clearing its
rebuffering flag on pause. A seek, readiness or idle state clears the hint.
If a previously playing episode has less than 450 ms left in its buffer,
its loader passes up to 16 KiB more to the extractor before yielding. This
also covers READY players that do not yet have a new frame for a quick return.

Ordinary HLS recovery targets 1.2 seconds of playable media. A repeat stall
within 5 seconds of recovery targets 1.4 seconds. Both thresholds fall to
500 ms after 780 ms of waiting to leave time for decoding and rendering.
After a 2-second stall both cases target 450 ms. Insufficient media can
still delay the first frame beyond a second.

## Video output on x86 Android

On MuMu (Android 12, x86_64), the Flutter ImageReader path stalled with over
6 seconds of buffered media and 192 frames queued in MediaCodec. For x86 and
x86_64 devices on API 29+, use a Flutter SurfaceTextureEntry for video. The
player owns its Surface and releases it after ExoPlayer, before the entry.
Other devices keep the engine's default SurfaceProducer and lifecycle callbacks.

Switching the texture alone reduced dropped frames but did not prevent stalls
when both previews selected high-bitrate tracks. On the same x86 path, limit
adaptive video selection to 1.9 Mbps. The tested HLS tracks expose bitrates
but report unknown dimensions, so a resolution limit alone still selected
1080p. The limit allows the current 360p and 480p variants in Auto. Manual
selection can use higher supported tracks.

## Episode quality

The texture player exposes supported HLS variants on the per-player
`reelmax/video_quality/<id>` channel. ReelMaxTrackSelector changes the track
for upcoming chunks and keeps the current queue. Returning to Auto releases
the manual choice. Only an unused preload at position zero may be prepared
again after a change, so its first segment can match the viewer's choice.

For a newly created player, HttpVideoAsset removes the local
`X-ReelMax-Initial-Quality` option before building any HTTP request.
The selector matches the shorter video dimension or a signed playlist name
before buffering. A missing quality falls back to Auto for that episode.

## Frame recovery on x86 Android

On that same x86 path, the audio clock can advance while the decoder stops
rendering video. While playing, sample the video output count every 500 ms.
If the clock advances by 3 seconds without a new frame, seek back to the last
sample with new video once. Pausing, buffering or seeking resets the baseline.

When upgrading, check both looping home previews together for at least two
minutes, including a loop boundary. Compare dropped frames and decoder queue
depth, then background and resume the app and check both previews again.

This Android native change requires a new build/run; hot reload is insufficient.
Do not patch the global Pub cache. Reapply and verify this policy when upgrading
the vendored dependency.
