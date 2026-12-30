package io.flutter.plugins.videoplayer;

import android.net.Uri;
import android.os.SystemClock;
import android.util.LruCache;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.common.util.UriUtil;
import androidx.media3.datasource.ByteArrayDataSource;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import androidx.media3.exoplayer.hls.playlist.HlsMediaPlaylist;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CancellationException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.regex.Pattern;

/** Overlap the next HTTP handshake with the tail of a slow VOD segment. */
@UnstableApi
final class HlsSegmentSource implements DataSource {
  private final Factory factory;
  private final Window window;
  private final boolean manifest;
  @Nullable private VodPrefix prefix;
  private final List<TransferListener> listeners = new ArrayList<>();
  private DataSource current;
  private DataSpec request;
  private long length;
  private long remaining;
  @Nullable private SegmentReader reader;
  private long startedMs;
  private boolean checkedNext;
  @Nullable private byte[] copy;

  // Share only completed segments within one playback session. The complete
  // signed URL is the key. Never wait for a partially downloaded cache entry.
  static final class SegmentCache {
    final String scope;
    final CountDownLatch playing = new CountDownLatch(1);
    final CountDownLatch connected = new CountDownLatch(1);
    @Nullable volatile CountDownLatch firstReady;
    volatile long protectUntilMs;
    private static final class Entry {
      final byte[] bytes;
      final long createdMs = SystemClock.elapsedRealtime();
      Entry(byte[] bytes) { this.bytes = bytes; }
    }
    private final LruCache<Uri, Entry> entries = new LruCache<Uri, Entry>(3 * 1024 * 1024) {
      @Override protected int sizeOf(Uri uri, Entry entry) { return entry.bytes.length; }
    };

    SegmentCache(String scope) { this.scope = scope; }

    @Nullable byte[] get(Uri uri) {
      Entry entry = entries.get(uri);
      return entry != null && SystemClock.elapsedRealtime() - entry.createdMs < 30_000
          ? entry.bytes : null;
    }
  }

  private boolean reusable(DataSpec spec) {
    return window.cache != null && wholeGet(spec) && spec.uri.getPath() != null
        && spec.uri.getPath().endsWith(".ts");
  }

  private boolean cacheableResponse() {
    for (Map.Entry<String, List<String>> header : current.getResponseHeaders().entrySet()) {
      if ("Content-Range".equalsIgnoreCase(header.getKey())) return false;
      if ("Cache-Control".equalsIgnoreCase(header.getKey())) {
        for (String value : header.getValue()) {
          if (value.matches("(?i).*(no-store|no-cache|max-age\\s*=\\s*0).*")) return false;
        }
      }
    }
    return true;
  }

  HlsSegmentSource(Factory factory, Window window) {
    this(factory, window, false);
  }

  HlsSegmentSource(Factory factory, Window window, boolean manifest) {
    this.factory = factory;
    this.window = window;
    this.manifest = manifest;
  }

  @Override
  public void addTransferListener(TransferListener listener) {
    listeners.add(listener);
  }

  private DataSource newSource() {
    DataSource source = factory.createDataSource();
    for (TransferListener listener : listeners) source.addTransferListener(listener);
    return source;
  }

  @Override
  public long open(DataSpec spec) throws IOException {
    if (manifest) window.awaitConnection();
    else window.awaitPlayback();
    request = spec;
    Pending ready = window.take(this, spec);
    boolean scopedTs = !manifest && reusable(spec);
    byte[] hit = scopedTs && ready == null ? window.cache.get(spec.uri) : null;
    current = ready != null ? ready.source : hit != null ? new ByteArrayDataSource(hit) : newSource();
    length = ready == null ? current.open(spec) : ready.length;
    if (ready != null && ready.owner == null) {
      if (!manifest && window.startPositionMs > 0) {
        window.handshakeLeadMs = ready.overlapMs;
      }
      // Media3 attaches its bandwidth meter after this opening handshake.
      for (TransferListener listener : listeners) {
        current.addTransferListener(listener);
        listener.onTransferInitializing(current, spec, true);
        listener.onTransferStart(current, spec, true);
      }
    }
    if (manifest) {
      boolean advancing = window.manifestOpened();
      boolean first = window.cache != null && window.cache.firstReady == window.ready;
      prefix = (first || advancing) && window.ready.getCount() != 0
          && wholeGet(spec) && spec.uri.equals(current.getUri())
          ? new VodPrefix(spec.uri, window.startPositionMs) : null;
      return length;
    }
    remaining = length;
    checkedNext = hit != null || !wholeGet(spec);
    if (hit == null) {
      long deferUntilMs = window.yieldFirstRead();
      if (scopedTs && length > 8192) {
        reader = new SegmentReader(current, ready != null && ready.owner != null, deferUntilMs);
      }
      if (scopedTs && length > 0 && length <= 512 * 1024
          && spec.uri.equals(current.getUri()) && cacheableResponse()) {
        copy = new byte[(int) length];
      }
    }
    startedMs = SystemClock.elapsedRealtime();
    return length;
  }

