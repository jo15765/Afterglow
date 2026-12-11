// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

class LiveComeback {
  LiveComeback._();

  static const after = Duration(minutes: 2);

  static bool reloads({
    required Duration away,
    required bool playedLive,
    required bool sameChannel,
  }) =>
      playedLive && sameChannel && away >= after;

  static String awayLabel(Duration away) {
    if (away.inMinutes < 1) return '${away.inSeconds} s';
    if (away.inHours < 1) return '${away.inMinutes} min';
    final m = away.inMinutes % 60;
    return m == 0 ? '${away.inHours} h' : '${away.inHours} h $m min';
  }
}
