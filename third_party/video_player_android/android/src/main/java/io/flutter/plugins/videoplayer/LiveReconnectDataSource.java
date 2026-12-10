// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
// VesperTV patch: lets a dropped live connection end cleanly so the next copy
// of the channel (queued by VideoPlayer.queueLiveCopy) takes over.
//
// When a provider closed a live MPEG-TS connection (or a read failed), the
// player used to restart in place: the decoder reset and the buffered video
// (up to 90 s) was thrown away, so the viewer saw a blip and a jump to "now"
// (owner, 2026-11-01: other apps hide these drops). Splicing the new
// connection's bytes into the old stream was tried first (+557) and froze the
// picture with looping audio after a Tuliprox restart: the new connection's
// timestamps don't continue the old ones. A playlist item boundary handles
// that jump, so a server closing the stream ends the item and the reopen of
// the next copy is retried a few times (the provider may be restarting).
// Read errors stay with ExoPlayer's own retry.
//
// Only for the main player's live streams (StreamStats.allowReconnect, not
// onDemand, not finite).
package io.flutter.plugins.videoplayer;

import android.net.Uri;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.media3.common.C;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.TransferListener;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.List;
import java.util.Map;

@OptIn(markerClass = UnstableApi.class)
final class LiveReconnectDataSource implements DataSource {
  private static final String TAG = "VesperReconnect";
  /** Waits before each open attempt of a reconnect copy. */
  private static final long[] ATTEMPT_DELAYS_MS = {0, 500, 1000, 2000, 3000, 3000};

  private final DataSource upstream;
  private final StreamStats stats;
  private boolean unknownLength;
  private long bytesSinceOpen;
  /** A live retry's resent part is dropped (TsResend): the extractor never gets it twice. */
  private final TsResend resend = new TsResend();
  private byte[] pending = new byte[0];
  private int pendingOff;
  private int pendingLen;
  @Nullable private Uri openedUri;
  /** The address whose connection a read lost: its next open is ExoPlayer's retry. */
  @Nullable private Uri cutUri;

  LiveReconnectDataSource(@NonNull DataSource upstream, @NonNull StreamStats stats) {
    this.upstream = upstream;
    this.stats = stats;
  }

  private boolean live() {
    return stats.allowReconnect && !stats.onDemand && !stats.finite;
  }

  @Override
  public void addTransferListener(@NonNull TransferListener transferListener) {
    upstream.addTransferListener(transferListener);
  }

  @Override
  public long open(@NonNull DataSpec dataSpec) throws IOException {
    bytesSinceOpen = 0;
    pendingOff = 0;
    pendingLen = 0;
    // A load retry can reopen at the byte position it had reached. A live server ignores the Range and sends "now"
    // (HTTP 200), and DefaultHttpDataSource then reads and discards that many
    // bytes to honour the position: everything received since the channel
    // started, hundreds of MB after a while, so the picture froze (+559
    // connection cut test). Ask for the stream from its start ("now") instead.
    boolean liveRetry = unknownLength && live() && dataSpec.position > 0;
    if (liveRetry) {
      note("reconnecting live stream (no skip of " + dataSpec.position / 1024 + " KB)");
      dataSpec = dataSpec.buildUpon().setPosition(0).setLength(C.LENGTH_UNSET).build();
    }
    // The first connection fails normally (dead channel = error screen at once);
    // a reconnect (this stream already delivered data) gets a few tries.
    boolean retry = live() && stats.bytes.get() > 0 && dataSpec.position == 0;
    IOException last = null;
    int attempts = retry ? ATTEMPT_DELAYS_MS.length : 1;
    for (int i = 0; i < attempts; i++) {
      if (ATTEMPT_DELAYS_MS[i] > 0 && i > 0) {
        try {
          Thread.sleep(ATTEMPT_DELAYS_MS[i]);
        } catch (InterruptedException e) {
          Thread.currentThread().interrupt();
          throw new InterruptedIOException();
        }
      }
      try {
        long length = upstream.open(dataSpec);
        unknownLength = liveRetry || (length == C.LENGTH_UNSET && dataSpec.position == 0);
        if (retry && i > 0) note("reopened on attempt " + (i + 1));
        // The same stream from "now" into the same extractor: the provider's server may start
        // it seconds back (its buffer), seconds the player already has. A live MPEG-TS that
        // lost its connection is reopened from position 0 (ProgressiveMediaPeriod's deferred
        // retry), so the lost read marks it, not the position.
        if (liveRetry || dataSpec.uri.equals(cutUri)) resend.reopened();
        openedUri = dataSpec.uri;
        cutUri = null;
        return liveRetry ? C.LENGTH_UNSET : length;
      } catch (IOException e) {
        last = e;
        try {
          upstream.close();
        } catch (IOException ignored) {
          // Nothing open.
        }
        if (e instanceof InterruptedIOException) throw e;
        if (e instanceof HttpDataSource.InvalidResponseCodeException) {
          int code = ((HttpDataSource.InvalidResponseCodeException) e).responseCode;
          if (code == 404 || code == 410) break;
        }
      }
    }
    if (retry) note("reopen failed: " + reasonOf(last));
    throw last;
  }

