// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
// VesperTV patch: Subtitle sync (the player's Subtitle sync button; MethodChannel
// "vespertv/subtitles" setSubtitleDelay, the value remembered per title on the Dart side, Discord
// suggestion 2026-12-05). The stock TextRenderer (a final class) is wrapped and sees every playback
// position minus the delay, so a positive delay shows each cue later and a negative one earlier.
// The audio delay (AudioDelay) moves the clock the picture and these positions follow, so the two
// add up. One value for every player (only the one showing subtitles notices), read on each
// render, so a change applies while playing:
//  * earlier (the renderer's position jumps ahead): it catches up in the same render; cues that
//    fall inside the jump are skipped (they are in the past now). Cues ahead must be read already:
//    files are buffered far ahead, a live stream only as far as it has buffered (live closed
//    captions: best effort near the live edge).
//  * later (the position jumps back): a cue on screen that now starts after the position comes off
//    (the renderer keeps it and shows it again when the position gets there); cues already over
//    are not shown again. CEA-608/708 captions keep what is on screen (their decoder has no times
//    to show it again).
// Not a TextRenderer for ExoPlayer any more: RendererHolder's two `instanceof TextRenderer` checks
// (a clipped stream's end, server-side ad transitions) don't apply to the app's single streams.
package io.flutter.plugins.videoplayer;

import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.annotation.VisibleForTesting;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.text.CueGroup;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.ExoPlaybackException;
import androidx.media3.exoplayer.ForwardingRenderer;
import androidx.media3.exoplayer.Renderer;
import androidx.media3.exoplayer.RendererConfiguration;
import androidx.media3.exoplayer.source.MediaSource;
import androidx.media3.exoplayer.source.SampleStream;
import androidx.media3.exoplayer.text.TextOutput;
import androidx.media3.exoplayer.text.TextRenderer;
import com.google.common.collect.ImmutableList;

@OptIn(markerClass = UnstableApi.class)
public final class SubtitleDelay extends ForwardingRenderer {
  /** Limits of the setting (10 s either way), also enforced on the Dart side. */
  public static final int MAX_MS = 10_000;

  private static volatile long delayUs = 0;

  public static void setDelayMs(int ms) {
    delayUs = Math.max(-MAX_MS, Math.min(MAX_MS, ms)) * 1000L;
  }

  public static long getDelayUs() {
    return delayUs;
  }

  /**
   * The players' text renderer: the stock one ({@code DefaultRenderersFactory.buildTextRenderers}
   * adds just that), its cues handed to {@code output} on {@code outputLooper} as the renderer
   * does itself.
   */
  @NonNull
  public static Renderer create(@NonNull TextOutput output, @Nullable Looper outputLooper) {
    Shown shown = new Shown(output, outputLooper);
    return new SubtitleDelay(new TextRenderer(shown, /* outputLooper= */ null), shown);
  }

  private final Shown shown;

  /** The delay the renderer's positions are shifted by now (playback thread). */
  private long appliedUs;

  /** Renderer time minus period time (the cue groups' times are period times). */
  private long streamOffsetUs;

  /** Cues that carry their own times: every format but CEA-608/708 closed captions. */
  private boolean timedCues;

  @VisibleForTesting
  SubtitleDelay(@NonNull Renderer renderer, @NonNull Shown shown) {
    super(renderer);
    this.shown = shown;
  }

  private long shift(long positionUs) {
    return positionUs == C.TIME_UNSET || positionUs == C.TIME_END_OF_SOURCE
        ? positionUs
        : positionUs - appliedUs;
  }

  private void noteStream(Format[] formats, long offsetUs) {
    streamOffsetUs = offsetUs;
    timedCues =
        formats.length > 0 && MimeTypes.APPLICATION_MEDIA3_CUES.equals(formats[0].sampleMimeType);
  }

  // The start position doubles as the position BaseRenderer.enable resets to: shifted too. The
  // stream's offset is not a position.
  @Override
  public void enable(
      @NonNull RendererConfiguration configuration,
      @NonNull Format[] formats,
      @NonNull SampleStream stream,
      long positionUs,
      boolean joining,
      boolean mayRenderStartOfStream,
      long startPositionUs,
      long offsetUs,
      @NonNull MediaSource.MediaPeriodId mediaPeriodId)
      throws ExoPlaybackException {
    appliedUs = delayUs;
    noteStream(formats, offsetUs);
    super.enable(
        configuration,
        formats,
        stream,
        shift(positionUs),
        joining,
        mayRenderStartOfStream,
        shift(startPositionUs),
        offsetUs,
        mediaPeriodId);
  }

  @Override
  public void replaceStream(
      @NonNull Format[] formats,
      @NonNull SampleStream stream,
      long startPositionUs,
      long offsetUs,
      @NonNull MediaSource.MediaPeriodId mediaPeriodId)
      throws ExoPlaybackException {
    noteStream(formats, offsetUs);
    super.replaceStream(formats, stream, startPositionUs, offsetUs, mediaPeriodId);
  }

  /** A seek: everything starts again at the delay of the moment. */
  @Override
  public void resetPosition(long positionUs, boolean sampleStreamIsResetToKeyFrame)
      throws ExoPlaybackException {
    appliedUs = delayUs;
    super.resetPosition(shift(positionUs), sampleStreamIsResetToKeyFrame);
  }

  @Override
  public void render(long positionUs, long elapsedRealtimeUs) throws ExoPlaybackException {
    long now = delayUs;
    if (now != appliedUs) {
      boolean later = now > appliedUs;
      appliedUs = now;
      if (later && timedCues) shown.clearIfAfter(shift(positionUs) - streamOffsetUs);
    }
    super.render(shift(positionUs), elapsedRealtimeUs);
  }

  @Override
  public long getDurationToProgressUs(long positionUs, long elapsedRealtimeUs) {
    return super.getDurationToProgressUs(shift(positionUs), elapsedRealtimeUs);
  }

  /**
   * Hands the renderer's cues to the player's output on the player's application thread, as
   * TextRenderer does with its own looper, and remembers what is on screen (playback thread).
   */
  @VisibleForTesting
  static final class Shown implements TextOutput {
    private final TextOutput output;
    @Nullable private final Handler handler;

    /** Cues on screen, and the period time they have been there since. */
    private boolean visible;

    private long sinceUs = C.TIME_UNSET;

    Shown(@NonNull TextOutput output, @Nullable Looper looper) {
      this.output = output;
      handler = looper == null ? null : new Handler(looper);
    }

    @Override
    public void onCues(@NonNull CueGroup cueGroup) {
      visible = !cueGroup.cues.isEmpty();
      sinceUs = cueGroup.presentationTimeUs;
      deliver(cueGroup);
    }

    /**
     * The delay moved the position back to {@code periodPositionUs}: cues shown since a later time
     * come off until the renderer gets there again.
     */
    void clearIfAfter(long periodPositionUs) {
      if (!visible || sinceUs == C.TIME_UNSET || sinceUs <= periodPositionUs) return;
      visible = false;
      deliver(new CueGroup(ImmutableList.of(), periodPositionUs));
    }

    private void deliver(CueGroup cueGroup) {
      if (handler == null) {
        send(cueGroup);
      } else {
        handler.post(() -> send(cueGroup));
      }
    }

    // TextRenderer calls both: the player's listeners get the list form too.
    @SuppressWarnings("deprecation")
    private void send(CueGroup cueGroup) {
      output.onCues(cueGroup.cues);
      output.onCues(cueGroup);
    }
  }
}
