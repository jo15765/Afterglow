// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).
// VesperTV patch: native Multiview tiles (MethodChannel "vespertv/multiview_tiles"). Only used
// while the native video surface is on (Flutter window transparent, see NativeVideoSurface).
// Each Multiview screen's player draws into its own plain SurfaceView behind the Flutter view
// instead of a Flutter texture; Dart's NativeTileHole clears the tile's rect and reports it here.
// Why: through textures every decoded frame of every tile went through Flutter's raster thread.
// LOG-C47KFD: 1 tile 60 fps, 2 tiles 44/25 fps, 3 tiles ~7 fps each, while the decoder plays
// 4K60 full screen. A SurfaceView goes straight to the display compositor.
// The surface belongs to the player, not to the grid slot: Swap mode and full screen only move it.
package io.flutter.plugins.videoplayer;

import android.app.Activity;
import android.util.Log;
import android.util.LongSparseArray;
import android.view.Choreographer;
import android.view.Gravity;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

final class MultiviewTiles implements MethodChannel.MethodCallHandler {
  private static final String TAG = "VesperMultiviewTiles";

  private final MethodChannel methods;
  private final LongSparseArray<VideoPlayer> players;
  @Nullable private final NativeVideoSurface nativeSurface;
  @Nullable private Activity activity;
  /** Texture-view creations still owed a tile (Dart's "nextIsTile" before each initialize). */
  private int pendingTiles = 0;
  /** Each pending tile's layer, in order (Dart's "nextIsTile" overlay argument). */
  private final ArrayDeque<Boolean> pendingOverlay = new ArrayDeque<>();
  /**
   * What happened to the tiles' layers since Dart last asked ("notes"): Multiview prints them in
   * Send log. The native log alone never reached a user's log (LOG-TH6TWN).
   */
  private final List<String> notes = new ArrayList<>();
  private final Map<Long, SurfaceView> tiles = new HashMap<>();
  /** Last rect per tile, {left, top, width, height}; absent = off screen. */
  private final Map<Long, int[]> rects = new HashMap<>();
  /**
   * Tiles drawn over the others (Multiview's picture in picture): in the media overlay layer.
   * Plain SurfaceViews have no order among themselves, so a small screen over the full one could
   * show under it.
   */
  private final Set<Long> overlays = new HashSet<>();

  MultiviewTiles(
      @NonNull BinaryMessenger messenger,
      @NonNull LongSparseArray<VideoPlayer> players,
      @Nullable NativeVideoSurface nativeSurface) {
    this.players = players;
    this.nativeSurface = nativeSurface;
    methods = new MethodChannel(messenger, "vespertv/multiview_tiles");
    methods.setMethodCallHandler(this);
  }

  void dispose() {
    methods.setMethodCallHandler(null);
    for (Long id : new ArrayList<>(tiles.keySet())) removeTile(id);
  }

  void setActivity(@Nullable Activity activity) {
    if (this.activity == activity) return;
    // Players keep running across a config change; their surfaces can't follow to a new
    // activity, so they lose their output (the Multiview route is rebuilt anyway).
    for (Long id : new ArrayList<>(tiles.keySet())) removeTile(id);
    this.activity = activity;
  }

  /**
   * Called by createForTextureView: a SurfaceHolder for this new player when Dart asked for a
   * tile, else null (a normal texture player).
   */
  @Nullable SurfaceHolder claimTile(long id) {
    if (pendingTiles <= 0) return null;
    pendingTiles--;
    Boolean overlay = pendingOverlay.poll();
    return newTile(id, null, overlay != null && overlay);
  }

  /** Picture in picture's small screens, for tests. */
  boolean isOverlay(long id) {
    return overlays.contains(id);
  }

  private void note(String text) {
    Log.i(TAG, text);
    if (notes.size() >= 30) notes.remove(0);
    notes.add(text);
  }

  /** Runs once a tile's surface exists (see [adopt]). */
  private final Map<Long, Runnable> whenCreated = new HashMap<>();
  private final android.os.Handler main = new android.os.Handler(android.os.Looper.getMainLooper());

