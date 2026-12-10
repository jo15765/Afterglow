// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.text.Cue;
import androidx.media3.common.text.CueGroup;
import androidx.media3.common.util.Clock;
import androidx.media3.exoplayer.ExoPlaybackException;
import androidx.media3.exoplayer.Renderer;
import androidx.media3.exoplayer.RendererConfiguration;
import androidx.media3.exoplayer.analytics.PlayerId;
import androidx.media3.exoplayer.drm.DrmSessionEventListener;
import androidx.media3.exoplayer.drm.DrmSessionManager;
import androidx.media3.exoplayer.source.MediaSource;
import androidx.media3.exoplayer.source.SampleStream;
import androidx.media3.exoplayer.upstream.DefaultAllocator;
import androidx.media3.extractor.text.CueEncoder;
import androidx.media3.test.utils.FakeSampleStream;
import androidx.media3.test.utils.FakeSampleStream.FakeSampleStreamItem;
import com.google.common.collect.ImmutableList;
import java.util.ArrayList;
import java.util.List;
import org.junit.After;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

/** Subtitle sync: the stock text renderer behind SubtitleDelay, fed timed cues like an MKV's. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 30)
public class SubtitleDelayTest {
  /** Renderer time = period time + this (ExoPlayer starts its renderers 10^12 us in). */
  private static final long OFFSET = 1_000_000_000_000L;

  private static final Format CUES =
      new Format.Builder().setSampleMimeType(MimeTypes.APPLICATION_MEDIA3_CUES).build();

  private final List<CueGroup> output = new ArrayList<>();

  @After
  public void noDelay() {
    SubtitleDelay.setDelayMs(0);
  }

  private static long us(double seconds) {
    return Math.round(seconds * 1_000_000);
  }

  /** A one-second cue, as subtitles parsed while extracting arrive. */
  private static FakeSampleStreamItem cue(double startS, String text) {
    byte[] data =
        new CueEncoder()
            .encode(ImmutableList.of(new Cue.Builder().setText(text).build()), us(1));
    return FakeSampleStreamItem.sample(us(startS), C.BUFFER_FLAG_KEY_FRAME, data);
  }

  /** A started text renderer over A (1 to 2 s) and B (3 to 4 s). */
  private Renderer playing() throws ExoPlaybackException {
    FakeSampleStream stream =
        new FakeSampleStream(
            new DefaultAllocator(/* trimOnReset= */ true, /* individualAllocationSize= */ 1024),
            /* mediaSourceEventDispatcher= */ null,
            DrmSessionManager.DRM_UNSUPPORTED,
            new DrmSessionEventListener.EventDispatcher(),
            CUES,
            ImmutableList.of(cue(1, "A"), cue(3, "B"), FakeSampleStreamItem.END_OF_STREAM_ITEM));
    stream.writeData(/* startPositionUs= */ 0);
    Renderer renderer = SubtitleDelay.create(output::add, /* outputLooper= */ null);
    renderer.init(/* index= */ 0, PlayerId.UNSET, Clock.DEFAULT);
    renderer.enable(
        RendererConfiguration.DEFAULT,
        new Format[] {CUES},
        stream,
        /* positionUs= */ OFFSET,
        /* joining= */ false,
        /* mayRenderStartOfStream= */ true,
        /* startPositionUs= */ OFFSET,
        /* offsetUs= */ OFFSET,
        new MediaSource.MediaPeriodId(new Object()));
    renderer.start();
    return renderer;
  }

  /** What is on screen after the player renders at [seconds] (one sample is read per call). */
  private String at(Renderer renderer, double seconds) throws ExoPlaybackException {
    for (int i = 0; i < 4; i++) renderer.render(OFFSET + us(seconds), 0);
    return shown();
  }

  private String shown() {
    if (output.isEmpty()) return "";
    StringBuilder text = new StringBuilder();
    for (Cue cue : output.get(output.size() - 1).cues) text.append(cue.text);
    return text.toString();
  }

  @Test
  public void cuesShowOnTimeWithoutADelay() throws Exception {
    Renderer renderer = playing();
    assertEquals("", at(renderer, 0.5));
    assertEquals("A", at(renderer, 1.5));
    assertEquals("", at(renderer, 2.5));
    assertEquals("B", at(renderer, 3.5));
  }

  @Test
  public void aPositiveDelayShowsThemLater() throws Exception {
    SubtitleDelay.setDelayMs(1000);
    Renderer renderer = playing();
    assertEquals("", at(renderer, 1.5));
    assertEquals("A", at(renderer, 2.5));
    assertEquals("", at(renderer, 3.5));
    assertEquals("B", at(renderer, 4.5));
  }

  @Test
  public void aNegativeDelayShowsThemEarlier() throws Exception {
    SubtitleDelay.setDelayMs(-1000);
    Renderer renderer = playing();
    assertEquals("A", at(renderer, 0.5));
    assertEquals("", at(renderer, 1.5));
    assertEquals("B", at(renderer, 2.5));
  }

  @Test
  public void laterWhilePlayingTakesOffACueThatHasNotStartedYet() throws Exception {
    Renderer renderer = playing();
    assertEquals("A", at(renderer, 1.5));
    SubtitleDelay.setDelayMs(1000);
    assertEquals("A starts at 1 s, the renderer is at 0.6 s now", "", at(renderer, 1.6));
    assertEquals("back when the renderer gets there", "A", at(renderer, 2.1));
    assertEquals("", at(renderer, 3.1));
    assertEquals("B", at(renderer, 4.1));
  }

  @Test
  public void laterWhilePlayingKeepsACueThatStillShows() throws Exception {
    Renderer renderer = playing();
    assertEquals("A", at(renderer, 1.5));
    int updates = output.size();
    SubtitleDelay.setDelayMs(200);
    assertEquals("A", at(renderer, 1.6));
    assertEquals("not taken off and put back", updates, output.size());
    assertEquals("A", at(renderer, 2.1));
    assertEquals("A ends at 2 s, at 2.3 s with the delay", "", at(renderer, 2.3));
  }

  @Test
  public void earlierWhilePlayingCatchesUpAtOnce() throws Exception {
    Renderer renderer = playing();
    assertEquals("A", at(renderer, 1.5));
    SubtitleDelay.setDelayMs(-2000);
    renderer.render(OFFSET + us(1.6), 0);
    assertEquals("one render: the renderer is at 3.6 s", "B", shown());
  }

  @Test
  public void closedCaptionsKeepTheirTextWhenTheDelayGrows() throws Exception {
    for (String mime : new String[] {MimeTypes.APPLICATION_CEA608, MimeTypes.APPLICATION_MEDIA3_CUES}) {
      output.clear();
      SubtitleDelay.setDelayMs(0);
      SubtitleDelay.Shown shown = new SubtitleDelay.Shown(output::add, /* looper= */ null);
      SubtitleDelay renderer = new SubtitleDelay(mock(Renderer.class), shown);
      Format format = new Format.Builder().setSampleMimeType(mime).build();
      renderer.enable(
          RendererConfiguration.DEFAULT,
          new Format[] {format},
          mock(SampleStream.class),
          OFFSET + us(10),
          false,
          true,
          OFFSET,
          OFFSET,
          new MediaSource.MediaPeriodId(new Object()));
      shown.onCues(new CueGroup(ImmutableList.of(new Cue.Builder().setText("CC").build()), us(9.5)));
      SubtitleDelay.setDelayMs(1000);
      renderer.render(OFFSET + us(10), 0);
      assertEquals(mime, MimeTypes.APPLICATION_CEA608.equals(mime) ? "CC" : "", shown());
    }
  }

  @Test
  public void everyPositionTheRendererSeesIsShifted() throws Exception {
    Renderer inner = mock(Renderer.class);
    SubtitleDelay renderer =
        new SubtitleDelay(inner, new SubtitleDelay.Shown(output::add, /* looper= */ null));
    SampleStream stream = mock(SampleStream.class);
    MediaSource.MediaPeriodId id = new MediaSource.MediaPeriodId(new Object());
    Format[] formats = {CUES};
    SubtitleDelay.setDelayMs(2000);
    renderer.enable(
        RendererConfiguration.DEFAULT, formats, stream, 50_000_000, false, true, 10_000_000,
        OFFSET, id);
    verify(inner)
        .enable(
            RendererConfiguration.DEFAULT, formats, stream, 48_000_000, false, true, 8_000_000,
            OFFSET, id);
    renderer.render(60_000_000, 7);
    verify(inner).render(58_000_000, 7);
    renderer.getDurationToProgressUs(60_000_000, 7);
    verify(inner).getDurationToProgressUs(58_000_000, 7);
    // A stream's own start and offset are not positions.
    renderer.replaceStream(formats, stream, 70_000_000, OFFSET, id);
    verify(inner).replaceStream(formats, stream, 70_000_000, OFFSET, id);
    SubtitleDelay.setDelayMs(-1000);
    renderer.resetPosition(80_000_000, true);
    verify(inner).resetPosition(81_000_000, true);
    renderer.render(90_000_000, 7);
    verify(inner).render(91_000_000, 7);
  }

  @Test
  public void theDelayStaysWithinTenSeconds() {
    SubtitleDelay.setDelayMs(60_000);
    assertEquals(10_000_000, SubtitleDelay.getDelayUs());
    SubtitleDelay.setDelayMs(-60_000);
    assertEquals(-10_000_000, SubtitleDelay.getDelayUs());
    SubtitleDelay.setDelayMs(-1500);
    assertEquals(-1_500_000, SubtitleDelay.getDelayUs());
  }
}
