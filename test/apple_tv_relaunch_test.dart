import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/apple_tv_comeback.dart';

/// Apple TV opens like a launch when it comes back after the viewer left
/// it (owner, 2026-11-28: "Because the app never fully closed, we can
/// never launch on home screen").
void main() {
  final hidden = DateTime(2026, 11, 28, 14, 0);

  test('left with Menu: a launch, however short the time away', () {
    final r = appleTvRelaunchDue(
        hiddenAt: hidden,
        backAt: hidden.add(const Duration(seconds: 20)),
        menuLeftAt: hidden.subtract(const Duration(milliseconds: 300)));
    expect(r.due, isTrue);
    expect(r.byMenu, isTrue);
  });

  test('the TV button: back where it was, a launch after 15 min', () {
    expect(
        appleTvRelaunchDue(
                hiddenAt: hidden,
                backAt: hidden.add(const Duration(minutes: 3)))
            .due,
        isFalse);
    expect(
        appleTvRelaunchDue(
                hiddenAt: hidden, backAt: hidden.add(appleTvRelaunchAfter))
            .due,
        isTrue);
  });

  test('a Menu signal long before the hide does not count', () {
    final r = appleTvRelaunchDue(
        hiddenAt: hidden,
        backAt: hidden.add(const Duration(minutes: 1)),
        menuLeftAt: hidden.subtract(const Duration(minutes: 10)));
    expect(r.due, isFalse);
    expect(r.byMenu, isFalse);
  });
}