  @Override
  public int read(byte[] bytes, int offset, int count) throws IOException {
    if (manifest) {
      int read = current.read(bytes, offset, prefix != null && window.startPositionMs == 0
          ? Math.min(768, count) : count);
      if (prefix != null && read > 0) {
        Uri target = prefix.read(bytes, offset, read);
        if (target != null) window.openInitial(factory, new DataSpec(target));
        if (prefix.done) prefix = null;
      }
      return read;
    }
    int read = reader == null ? current.read(bytes, offset, count) : reader.read(bytes, offset, count);
    if (read > 0 && remaining > 0) {
      if (copy != null && read <= remaining) {
        System.arraycopy(bytes, offset, copy, (int) (length - remaining), read);
        if (read == remaining) {
          window.cache.entries.put(request.uri, new SegmentCache.Entry(copy));
          copy = null;
        }
      }
      long threshold = Math.min(112 * 1024, length / 2);
      remaining -= read;
      if (reader != null && window.ready.getCount() != 0 && !window.slowStart) {
        long elapsed = SystemClock.elapsedRealtime() - startedMs;
        // Below 1 Mbps for the opening media bytes, excluding the HTTP handshake.
        if (elapsed >= 450 && length - remaining < 125 * elapsed) {
          window.slowStart = true;
          if (window.cache != null && window.cache.firstReady == window.ready) {
            window.cache.protectUntilMs = SystemClock.elapsedRealtime() + 5000;
          }
        }
      }
      // The first segment can cross the midpoint before playback begins.
      // Retry eligibility until the active playlist has been published.
      if (!checkedNext && remaining <= threshold && remaining > 0
          && SystemClock.elapsedRealtime() - startedMs >= 350) {
        checkedNext = window.prepare(this, request);
      }
    }
    return read;
  }

  // Only the current signed request is read. Media3 consumes one block while the next arrives.
  private final class SegmentReader {
    private final DataSource input;
    private final boolean followsSlowSegment;
    private byte[] block = new byte[8192];
    private byte[] spare = new byte[8192];
    private int cursor;
    private int filled;
    private long deferUntilMs;
    private boolean closed;
    @Nullable private Future<Integer> ahead;

    SegmentReader(DataSource input, boolean followsSlowSegment, long deferUntilMs) {
      this.input = input;
      this.followsSlowSegment = followsSlowSegment;
      this.deferUntilMs = deferUntilMs;
    }

    int read(byte[] bytes, int offset, int count) throws IOException {
      if (count == 0) return 0;
      if (cursor == filled) {
        // Keep a warm prefix for a swipe without draining the first player's reserve.
        if (deferUntilMs > 0 && remaining > 0 && length - remaining >= 24 * 1024) {
          Window.waitFor(window.promoted, deferUntilMs - SystemClock.elapsedRealtime());
          deferUntilMs = 0;
        }
        int n = nextBlock();
        if (n <= 0) return n;
        filled = n;
        cursor = 0;
        boolean starting = window.cache != null && window.cache.firstReady == window.ready
            && window.ready.getCount() != 0;
        if (remaining > n && (starting || followsSlowSegment || SystemClock.elapsedRealtime() - startedMs >= 200)) {
          synchronized (window) {
            if ((starting || window.playlist != null) && !window.reader.isShutdown()) {
              ahead = window.reader.submit(this::readSpare);
            }
          }
        }
      }
      int n = Math.min(count, filled - cursor);
      System.arraycopy(block, cursor, bytes, offset, n);
      cursor += n;
      return n;
    }

