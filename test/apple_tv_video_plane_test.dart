import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/apple_tv_display.dart';
import 'package:nox_iptv/services/apple_tv_video_plane.dart';
import 'package:nox_iptv/services/desktop_stream_setup.dart';
import 'package:nox_iptv/utils/video_fit.dart';

void main() {
  const pane = Size(960, 540);

  Map<String, double> scales(VideoFit fit, double? ratio) =>
      planeFitProps(fit, pane, ratio).map((k, v) =>
          MapEntry(k.replaceFirst('video-scale-', ''), double.parse(v)));

  group('picture modes as mpv sizing on the native plane', () {
    test('a 16:9 picture: Fit, Stretched, Crop, Fit width / height = as is',
        () {
      for (final fit in [
        VideoFit.fit,
        VideoFit.stretch,
        VideoFit.crop,
        VideoFit.fitWidth,
        VideoFit.fitHeight,
      ]) {
        expect(scales(fit, 16 / 9), {'x': 1.0, 'y': 1.0}, reason: fit.name);
      }
    });

    test('a 16:9 picture: Slight zoom and Cinema zoom enlarge it evenly', () {
      expect(scales(VideoFit.zoom, 16 / 9), {'x': 1.12, 'y': 1.12});
      final cinema = scales(VideoFit.cinema, 16 / 9);
      expect(cinema['x'], closeTo(2.39 / (16 / 9), 0.001));
      expect(cinema['y'], cinema['x']);
    });

    test('a 4:3 picture: the same boxes as the Flutter path draws', () {
      // Fitted = 720x540 in the 960x540 screen.
      expect(scales(VideoFit.fit, 4 / 3), {'x': 1.0, 'y': 1.0});
      expect(scales(VideoFit.stretch, 4 / 3), {'x': 1.3333, 'y': 1.0});
      expect(scales(VideoFit.crop, 4 / 3), {'x': 1.3333, 'y': 1.3333});
      expect(scales(VideoFit.fitWidth, 4 / 3), {'x': 1.3333, 'y': 1.3333});
      expect(scales(VideoFit.fitHeight, 4 / 3), {'x': 1.0, 'y': 1.0});
      for (final fit in VideoFit.values) {
        final box = fit.sizeIn(pane, 4 / 3);
        final s = scales(fit, 4 / 3);
        expect(720 * s['x']!, closeTo(box.width, 0.1), reason: fit.name);
        expect(540 * s['y']!, closeTo(box.height, 0.1), reason: fit.name);
      }
    });

    test('a picture whose shape is not known yet is drawn fitted', () {
      expect(scales(VideoFit.crop, null), {'x': 1.0, 'y': 1.0});
      expect(scales(VideoFit.stretch, 0), {'x': 1.0, 'y': 1.0});
      expect(planeFitProps(VideoFit.zoom, Size.zero, 16 / 9),
          {'video-scale-x': '1.0000', 'video-scale-y': '1.0000'});
    });
  });

  test('the plane draws 10-bit as 10-bit, HDR as HDR, through MoltenVK', () {
    expect(appleTvPlaneDrawing['hwdec-image-format'], 'no');
    expect(appleTvPlaneDrawing['target-colorspace-hint'], 'yes');
    expect(appleTvPlaneDrawing['gpu-api'], 'vulkan');
    expect(appleTvPlaneDrawing['gpu-context'], 'moltenvk');
    expect(appleTvPlaneDrawing['scale'], isNot('bilinear'));
    // Picture modes start from mpv's own fitted picture.
    expect(appleTvPlaneDrawing['keepaspect'], 'yes');
    expect(appleTvPlaneDrawing['video-scale-x'], '1');
  });

  test(
      'back to the texture: nv12 first, then the output while wid still names '
      'the plane, never wid / gpu-api / gpu-context / hwdec (1066: "WinID '
      'missing", video off after every Back, LOG-7DNXMK)', () {
    final before = {
      for (final k in appleTvPlaneDrawing.keys) k: 'old-$k',
      'hwdec-image-format': 'nv12',
      'scale': 'bilinear',
      'wid': '-1',
      'vo': 'libmpv',
      'deband': '',
    };
    final steps = planeDetachSteps(before);
    final keys = [for (final (k, _) in steps) k];
    expect(keys.take(2), ['hwdec-image-format', 'vo']);
    expect(steps.first.$2, 'nv12');
    expect(steps[1].$2, 'libmpv');
    for (final k in ['wid', 'gpu-api', 'gpu-context', 'hwdec']) {
      expect(keys, isNot(contains(k)), reason: k);
    }
    expect(keys, contains('scale'));
    expect(keys, isNot(contains('deband')), reason: 'empty = unknown');
    expect(keys.where((k) => k == 'vo'), hasLength(1));
    // Nothing known: the texture's output all the same.
    expect(planeDetachSteps({}), [('vo', 'libmpv')]);
  });

  test("the TV's dynamic range follows mpv's transfer function", () {
    expect(dynamicRangeOf('pq'), 'pq');
    expect(dynamicRangeOf(' PQ\n'), 'pq');
    expect(dynamicRangeOf('hlg'), 'hlg');
    for (final g in ['bt.1886', 'srgb', 'auto', '']) {
      expect(dynamicRangeOf(g), 'sdr', reason: g);
    }
  });

  test("mpv's video output warnings reach Send log, others don't", () {
    for (final p in [
      'vo/gpu-next',
      'vo/gpu-next/libplacebo',
      'vo/gpu-next/vulkan',
      'vd/hwdec',
    ]) {
      expect(isVideoOutputLog(p), isTrue, reason: p);
    }
    for (final p in ['ffmpeg/demuxer', 'cplayer', 'ao/audiounit', 'demux']) {
      expect(isVideoOutputLog(p), isFalse, reason: p);
    }
  });

  group('the TV settled on its mode', () {
    tearDown(() => AppleTvDisplayMatch.debugSetSwitch(switching: false));

    test('nothing asked, nothing switching: at once', () async {
      AppleTvDisplayMatch.debugSetSwitch(switching: false);
      final sw = Stopwatch()..start();
      await AppleTvDisplayMatch.settled();
      expect(sw.elapsedMilliseconds, lessThan(100));
    });

    test('a switch in progress: until it ends', () async {
      AppleTvDisplayMatch.debugSetSwitch(switching: true);
      var done = false;
      final f = AppleTvDisplayMatch.settled().then((_) => done = true);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(done, isFalse);
      AppleTvDisplayMatch.onModeSwitch(false);
      await f;
      expect(done, isTrue);
    });

    test('an ask just went out: a switch may still start', () async {
      AppleTvDisplayMatch.debugSetSwitch(
          switching: false, lastAsk: DateTime.now());
      final sw = Stopwatch()..start();
      await AppleTvDisplayMatch.settled(
          startWait: const Duration(milliseconds: 400));
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(300));
    });

    test('back from the background: waits for the switch tvOS may start',
        () async {
      AppleTvDisplayMatch.debugSetSwitch(switching: false);
      final sw = Stopwatch()..start();
      await AppleTvDisplayMatch.settled(
          maybeFrom: DateTime.now(),
          startWait: const Duration(milliseconds: 400));
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(300));
    });

    test('a switch that never ends: at most the timeout', () async {
      AppleTvDisplayMatch.debugSetSwitch(switching: true);
      final sw = Stopwatch()..start();
      await AppleTvDisplayMatch.settled(
          timeout: const Duration(milliseconds: 400));
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });
  });

  group('the plane waits for a decoded picture (LOG-Q857UL)', () {
    const s = Duration(seconds: 1);
    test(
        'time-pos alone never gives up: a 4K MKV buffering 6.6 s keeps the plane',
        () {
      // 19:20:22 switched, 27 tracks, 31 gave up (old rule), 33.8 first frame.
      expect(planeVerdict(since: s * 11), PlaneVerdict.wait);
      expect(planeVerdict(since: s * 11, movingFor: s * 6), PlaneVerdict.wait);
      expect(planeVerdict(since: s * 12, decodedFor: s * 0), PlaneVerdict.wait);
    });
    test('a decoded picture the plane never shows: texture after 4 s', () {
      expect(planeVerdict(since: s * 20, decodedFor: s * 4), PlaneVerdict.wait);
      expect(planeVerdict(since: s * 20, decodedFor: s * 5),
          PlaneVerdict.noFrameShown);
    });
    test('playback moving 12 s with nothing decoded: texture for the player',
        () {
      expect(planeVerdict(since: s * 30, movingFor: s * 12), PlaneVerdict.wait);
      expect(planeVerdict(since: s * 30, movingFor: s * 13),
          PlaneVerdict.nothingDecoded);
    });
    test('nothing at all for 60 s: back to the texture, may try again', () {
      expect(planeVerdict(since: s * 60), PlaneVerdict.wait);
      expect(planeVerdict(since: s * 61), PlaneVerdict.gaveUpOpening);
    });
  });
}