  /**
   * {@code at}: where the new tile starts ({left, top, width, height}); null = off screen. {@code
   * overlay}: a picture in picture small screen, born in the media overlay layer (over the full
   * screen's tile) so it never has to move there (see [restack]).
   */
  @Nullable private SurfaceHolder newTile(long id, @Nullable int[] at, boolean overlay) {
    if (activity == null) {
      Log.w(TAG, "no activity: player " + id + " falls back to a texture");
      return null;
    }
    ViewGroup content = activity.findViewById(android.R.id.content);
    if (content == null) {
      Log.w(TAG, "no content view: player " + id + " falls back to a texture");
      return null;
    }
    SurfaceView view = new SurfaceView(activity);
    view.getHolder().addCallback(
        new SurfaceHolder.Callback() {
          @Override
          public void surfaceCreated(@NonNull SurfaceHolder holder) {
            note(
                "tile "
                    + id
                    + " surface created"
                    + (overlays.contains(id) ? " over the other tiles" : ""));
            Runnable then = whenCreated.remove(id);
            if (then != null) then.run();
          }

          @Override
          public void surfaceChanged(@NonNull SurfaceHolder holder, int format, int w, int h) {
            Log.i(TAG, "tile " + id + " surface " + w + "x" + h);
          }

          @Override
          public void surfaceDestroyed(@NonNull SurfaceHolder holder) {
            Log.i(TAG, "tile " + id + " surface destroyed");
          }
        });
    if (overlay) {
      // Before its surface exists: the layer is taken when the surface is made.
      view.setZOrderMediaOverlay(true);
      overlays.add(id);
    }
    // Index 0 = behind the Flutter view, like NativeVideoSurface. Starts off screen (not GONE:
    // GONE destroys the surface) until Dart reports where the tile is.
    content.addView(view, 0, params(at));
    if (at != null) rects.put(id, at);
    tiles.put(id, view);
    Log.i(TAG, "tile surface for player " + id + " (" + tiles.size() + " tiles)");
    return view.getHolder();
  }

  /** After the player released its decoder: the surface can go. */
  void onPlayerDisposed(long id) {
    if (tiles.containsKey(id)) removeTile(id);
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    try {
      switch (call.method) {
        case "nextIsTile":
          pendingTiles++;
          pendingOverlay.add(Boolean.TRUE.equals(call.argument("overlay")));
          result.success(null);
          return;
        case "notes":
          result.success(new ArrayList<>(notes));
          notes.clear();
          return;
        case "adopt":
          adopt(num(call.argument("playerId")), result);
          return;
        case "release":
          release(num(call.argument("playerId")));
          result.success(null);
          return;
        case "setTiles":
          {
            List<?> list = call.argument("tiles");
            setTiles(list == null ? new ArrayList<>() : list);
            result.success(null);
            return;
          }
        default:
          result.notImplemented();
      }
    } catch (Exception e) {
      Log.w(TAG, call.method + " failed", e);
      result.error("multiview_tiles", String.valueOf(e), null);
    }
  }

  /**
   * "Open in Multiview" from the full-screen player: the playing player (on the main native
   * surface) gets a tile surface of its own, and its output moves there. Same ExoPlayer, same
   * decoder session, no new connection (owner, 2026-11-05: TiviMate shrinks the playing picture
   * into its Multiview; ours reconnected the channel). Back to full screen, the main surface's
   * attach takes the output back and Dart calls [release].
   */
  private void adopt(long id, @NonNull MethodChannel.Result result) {
    VideoPlayer player = players.get(id);
    if (player == null) {
      Log.w(TAG, "adopt: no player " + id);
      result.success(false);
      return;
    }
    if (tiles.containsKey(id)) {
      result.success(true);
      return;
    }
    // Full screen, where the picture already is: Multiview opens with this screen in its full
    // screen layout and glides it into its slot. The output moves only once the surface exists
    // (creating it took ~180 ms on the Formuler: black in between, LOG-W8R8UJ).
    int w = activity == null ? 1 : activity.getWindow().getDecorView().getWidth();
    int h = activity == null ? 1 : activity.getWindow().getDecorView().getHeight();
    SurfaceHolder holder =
        newTile(id, new int[] {0, 0, Math.max(1, w), Math.max(1, h)}, false);
    if (holder == null) {
      result.success(false);
      return;
    }
    final boolean[] done = {false};
    Runnable move =
        () -> {
          if (done[0]) return;
          done[0] = true;
          whenCreated.remove(id);
          if (!tiles.containsKey(id) || players.get(id) != player) {
            result.success(false);
            return;
          }
          if (nativeSurface != null) nativeSurface.letGo(id);
          player.getExoPlayer().setVideoSurfaceHolder(holder);
          player.nativeSurfaceHolder = holder;
          Log.i(TAG, "adopted playing player " + id + " as a tile");
          result.success(true);
        };
    if (holder.getSurface() != null && holder.getSurface().isValid()) {
      move.run();
    } else {
      whenCreated.put(id, move);
      main.postDelayed(move, 1500); // never created: move anyway, ExoPlayer waits for it
    }
  }

  /** An adopted player went back to full screen: its tile surface can go. */
  private void release(long id) {
    SurfaceView view = tiles.get(id);
    if (view == null) return;
    VideoPlayer player = players.get(id);
    if (player != null && player.nativeSurfaceHolder == view.getHolder()) {
      // Still drawing here (the main surface hasn't taken it back yet).
      player.getExoPlayer().clearVideoSurfaceHolder(view.getHolder());
      player.nativeSurfaceHolder = null;
    }
    removeTile(id);
  }