    private int nextBlock() throws IOException {
      if (ahead == null) return input.read(block, 0, block.length);
      try {
        int n = ahead.get();
        ahead = null;
        byte[] old = block;
        block = spare;
        spare = old;
        return n;
      } catch (InterruptedException cancelled) {
        Thread.currentThread().interrupt();
        throw new InterruptedIOException();
      } catch (ExecutionException failed) {
        if (failed.getCause() instanceof IOException io) throw io;
        throw new IOException(failed.getCause());
      }
    }

    private synchronized int readSpare() throws IOException {
      if (closed) throw new InterruptedIOException();
      return input.read(spare, 0, spare.length);
    }

    void stop() {
      if (ahead != null) ahead.cancel(true);
      // Wait for an interrupted network read to exit before closing its DataSource.
      synchronized (this) {
        closed = true;
      }
    }
  }

  @Override @Nullable public Uri getUri() {
    return current == null ? null : current.getUri();
  }

  @Override public Map<String, List<String>> getResponseHeaders() {
    return current == null ? DataSource.super.getResponseHeaders() : current.getResponseHeaders();
  }

  @Override public void close() throws IOException {
    copy = null;
    if (reader != null) {
      reader.stop();
      reader = null;
    }
    DataSource source = current;
    current = null;
    if (source != null) source.close();
  }

  private static boolean wholeGet(DataSpec spec) {
    return spec.httpMethod == DataSpec.HTTP_METHOD_GET && spec.position == 0 && spec.httpBody == null
        && spec.length == C.LENGTH_UNSET && spec.httpRequestHeaders.isEmpty()
        && "https".equals(spec.uri.getScheme()) && spec.uri.getHost() != null
        && spec.uri.getUserInfo() == null;
  }

  // Start only the handshake while the rest of a simple VOD playlist downloads.
  // Media3 still chooses the actual request. Window.take checks its full signed URI.
  static final class VodPrefix {
    private static final Pattern DURATION = Pattern.compile("[0-9]{1,9}(?:\\.[0-9]{1,6})?");
    private final Uri base;
    private final byte[] line = new byte[4096];
    private int size;
    private long remainingUs;
    private boolean header, vod, expectingUri;
    boolean done;

    VodPrefix(Uri base, long positionMs) {
      this.base = base;
      done = positionMs < 0 || positionMs > Long.MAX_VALUE / 1000;
      remainingUs = positionMs * 1000;
    }

    @Nullable Uri read(byte[] data, int offset, int count) {
      int end = offset + count;
      for (int i = offset; i < end && !done; i++) {
        if (data[i] != '\n') {
          if (size == line.length) done = true;
          else line[size++] = data[i];
          continue;
        }
        String value = new String(line, 0, size, StandardCharsets.UTF_8).trim();
        size = 0;
        if (!header) {
          header = value.equals("#EXTM3U");
          done = !header;
        } else if (expectingUri) {
          expectingUri = false;
          if (value.isEmpty() || value.startsWith("#") || value.contains("{$") || value.contains("\\")) {
            done = true;
          } else if (remainingUs < 0) {
            done = true;
            Uri target = UriUtil.resolveToUri(base.toString(), value);
            return "https".equals(target.getScheme()) && target.getUserInfo() == null
                && base.getAuthority().equals(target.getAuthority()) && target.getPath() != null
                && target.getPath().endsWith(".ts") ? target : null;
          }
        } else if (value.equals("#EXT-X-PLAYLIST-TYPE:VOD")) {
          vod = true;
        } else if (vod && value.startsWith("#EXTINF:")) {
          int comma = value.indexOf(',');
          if (comma <= 8 || !DURATION.matcher(value).region(8, comma).matches()) {
            done = true;
            break;
          }
          long durationUs = new BigDecimal(value.substring(8, comma)).movePointRight(6).longValue();
          done = durationUs == 0;
          remainingUs -= durationUs;
          expectingUri = true;
        } else if (!value.startsWith("#EXT-X-VERSION:") && !value.startsWith("#EXT-X-TARGETDURATION:")
            && !value.equals("#EXT-X-MEDIA-SEQUENCE:0") && !value.equals("#EXT-X-INDEPENDENT-SEGMENTS")) {
          done = true;
        }
      }
      return null;
    }
  }

