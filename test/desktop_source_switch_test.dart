import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/desktop_source_switch.dart';

/// mpv (iPhone / Apple TV / computers) after a Tuliprox source switch: the
/// queued old source is dropped (or the stream opened again when the new
/// source has its own PIDs) and "Source changed" comes with the new picture
/// (owner, 2026-11-30: "add all these to TVos and iOS"). The real libmpv's
/// timings are in DesktopSourceSwitch's comment.
class _FakeMpv implements SwitchPlayer {
  _FakeMpv(this.queued, {this.newPids = false});
  double? queued;
  bool newPids;
  int drops = 0;
  int trackReads = 0;
  bool moving = true;
  @override
  bool playing = true;
  @override
  bool buffering = false;
  var _pos = Duration.zero;

  @override
  Future<double?> queuedSeconds() async => queued;
  @override
  Future<void> dropQueued() async => drops++;
  @override
  Future<int> videoTracks() async {
    // The first read is before the switch landed: one video track.
    trackReads++;
    return newPids && trackReads > 1 ? 2 : 1;
  }

  @override
  Duration get position {
    if (moving) _pos += const Duration(milliseconds: 500);
    return _pos;
  }
}

void main() {
  testWidgets(
      '26 s queued: dropped 1.5 s after the switch, said with the '
      'new picture', (tester) async {
    final mpv = _FakeMpv(26);
    var told = 0;
    bool? result;
    DesktopSourceSwitch.watch(mpv,
        current: () => true,
        behindOnPurpose: false,
        onPicture: () => told++).then((v) => result = v);
    await tester.pump(const Duration(milliseconds: 1400));
    expect(mpv.drops, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(mpv.drops, 1);
    // Two moving polls after the drop.
    await tester.pump(const Duration(milliseconds: 1000));
    expect(told, 1);
    expect(result, isTrue);
  });

  testWidgets('the new source has its own PIDs: the stream opens again',
      (tester) async {
    final mpv = _FakeMpv(14, newPids: true);
    var reopened = 0;
    var told = 0;
    DesktopSourceSwitch.watch(mpv,
        current: () => true,
        behindOnPurpose: false,
        reopen: () async => reopened++,
        onPicture: () => told++);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(reopened, 1);
    expect(mpv.drops, 0, reason: 'a drop never shows new PIDs (measured)');
    await tester.pump(const Duration(milliseconds: 1000));
    expect(told, 1);
  });

  testWidgets('a refill (buffering) after the drop is not the new picture',
      (tester) async {
    final mpv = _FakeMpv(26)..buffering = true;
    var told = 0;
    DesktopSourceSwitch.watch(mpv,
        current: () => true, behindOnPurpose: false, onPicture: () => told++);
    await tester.pump(const Duration(seconds: 4));
    expect(told, 0);
    mpv.buffering = false;
    await tester.pump(const Duration(seconds: 1));
    expect(told, 1);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets(
      'paused or back in Live pause: the queue is kept, plays out first',
      (tester) async {
    final mpv = _FakeMpv(26, newPids: true);
    var told = 0;
    var reopened = 0;
    DesktopSourceSwitch.watch(mpv,
        current: () => true,
        behindOnPurpose: true,
        reopen: () async => reopened++,
        onPicture: () => told++);
    await tester.pump(const Duration(seconds: 20));
    expect(mpv.drops, 0);
    expect(reopened, 0, reason: "the viewer's place is kept");
    expect(told, 0, reason: 'the old source is still playing out');
    await tester.pump(const Duration(seconds: 8));
    expect(told, 1);
  });

  testWidgets('a short queue: nothing dropped, said once it played out',
      (tester) async {
    final mpv = _FakeMpv(2);
    var told = 0;
    DesktopSourceSwitch.watch(mpv,
        current: () => true, behindOnPurpose: false, onPicture: () => told++);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(told, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(mpv.drops, 0);
    expect(told, 1);
  });

  testWidgets('the viewer left the channel before the drop: nothing happens',
      (tester) async {
    final mpv = _FakeMpv(26);
    var here = true;
    var told = 0;
    bool? result;
    DesktopSourceSwitch.watch(mpv,
        current: () => here,
        behindOnPurpose: false,
        onPicture: () => told++).then((v) => result = v);
    await tester.pump(const Duration(milliseconds: 500));
    here = false;
    await tester.pump(const Duration(seconds: 3));
    expect(mpv.drops, 0);
    expect(told, 0);
    expect(result, isFalse);
  });

  testWidgets('no picture ever: gives up without a message', (tester) async {
    final mpv = _FakeMpv(26)..moving = false;
    var told = 0;
    bool? result;
    DesktopSourceSwitch.watch(mpv,
        current: () => true,
        behindOnPurpose: false,
        onPicture: () => told++).then((v) => result = v);
    await tester.pump(const Duration(seconds: 25));
    expect(told, 0);
    expect(result, isFalse);
  });

  test('what happens to the old source', () {
    SwitchStep step(int queuedS,
            {bool newPids = false, bool reopen = true, bool behind = false}) =>
        DesktopSourceSwitch.stepFor(
            queued: Duration(seconds: queuedS),
            newPids: newPids,
            canReopen: reopen,
            behindOnPurpose: behind);
    expect(step(14), SwitchStep.dropped);
    expect(step(3), SwitchStep.kept);
    expect(step(14, newPids: true), SwitchStep.reopened);
    expect(step(1, newPids: true), SwitchStep.reopened);
    expect(step(14, newPids: true, reopen: false), SwitchStep.dropped);
    expect(step(14, behind: true), SwitchStep.kept);
    expect(step(14, newPids: true, behind: true), SwitchStep.kept);
  });
}
