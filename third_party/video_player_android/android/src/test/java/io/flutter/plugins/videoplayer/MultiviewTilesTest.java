// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
package io.flutter.plugins.videoplayer;

import static org.junit.Assert.*;
import static org.mockito.Mockito.*;
import static org.robolectric.Shadows.shadowOf;

import android.app.Activity;
import android.os.Looper;
import android.util.LongSparseArray;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.mockito.ArgumentCaptor;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

/**
 * Multiview's picture in picture (2026-11-30): a small screen's tile goes into the media overlay
 * layer, so it shows over the full-screen tile (SurfaceViews have no order among themselves).
 */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = {28, 30})
public class MultiviewTilesTest {
  private MultiviewTiles tiles;
  private ViewGroup content;

  @Before
  public void setUp() {
    tiles = new MultiviewTiles(mock(BinaryMessenger.class), new LongSparseArray<>(), null);
    Activity activity = Robolectric.buildActivity(Activity.class).setup().get();
    tiles.setActivity(activity);
    content = activity.findViewById(android.R.id.content);
  }

  @After
  public void tearDown() {
    tiles.dispose();
  }

  private void call(String name, Object arguments) {
    tiles.onMethodCall(new MethodCall(name, arguments), mock(MethodChannel.Result.class));
  }

  private SurfaceView newTile(long id) {
    call("nextIsTile", null);
    assertNotNull(tiles.claimTile(id));
    return (SurfaceView) content.getChildAt(0);
  }

  private void place(long id, int left, boolean overlay) {
    call(
        "setTiles",
        Map.of(
            "tiles",
            List.of(
                Map.of(
                    "playerId", id,
                    "left", left,
                    "top", 0,
                    "width", 320,
                    "height", 180,
                    "overlay", overlay ? 1 : 0))));
  }

  private static void waitMs(long ms) {
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms));
  }

  @Test
  public void overlayChange_makesTheSurfaceAgain_thenShowsIt() {
    SurfaceView view = newTile(7L);
    place(7L, 0, false);
    assertEquals(View.VISIBLE, view.getVisibility());

    place(7L, 0, true);
    // Hidden for a moment: its surface is made again in the new layer.
    assertEquals(View.INVISIBLE, view.getVisibility());
    waitMs(40);
    assertEquals(View.VISIBLE, view.getVisibility());

    // Same layer again, the tile only moves: no blink.
    place(7L, 50, true);
    assertEquals(View.VISIBLE, view.getVisibility());

    place(7L, 50, false);
    assertEquals(View.INVISIBLE, view.getVisibility());
    waitMs(40);
    assertEquals(View.VISIBLE, view.getVisibility());
  }

  @Test
  public void aTileRemovedWhileHidden_staysGone() {
    SurfaceView view = newTile(8L);
    place(8L, 0, true);
    assertEquals(View.INVISIBLE, view.getVisibility());
    tiles.onPlayerDisposed(8L);
    waitMs(40);
    assertNull(view.getParent());
    assertEquals(View.INVISIBLE, view.getVisibility());
  }

  @Test
  public void aNewTileStartsWithTheOthers_soANewOverlayChangesIt() {
    SurfaceView view = newTile(9L);
    // Never placed as an overlay: listed without the flag = no change.
    place(9L, 0, false);
    assertEquals(View.VISIBLE, view.getVisibility());
  }

  @Test
  public void aSmallScreenIsBornOverTheOthers_soItNeverMoves() {
    // LOG-TH6TWN (Fire Stick 4K Max): the third screen, moved over the full one after it started,
    // stayed under it (sound, no picture). A small screen now starts in that layer.
    call("nextIsTile", Map.of("overlay", true));
    assertNotNull(tiles.claimTile(10L));
    SurfaceView view = (SurfaceView) content.getChildAt(0);
    assertTrue(tiles.isOverlay(10L));
    place(10L, 0, true);
    assertEquals(View.VISIBLE, view.getVisibility());
  }

  @Test
  public void pendingTilesKeepTheirOwnLayer() {
    call("nextIsTile", Map.of("overlay", false));
    call("nextIsTile", Map.of("overlay", true));
    assertNotNull(tiles.claimTile(20L));
    assertNotNull(tiles.claimTile(21L));
    assertFalse(tiles.isOverlay(20L));
    assertTrue(tiles.isOverlay(21L));
  }

  @Test
  @SuppressWarnings("unchecked")
  public void notesTellSendLogWhatMoved() {
    newTile(7L);
    place(7L, 0, false);
    place(7L, 0, true);
    MethodChannel.Result result = mock(MethodChannel.Result.class);
    tiles.onMethodCall(new MethodCall("notes", null), result);
    ArgumentCaptor<Object> sent = ArgumentCaptor.forClass(Object.class);
    verify(result).success(sent.capture());
    List<String> notes = (List<String>) sent.getValue();
    assertTrue(notes.toString(), notes.contains("tile 7 moves over the other tiles"));
    // Drained: asked again, nothing new.
    MethodChannel.Result again = mock(MethodChannel.Result.class);
    tiles.onMethodCall(new MethodCall("notes", null), again);
    verify(again).success(List.of());
  }
}