  @Nullable
  static Uri following(HlsMediaPlaylist playlist, Uri uri) {
    if (!playlist.hasEndTag || playlist.protectionSchemes != null || uri.getAuthority() == null) {
      return null;
    }
    for (int i = 0; i + 1 < playlist.segments.size(); i++) {
      HlsMediaPlaylist.Segment segment = playlist.segments.get(i);
      if (!uri.equals(UriUtil.resolveToUri(playlist.baseUri, segment.url))) continue;
      HlsMediaPlaylist.Segment next = playlist.segments.get(i + 1);
      if (segment.fullSegmentEncryptionKeyUri != null || segment.drmInitData != null
          || next.hasGapTag || next.fullSegmentEncryptionKeyUri != null || next.drmInitData != null
          || next.initializationSegment != null || next.byteRangeLength != C.LENGTH_UNSET) return null;
      Uri target = UriUtil.resolveToUri(playlist.baseUri, next.url);
      return "https".equals(target.getScheme()) && uri.getAuthority().equals(target.getAuthority())
          && target.getPath() != null && target.getPath().endsWith(".ts") ? target : null;
    }
    return null;
  }

  private static final class Pending {
    @Nullable final HlsSegmentSource owner;
    final DataSpec spec;
    final DataSource source;
    final Future<Long> opened;
    long startedMs;
    long connectedMs;
    long overlapMs;
    long length;

    Pending(@Nullable HlsSegmentSource owner, DataSource source, DataSpec spec, ExecutorService executor) {
      this.owner = owner;
      this.spec = spec;
      this.source = source;
      opened = executor.submit(() -> {
        startedMs = SystemClock.elapsedRealtime();
        long result = source.open(spec);
        connectedMs = SystemClock.elapsedRealtime();
        return result;
      });
    }
  }

  // One slot per player. Only Media3 reads the body, with its normal bandwidth accounting.
  static final class Window {
    volatile boolean slowStart;
    final CountDownLatch ready = new CountDownLatch(1);
    final CountDownLatch selected = new CountDownLatch(1);
    private final CountDownLatch promoted = new CountDownLatch(1);
    @Nullable volatile CountDownLatch foreground;
    @Nullable SegmentCache cache;
    boolean distant;
    long startPositionMs;
    volatile long handshakeLeadMs;
    volatile boolean playlistsOnly;
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final ExecutorService reader = Executors.newSingleThreadExecutor();
    @Nullable private HlsMediaPlaylist playlist;
    @Nullable private Pending pending;
    private long playingSinceMs;
    private boolean openedFirst;
    private volatile boolean readMaster;

    void awaitConnection() throws InterruptedIOException {
      // Let the near playlist overlap the foreground's HTTP handshakes.
      // The distant slot can wait longer for a reusable TLS connection.
      if (foreground != null && cache != null) waitFor(cache.connected, distant ? 420 : 150);
    }

    // A swipe during a deferred variant can start the TS handshake from its prefix.
    boolean manifestOpened() throws InterruptedIOException {
      if (cache == null) return false;
      cache.connected.countDown();
      boolean variant = readMaster;
      readMaster = true;
      CountDownLatch first = cache.firstReady;
      // Defer only the distant variant body. Both playlist requests can connect early.
      CountDownLatch next = foreground;
      if (variant && distant && first != null && next != null) {
        waitFor(first, 1500);
        long leftMs = cache.protectUntilMs - SystemClock.elapsedRealtime();
        if (leftMs > 0 && cache.firstReady == first) {
          waitFor(next, leftMs);
          return !playlistsOnly && next.getCount() == 0;
        }
      }
      return false;
    }

    private static void waitFor(CountDownLatch signal, long millis) throws InterruptedIOException {
      if (millis <= 0) return;
      try {
        signal.await(millis, TimeUnit.MILLISECONDS);
      } catch (InterruptedException cancelled) {
        Thread.currentThread().interrupt();
        throw new InterruptedIOException();
      }
    }

    synchronized void openInitial(Factory factory, DataSpec spec) {
      if (!wholeGet(spec) || pending != null || executor.isShutdown() || openedFirst) return;
      if (spec.flags == 0) {
        openedFirst = true;
        if (cache != null && cache.get(spec.uri) != null) return;
      } else if (cache != null) {
        cache.protectUntilMs = 0;
        cache.firstReady = ready;
      }
      pending = new Pending(null, factory.createDataSource(), spec, executor);
    }

