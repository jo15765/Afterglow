// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/desktop_live_recovery.dart';

/// Owner's ESPN 4K on Apple TV 1160 (LOG-2WYQKG, 2026-12-03): the provider
/// stopped sending, 24 s passed before the first reconnect, each try waited
/// 15 s for a picture even when mpv couldn't open it ("stream
/// unavailable"), and his own reload worked at once. A stream that stopped
/// coming or a reopen that failed outright now tries again after 2, 2, 4,
/// 8 s; the other reasons keep their waits.
void main() {
  test('a reopen that failed or brought nothing: quick tries', () {
    expect([
      for (var a = 1; a <= 7; a++)
        DesktopLiveRecovery.waitFor('no data', a, quick: false)
    ], [
      2,
      2,
      4,
      8,
      15,
      30,
      30
    ]);
    expect(DesktopLiveRecovery.waitFor('open failed', 3, quick: false), 4);
    expect(DesktopLiveRecovery.waitFor('open failed', 3, quick: true), 4);
  });

  test('other reasons keep their waits', () {
    expect(DesktopLiveRecovery.waitFor('no video', 2, quick: false), 4);
    expect(DesktopLiveRecovery.waitFor('stalled', 3, quick: false), 8);
    expect(DesktopLiveRecovery.waitFor('ended', 1, quick: true), 0);
    // Another server of the playlist: its own 3 s, whatever the reason.
    expect(
        DesktopLiveRecovery.waitFor('no data', 3, quick: false, server: true),
        DesktopLiveRecovery.serverWaitSeconds);
  });

  test("mpv's video codec as the quality tags name it", () {
    expect(DesktopLiveRecovery.codecLabel('hevc (H.265 / HEVC)'), 'HEVC');
    expect(DesktopLiveRecovery.codecLabel('h264 (H.264 / AVC)'), 'H.264');
    expect(DesktopLiveRecovery.codecLabel('av1'), 'AV1');
    expect(DesktopLiveRecovery.codecLabel('mpeg2video (MPEG-2)'), 'MPEG-2');
    expect(DesktopLiveRecovery.codecLabel('vp9'), 'VP9');
    expect(DesktopLiveRecovery.codecLabel('vc1 (SMPTE VC-1)'), 'VC1');
    expect(DesktopLiveRecovery.codecLabel(''), isNull);
  });
}
