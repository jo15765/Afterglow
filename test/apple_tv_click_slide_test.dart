import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/apple_tv_remote.dart';

KeyEvent _down(LogicalKeyboardKey k, PhysicalKeyboardKey p) =>
    KeyDownEvent(logicalKey: k, physicalKey: p, timeStamp: Duration.zero);
KeyEvent _up(LogicalKeyboardKey k, PhysicalKeyboardKey p) =>
    KeyUpEvent(logicalKey: k, physicalKey: p, timeStamp: Duration.zero);

void main() {
  var now = DateTime(2026, 11, 28, 12);
  const ok = LogicalKeyboardKey.select;
  const okP = PhysicalKeyboardKey.select;
  const right = LogicalKeyboardKey.arrowRight;
  const rightP = PhysicalKeyboardKey.arrowRight;

  setUp(() {
    now = DateTime(2026, 11, 28, 12);
    AppleTvRemote.clock = () => now;
    AppleTvRemote.resetClickSlide();
  });

  test(
      'a slide while OK is down or just after it (owner: "+15 jumps focus") '
      'is dropped, with the rest of its press', () {
    expect(AppleTvRemote.clickSlide(_down(ok, okP)), isFalse);
    expect(AppleTvRemote.clickSlide(_down(right, rightP)), isTrue);
    expect(AppleTvRemote.clickSlide(_up(right, rightP)), isTrue);
    now = now.add(const Duration(milliseconds: 120));
    expect(AppleTvRemote.clickSlide(_up(ok, okP)), isFalse);
    now = now.add(const Duration(milliseconds: 100));
    expect(AppleTvRemote.clickSlide(_down(right, rightP)), isTrue);
    now = now.add(const Duration(milliseconds: 400));
    expect(AppleTvRemote.clickSlide(_up(right, rightP)), isTrue,
        reason: 'its release goes with the dropped press');
  });

  test('an arrow a moment after the click is a real arrow', () {
    AppleTvRemote.clickSlide(_down(ok, okP));
    AppleTvRemote.clickSlide(_up(ok, okP));
    now = now.add(AppleTvRemote.afterClick + const Duration(milliseconds: 1));
    expect(AppleTvRemote.clickSlide(_down(right, rightP)), isFalse);
    expect(AppleTvRemote.clickSlide(_up(right, rightP)), isFalse);
  });

  test('arrows with no OK around are never touched', () {
    expect(AppleTvRemote.clickSlide(_down(right, rightP)), isFalse);
    expect(AppleTvRemote.clickSlide(_up(right, rightP)), isFalse);
  });
}