    // During detail browsing Media3 can resolve both playlists for the third
    // slot, but it must not open a media segment until the viewer starts.
    void awaitPlayback() throws InterruptedIOException {
      if (!playlistsOnly || cache == null) return;
      try {
        if (!cache.playing.await(30, TimeUnit.SECONDS) || executor.isShutdown()) {
          throw new InterruptedIOException();
        }
      } catch (InterruptedException cancelled) {
        Thread.currentThread().interrupt();
        throw new InterruptedIOException();
      }
      playlistsOnly = false;
    }

    // Allow both playlists and their connections through, but give the visible
    // episode the first media bytes. A slow or abandoned start cannot block a swipe.
    long yieldFirstRead() throws InterruptedIOException {
      CountDownLatch first = foreground;
      if (first == null) return 0;
      try {
        waitFor(first, distant ? 2500 : 1200);
        return !distant && cache != null && cache.firstReady == first && promoted.getCount() != 0
            ? cache.protectUntilMs : 0;
      } finally {
        foreground = null;
      }
    }

    void promote() {
      promoted.countDown();
      if (cache != null) cache.connected.countDown();
      if (distant && cache != null && cache.firstReady != null) cache.firstReady.countDown();
      if (playlistsOnly && cache != null) cache.playing.countDown();
      CountDownLatch first = foreground;
      if (first != null) first.countDown();
    }

    synchronized void update(@Nullable HlsMediaPlaylist value) {
      if (playlist == value) return;
      discard();
      playingSinceMs = SystemClock.elapsedRealtime();
      playlist = value;
    }

    boolean prepare(HlsSegmentSource owner, DataSpec spec) {
      HlsMediaPlaylist active;
      synchronized (this) {
        // Don't start another transfer during a burst of swipes.
        if (playlist == null || SystemClock.elapsedRealtime() - playingSinceMs < 160) return false;
        if (pending != null || executor.isShutdown() || !wholeGet(spec)) return true;
        active = playlist;
      }
      Uri next = following(active, spec.uri);
      if (next != null && cache != null && cache.get(next) != null) return true;
      synchronized (this) {
        if (next != null && playlist == active && pending == null && !executor.isShutdown()) {
          pending = new Pending(owner, owner.newSource(), spec.withUri(next), executor);
        }
      }
      return true;
    }

    @Nullable
    Pending take(HlsSegmentSource owner, DataSpec spec) throws InterruptedIOException {
      Pending candidate;
      synchronized (this) {
        candidate = pending;
        if (candidate == null || (candidate.owner != null && candidate.owner != owner)) return null;
        if (!wholeGet(spec) || !candidate.spec.uri.equals(spec.uri)
            || candidate.spec.flags != spec.flags) {
          discard();
          return null;
        }
      }
      try {
        long requestedMs = SystemClock.elapsedRealtime();
        candidate.length = candidate.owner == null
            ? candidate.opened.get() : candidate.opened.get(800, TimeUnit.MILLISECONDS);
        candidate.overlapMs = Math.max(0, Math.min(requestedMs, candidate.connectedMs) - candidate.startedMs);
        synchronized (this) {
          if (candidate != pending) return null;
          pending = null;
          return candidate;
        }
      } catch (InterruptedException interrupted) {
        synchronized (this) {
          if (candidate == pending) discard();
        }
        Thread.currentThread().interrupt();
        throw new InterruptedIOException();
      } catch (CancellationException | ExecutionException | TimeoutException ignored) {
        // A speculative failure never replaces Media3's normal request and retry policy.
      }
      synchronized (this) {
        if (candidate == pending) discard();
      }
      return null;
    }

    synchronized void discard() {
      Pending old = pending;
      pending = null;
      if (old != null) {
        old.opened.cancel(false);
        // Closing an HTTP stream can block. Serialize it behind open, off the UI thread.
        executor.execute(() -> {
          try {
            old.source.close();
          } catch (IOException ignored) {
            // This source was never handed to the player.
          }
        });
      }
    }

    synchronized void release() {
      promoted.countDown();
      ready.countDown();
      selected.countDown();
      playlist = null;
      discard();
      reader.shutdown();
      executor.shutdown();
    }
  }
}
