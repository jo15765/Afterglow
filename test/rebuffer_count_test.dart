import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/rebuffer_count.dart';
import 'package:nox_iptv/services/stream_meter.dart';
import 'package:nox_iptv/utils/data_overlay_options.dart';
import 'package:nox_iptv/widgets/data_pool_card.dart';
import 'package:nox_iptv/widgets/data_pool_overlay.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

/// GitHub #32: the Data pool's Rebuffers, the times the picture stopped to
/// buffer on this channel / file and for how long.
void main() {
  group('mpv count (RebufferCount)', () {
    late int t;
    late RebufferCount r;

    setUp(() {
      t = 0;
      r = RebufferCount(clock: () => t);
    });

    void playing() {
      r.idle(true);
      r.idle(false);
    }

    test('the first fill is not one; a stall mid-stream is, with its time', () {
      // Live buffer: mpv waits for the cache before the first picture.
      r.cacheWait(true);
      t = 3000;
      r.cacheWait(false);
      expect(r.count, 0);
      playing();
      t = 10000;
      r.cacheWait(true);
      expect(r.count, 1, reason: 'counted when it starts');
      t = 11500;
      expect(r.stallMs, 1500, reason: 'a stall going on counts its time');
      r.cacheWait(false);
      t = 20000;
      expect(r.stallMs, 1500);
      r.cacheWait(true);
      t = 20400;
      r.cacheWait(false);
      expect(r.count, 2);
      expect(r.stallMs, 1900);
    });

    test('a seek\'s wait, and 2 s after it, is not one', () {
      playing();
      t = 5000;
      r.seeking(true);
      r.cacheWait(true);
      expect(r.count, 0);
      r.cacheWait(false);
      t = 5500;
      r.seeking(false);
      t = 6000;
      r.cacheWait(true);
      expect(r.count, 0);
      r.cacheWait(false);
      t = 8000;
      r.cacheWait(true);
      expect(r.count, 1);
    });

    test('never while paused; a pause stops a stall\'s time', () {
      playing();
      r.paused(true);
      r.cacheWait(true);
      expect(r.count, 0);
      r.cacheWait(false);
      r.paused(false);
      t = 1000;
      r.cacheWait(true);
      t = 1600;
      r.paused(true);
      t = 9000;
      expect(r.count, 1);
      expect(r.stallMs, 600);
    });

    test('another channel: 0 again, its first fill not counted', () {
      playing();
      r.cacheWait(true);
      t = 2000;
      r.cacheWait(false);
      expect(r.count, 1);
      // The old channel was still playing when the new one opened.
      r.reset();
      expect(r.count, 0);
      expect(r.stallMs, 0);
      r.cacheWait(true);
      r.cacheWait(false);
      expect(r.count, 0, reason: 'the new channel\'s first fill');
      playing();
      t = 9000;
      r.cacheWait(true);
      expect(r.count, 1);
    });
  });

  test('one lookup for any player: what was attached, else none', () {
    final player = Object(), other = Object();
    final count = RebufferCount();
    RebufferCount.attach(player, count);
    expect(RebufferCount.of(player), same(count));
    expect(RebufferCount.of(other), isNull);
  });

  group('shown', () {
    test('the count and its time', () {
      expect(DataPoolCard.rebuffersName(0, 0), '0');
      expect(DataPoolCard.rebuffersName(2, 3400), '2 · 3.4 s');
      expect(DataPoolCard.rebuffersName(7, 75000), '7 · 01:15');
    });

    test('Android: read from StatsBridge; an older player has none', () {
      final r = AndroidDataPoolOverlay.read(
          StreamMeter(),
          {'nowMs': 0, 'bytes': 0, 'rebuffers': 3, 'rebufferMs': 61000},
          const VideoPlayerHdrValue(duration: Duration.zero));
      expect(r.rebuffers, 3);
      expect(r.rebufferMs, 61000);
      final old = AndroidDataPoolOverlay.read(
          StreamMeter(),
          {'nowMs': 0, 'bytes': 0},
          const VideoPlayerHdrValue(duration: Duration.zero));
      expect(old.rebuffers, isNull);
    });

    test('mpv: read from the player\'s count', () {
      var t = 0;
      final count = RebufferCount(clock: () => t)
        ..idle(true)
        ..idle(false)
        ..cacheWait(true);
      t = 2500;
      final r = DesktopDataPoolOverlay.read(StreamMeter(), const {}, 0,
          rebuffers: count);
      expect(r.rebuffers, 1);
      expect(r.rebufferMs, 2500);
      expect(DesktopDataPoolOverlay.read(StreamMeter(), const {}, 0).rebuffers,
          isNull);
    });

    testWidgets('the overlay line, ticked by default', (tester) async {
      expect(DataOverlayOptions.defaultItems,
          contains(DataOverlayOptions.rebuffers));
      await tester.pumpWidget(const MaterialApp(
          home: Scaffold(
              body: DataPoolOverlayPanel(
                  reading: StreamReading(
                      bufferedMs: 4000, rebuffers: 2, rebufferMs: 3400),
                  items: DataOverlayOptions.defaultItems,
                  transparency: 50))));
      expect(find.text('Rebuffers'), findsOneWidget);
      expect(find.text('2 · 3.4 s'), findsOneWidget);
      // Right under Buffered.
      final buffered = tester.getTopLeft(find.text('Buffered')).dy;
      final rebuffers = tester.getTopLeft(find.text('Rebuffers')).dy;
      expect(rebuffers, greaterThan(buffered));
    });
  });
}
