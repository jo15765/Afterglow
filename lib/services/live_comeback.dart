// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Android: back on screen after the box slept (or the Home button, another
/// app) with a live channel open.
///
/// The player pauses when the app leaves the screen and plays again from the
/// same spot when it comes back (video_player's own lifecycle observer). After
/// a long time that is a stream from hours ago whose connection the provider
/// closed long before: the picture stayed frozen on the paused frame until
/// the viewer zapped (Discord, LOG-8WJJ7Q, onn 4K Pro: paused from 14:47 or
/// earlier, back at 18:11, nothing reopened it). Away [after] or more, the
/// channel is reloaded at live instead (`PlaybackService.comeBack`). A short
/// absence carries on as before (the viewer's report: a brief sleep was fine).
class LiveComeback {
  LiveComeback._();

  static const after = Duration(minutes: 2);

  /// Whether coming back after [away] reloads the open channel: a live
  /// channel was playing when the app left (not paused by the viewer, not
  /// catch-up), and the same live channel is still open.
  static bool reloads({
    required Duration away,
    required bool playedLive,
    required bool sameChannel,
  }) =>
      playedLive && sameChannel && away >= after;

  /// "3 h 24 min", "5 min", "40 s" for the Send-log line.
  static String awayLabel(Duration away) {
    if (away.inMinutes < 1) return '${away.inSeconds} s';
    if (away.inHours < 1) return '${away.inMinutes} min';
    final m = away.inMinutes % 60;
    return m == 0 ? '${away.inHours} h' : '${away.inHours} h $m min';
  }
}