  @Override
  public int read(@NonNull byte[] buffer, int offset, int length) throws IOException {
    if (length == 0) return 0;
    if (pendingOff < pendingLen) return takePending(buffer, offset, length);
    while (true) {
      int n = readUpstream(buffer, offset, length);
      if (n == C.RESULT_END_OF_INPUT || !unknownLength || !live()) return n;
      if (resend.filter(buffer, offset, n)) return n;
      int k = resend.outLen();
      if (k == 0) continue; // All of it resent: read on.
      if (pending.length < k) pending = new byte[k];
      System.arraycopy(resend.out(), 0, pending, 0, k);
      pendingOff = 0;
      pendingLen = k;
      return takePending(buffer, offset, length);
    }
  }

  private int takePending(byte[] buffer, int offset, int length) {
    int k = Math.min(length, pendingLen - pendingOff);
    System.arraycopy(pending, pendingOff, buffer, offset, k);
    pendingOff += k;
    return k;
  }

  private int readUpstream(@NonNull byte[] buffer, int offset, int length) throws IOException {
    int n;
    try {
      n = upstream.read(buffer, offset, length);
    } catch (IOException e) {
      // Left to ExoPlayer's own load retry (it reopens once the buffer runs low
      // and carries on in the same player: see open()).
      // Ending the copy here instead (+558) froze 2.5 s on a cut connection.
      if (unknownLength && live() && !(e instanceof InterruptedIOException)) {
        note("connection lost (" + reasonOf(e) + ") after " + bytesSinceOpen / 1024
            + " KB, player retries");
        cutUri = openedUri;
      }
      throw e;
    }
    if (n == C.RESULT_END_OF_INPUT) {
      if (unknownLength && live()) {
        note("server closed after " + bytesSinceOpen / 1024 + " KB");
      }
      return n;
    }
    bytesSinceOpen += n;
    return n;
  }

  private void note(@NonNull String what) {
    Log.w(TAG, what);
    stats.lastReconnect = what;
  }

  @NonNull
  private static String reasonOf(@Nullable IOException e) {
    if (e == null) return "?";
    if (e instanceof HttpDataSource.InvalidResponseCodeException) {
      return "HTTP " + ((HttpDataSource.InvalidResponseCodeException) e).responseCode;
    }
    Throwable cause = e.getCause() != null ? e.getCause() : e;
    return cause.getClass().getSimpleName();
  }

  @Nullable
  @Override
  public Uri getUri() {
    return upstream.getUri();
  }

  @NonNull
  @Override
  public Map<String, List<String>> getResponseHeaders() {
    return upstream.getResponseHeaders();
  }

  @Override
  public void close() throws IOException {
    upstream.close();
  }
}