  /** Every tile on screen now; any tile not listed moves off screen. */
  private void setTiles(List<?> list) {
    Set<Long> seen = new HashSet<>();
    for (Object o : list) {
      if (!(o instanceof Map)) continue;
      Map<?, ?> m = (Map<?, ?>) o;
      long id = num(m.get("playerId"));
      SurfaceView view = tiles.get(id);
      if (view == null) continue;
      seen.add(id);
      int[] r = {
        (int) num(m.get("left")), (int) num(m.get("top")),
        (int) Math.max(1, num(m.get("width"))), (int) Math.max(1, num(m.get("height")))
      };
      boolean overlay = num(m.get("overlay")) == 1;
      if (overlay != overlays.contains(id)) restack(id, view, overlay);
      int[] old = rects.get(id);
      if (old != null && java.util.Arrays.equals(old, r)) continue;
      if (old == null || old[2] != r[2] || old[3] != r[3]) {
        Log.i(TAG, "tile " + id + " rect " + r[2] + "x" + r[3] + " at " + r[0] + "," + r[1]);
      }
      rects.put(id, r);
      view.setLayoutParams(params(r));
    }
    for (Map.Entry<Long, SurfaceView> e : tiles.entrySet()) {
      if (seen.contains(e.getKey()) || !rects.containsKey(e.getKey())) continue;
      // Off screen at its last size, so the surface isn't resized for nothing.
      int[] last = rects.remove(e.getKey());
      FrameLayout.LayoutParams p = params(null);
      p.width = last[2];
      p.height = last[3];
      e.getValue().setLayoutParams(p);
      Log.i(TAG, "tile " + e.getKey() + " off screen");
    }
  }

  /**
   * Moves a tile into (or out of) the media overlay layer. The layer of a SurfaceView's surface is
   * set when the surface is made, so it is made again: hidden for a frame, then shown (the player
   * follows its SurfaceHolder: ExoPlayer re-attaches on surfaceCreated). Picture in picture's small
   * screens over the full one, owner 2026-11-30.
   *
   * <p>Shown again two frames later, not after a fixed time: the hide only counts once a frame's
   * layout pass has seen it, and that frame runs between the two callbacks. With 32 ms, a busy
   * Fire Stick 4K Max (a 574 ms frame as the third screen opened) passed no frame in between:
   * hidden and shown again before Android looked, the surface stayed in the old layer and the
   * small screen played under the full one, sound only (owner's work sticks, LOG-TH6TWN). New
   * small screens are born in the overlay layer anyway (see [newTile]); this is for layout changes
   * and swaps.
   */
  private void restack(long id, SurfaceView view, boolean overlay) {
    if (overlay) {
      overlays.add(id);
    } else {
      overlays.remove(id);
    }
    view.setZOrderMediaOverlay(overlay);
    // Already hidden for a move: the pending show makes the surface in this layer.
    if (view.getVisibility() != View.VISIBLE) {
      note("tile " + id + (overlay ? " over the other tiles" : " with the other tiles"));
      return;
    }
    note(
        "tile "
            + id
            + (overlay ? " moves over the other tiles" : " moves back with the other tiles"));
    view.setVisibility(View.INVISIBLE);
    final boolean[] shown = {false};
    Runnable show =
        () -> {
          if (shown[0]) return;
          shown[0] = true;
          if (tiles.get(id) == view) view.setVisibility(View.VISIBLE);
        };
    Choreographer frames = Choreographer.getInstance();
    frames.postFrameCallback(first -> frames.postFrameCallback(second -> show.run()));
    // No frames at all (a paused window): don't leave it hidden.
    main.postDelayed(show, 1000);
  }

  private static long num(Object o) {
    return o instanceof Number ? ((Number) o).longValue() : 0;
  }

  private void removeTile(long id) {
    overlays.remove(id);
    SurfaceView view = tiles.remove(id);
    rects.remove(id);
    Runnable pending = whenCreated.remove(id);
    if (pending != null) pending.run(); // answers Dart (false: the tile is gone)
    if (view == null) return;
    ViewGroup parent = (ViewGroup) view.getParent();
    if (parent != null) parent.removeView(view);
    Log.i(TAG, "tile surface for player " + id + " removed (" + tiles.size() + " left)");
  }

  /** {@code r} = {left, top, width, height}; null = off screen (right of the display). */
  private FrameLayout.LayoutParams params(@Nullable int[] r) {
    if (r != null) {
      FrameLayout.LayoutParams p =
          new FrameLayout.LayoutParams(r[2], r[3], Gravity.TOP | Gravity.START);
      p.leftMargin = r[0];
      p.topMargin = r[1];
      return p;
    }
    FrameLayout.LayoutParams p = new FrameLayout.LayoutParams(16, 16, Gravity.TOP | Gravity.START);
    int screenW = activity == null ? 4000 : activity.getWindow().getDecorView().getWidth();
    p.leftMargin = Math.max(screenW, 1) + 16;
    return p;
  }
}
