import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/mpv_live_cushion.dart';
import 'package:nox_iptv/widgets/live_buffer_picker.dart';

/// Live buffer > Gradual on mpv (Apple TV 1058, LOG-RH94RB: a provider
/// channel's buffer drained to 0 in its first minute; Gradual was hidden on
/// mpv and played as Off).
void main() {
  late Map<String, String> props;
  late List<String> writes;
  late List<String> log;
  late MpvLiveCushion cushion;

  setUp(() {
    props = {'pause': 'no', 'paused-for-cache': 'no'};
    writes = [];
    log = [];
    cushion = MpvLiveCushion(
      read: (name) async => props[name] ?? '',
      write: (name, value) async => writes.add('$name=$value'),
      label: 'Sky Sports Football FHD',
      log: log.add,
    );
  });

  test('a low buffer plays at 96 %, a whole minute above 3 s goes back',
      () async {
    await cushion.start(true);
    props['demuxer-cache-duration'] = '12.0';
    await cushion.tick();
    expect(cushion.slow, isFalse);
    props['demuxer-cache-duration'] = '1.0';
    await cushion.tick();
    expect(cushion.slow, isTrue);
    expect(writes, ['speed=0.96']);
    expect(log.single, contains('plays at 96 %'));
    // The low sample stays in the minute: still slow at 59 good seconds.
    props['demuxer-cache-duration'] = '4.0';
    for (var i = 0; i < 59; i++) {
      await cushion.tick();
    }
    expect(cushion.slow, isTrue);
    await cushion.tick();
    expect(cushion.slow, isFalse);
    expect(writes.last, 'speed=1');
  });

  test('a stall counts as empty, a pause is not sampled', () async {
    await cushion.start(true);
    props['pause'] = 'yes';
    props['demuxer-cache-duration'] = '0.0';
    await cushion.tick();
    expect(cushion.slow, isFalse);
    props['pause'] = 'no';
    props['paused-for-cache'] = 'yes';
    props['demuxer-cache-duration'] = '9.0';
    await cushion.tick();
    expect(cushion.slow, isTrue);
    expect(log.single, contains('stalled'));
  });

  test('off, passthrough and a new channel leave the speed alone', () async {
    await cushion.start(false);
    props['demuxer-cache-duration'] = '0.5';
    await cushion.tick();
    expect(writes, isEmpty);
    await cushion.start(true);
    props['audio-spdif'] = 'ac3,eac3';
    await cushion.tick();
    expect(writes, isEmpty);
    props.remove('audio-spdif');
    await cushion.tick();
    expect(cushion.slow, isTrue);
    // The next channel starts over at normal speed.
    await cushion.start(true);
    expect(cushion.slow, isFalse);
    expect(writes.last, 'speed=1');
  });

  test('Gradual is offered on every player', () {
    expect(liveBufferChoices().map((c) => c.$1), contains(-1));
  });
}
