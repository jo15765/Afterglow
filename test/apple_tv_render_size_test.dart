import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/apple_tv_render_size.dart';
import 'package:nox_iptv/services/desktop_stream_setup.dart';

/// A fake mpv: the test sets the properties, the guard reads them.
class _Mpv {
  final props = <String, String>{};
  var _n = 0;
  void stream(int w, int h, double fps) {
    props['path'] = 'http://example.test/live/${++_n}.ts';
    props['video-params/w'] = '$w';
    props['video-params/h'] = '$h';
    props['estimated-vf-fps'] = '$fps';
    props['frame-drop-count'] = '0';
  }

  void drop(double more) => props['frame-drop-count'] =
      '${double.parse(props['frame-drop-count']!) + more}';
}

void main() {
  late _Mpv mpv;
  late List<String> calls;
  late Map<double, int> known;
  late List<String> log;
  late RenderSizeGuard guard;

  setUp(() {
    mpv = _Mpv();
    calls = [];
    known = {};
    log = [];
    guard = RenderSizeGuard(
      read: (name) async => mpv.props[name] ?? '',
      steps: [
        RenderStep('cheaper HDR tone-mapping', () async => calls.add('+hdr'),
            () async => calls.add('-hdr')),
        RenderStep('drawing at 1920x1080', () async => calls.add('+1080'),
            () async => calls.add('-1080')),
      ],
      remembered: (fps) => known.entries
          .where((e) => fps >= e.key - 1)
          .fold(0, (l, e) => e.value > l ? e.value : l),
      remember: (fps, level) async => known[fps] = level,
      label: 'full screen',
      log: log.add,
    );
  });

  Future<void> windows(int n, double drops) async {
    for (var i = 0; i < n; i++) {
      mpv.drop(drops);
      await guard.tick();
    }
  }

  test(
      '4K at 60 fps dropping most frames (LOG-B7D5U7): cheaper HDR first, '
      '1080p only when that is not enough, then remembered', () async {
    mpv.stream(3840, 2160, 59.94);
    await guard.tick(); // new stream
    await windows(1, 250); // ~85 % of 300 frames due in 5 s
    expect(calls, isEmpty, reason: 'one bad window is not enough');
    await windows(1, 250);
    expect(calls, ['+hdr']);
    expect(log.last, contains('now cheaper HDR tone-mapping'));
    await windows(2, 250); // still dropping
    expect(calls, ['+hdr', '+1080']);
    await windows(1, 3);
    expect(log.last, contains('1920x1080: 1% of the 59.9 fps'));
    await windows(1, 3);
    expect(known, {59.94: 2});
    expect(log.last, contains('remembered'));
  });

  test('when cheaper HDR is enough, 4K stays and level 1 is remembered',
      () async {
    mpv.stream(3840, 2160, 59.94);
    await guard.tick();
    await windows(2, 250);
    await windows(2, 2);
    expect(calls, ['+hdr']);
    expect(known, {59.94: 1});
  });

  test(
      '4K at 50 fps dropping 3-5 % (Sky Sports F1 UHD) keeps the usual drawing',
      () async {
    mpv.stream(3840, 2160, 50);
    await guard.tick();
    await windows(6, 10); // 4 % of 250
    expect(calls, isEmpty);
    expect(guard.level, 0);
  });

  test(
      'a remembered level starts the next 4K stream with it; a slower or '
      'smaller stream gets the usual drawing back', () async {
    known[59.94] = 2;
    mpv.stream(3840, 2160, 59.94);
    await guard.tick();
    expect(calls, ['+hdr', '+1080']);
    mpv.stream(3840, 2160, 50);
    await guard.tick();
    expect(calls, ['+hdr', '+1080', '-1080', '-hdr']);
    mpv.stream(1920, 1080, 59.94);
    await guard.tick();
    expect(calls, hasLength(4), reason: 'nothing on');
  });

  test('while a page covers the picture nothing is measured or changed',
      () async {
    mpv.stream(3840, 2160, 59.94);
    await guard.tick();
    guard.covered = true;
    await windows(4, 250);
    expect(calls, isEmpty);
    guard.covered = false;
    await windows(1, 250); // starts a fresh window
    expect(calls, isEmpty);
    await windows(2, 250);
    expect(calls, ['+hdr']);
  });

  test('never for small or non-16:9 pictures', () async {
    mpv.stream(1920, 1080, 59.94);
    await guard.tick();
    await windows(3, 280);
    mpv.stream(2880, 2160, 59.94); // 4:3
    await guard.tick();
    await windows(3, 280);
    expect(calls, isEmpty);
  });

  test(
      'a start level: 4K at 50 / 60 fps starts with the first step, slower '
      'or smaller streams do not (1058: TNT / Sky dropped their first 10 s)',
      () async {
    final starts = <String>[];
    final g = RenderSizeGuard(
      read: (name) async => mpv.props[name] ?? '',
      steps: [
        RenderStep('the decoder skipping frames while late',
            () async => starts.add('+dec'), () async => starts.add('-dec')),
      ],
      remembered: (_) => 0,
      remember: (_, __) async {},
      startLevel: (fps) => fps >= 45 ? 1 : 0,
      log: log.add,
    );
    mpv.stream(3840, 2160, 50);
    await g.tick();
    expect(g.level, 1);
    expect(log.last, contains('4K at 50 / 60 fps starts with it'));
    mpv.stream(3840, 2160, 25);
    await g.tick();
    expect(g.level, 0);
    mpv.stream(1920, 1080, 60);
    await g.tick();
    expect(g.level, 0);
    expect(starts, ['+dec', '-dec']);
    // A 50 fps channel whose estimate still reads 42.9 just after it
    // opened (LOG-RH94RB): its own rate decides ("start twice").
    mpv.stream(3840, 2160, 42.9);
    mpv.props['container-fps'] = '50';
    await g.tick();
    expect(g.level, 1);
  });

  test(
      'on the native video plane only the first step can be on: a remembered '
      '1080p level comes off, more drops step no further', () async {
    known[59.94] = 2;
    mpv.stream(3840, 2160, 59.94);
    await guard.tick();
    expect(calls, ['+hdr', '+1080']);
    await guard.setCap(1);
    expect(guard.level, 1);
    expect(calls, ['+hdr', '+1080', '-1080']);
    expect(log.last, contains('on the native video plane'));
    await windows(4, 250);
    expect(guard.level, 1, reason: 'capped');
    expect(log.last, contains('nothing cheaper left'));
    // Back on the texture: steps go on again when it drops.
    await guard.setCap(null);
    await windows(2, 250);
    expect(guard.level, 2);
  });

  test('Apple TV starts with mpv fast drawing (bilinear, no dither)', () {
    expect(appleTvFastDrawing['scale'], 'bilinear');
    expect(appleTvFastDrawing['cscale'], 'bilinear');
    expect(appleTvFastDrawing['dither'], 'no');
    expect(appleTvFastDrawing['hdr-compute-peak'], 'no');
  });

  test('broadcast captions are known by every name mpv / ffmpeg gives them',
      () {
    for (final c in ['eia_608', 'EIA_608', 'eia608', 'cea_708', 'cc_dec']) {
      expect(isClosedCaptionCodec(c), isTrue, reason: c);
    }
    for (final c in [null, '', 'subrip', 'ass', 'dvb_subtitle', 'mov_text']) {
      expect(isClosedCaptionCodec(c), isFalse, reason: '$c');
    }
  });
}
