import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/catchup_days.dart';

/// The Catch-up group's day button: which days and times it offers and which
/// channels reach a time (services/catchup_days.dart).
Channel _ch(String name, int days) => Channel(
      id: 'p::$name',
      rawId: name,
      playlistId: 'p',
      name: name,
      group: 'News',
      url: 'http://host:80/live/u/pw/$name.ts',
      catchupDays: days,
      catchupKind: days > 0 ? CatchupKind.xc : null,
      streamId: '1',
    );

void main() {
  // Wednesday 2 December 2026, 21:40.
  final now = DateTime(2026, 12, 2, 21, 40);
  final week = _ch('week', 7);
  final two = _ch('two', 2);
  final one = _ch('one', 1);
  final all = [week, two, one];

  test('a channel\'s catch-up starts where the guide says: next half hour', () {
    expect(CatchupDays.floorOf(two, now), DateTime(2026, 11, 30, 22));
    expect(CatchupDays.floorOf(_ch('none', 0), now), isNull);
  });

  test('days: today back to the oldest catch-up, with channel counts', () {
    final days = CatchupDays.days(all, now);
    expect([for (final d in days) d.offset], [0, -1, -2, -3, -4, -5, -6, -7]);
    expect([for (final d in days) d.channels], [3, 3, 2, 1, 1, 1, 1, 1]);
    expect(CatchupDays.days([_ch('none', 0)], now), isEmpty);
  });

  test('times: every hour already begun, from where the catch-up starts', () {
    final yesterday = CatchupDays.times(-1, all, now);
    expect(yesterday.length, 24);
    expect(yesterday.first, DateTime(2026, 12, 1));
    final today = CatchupDays.times(0, all, now);
    expect(today.last, DateTime(2026, 12, 2, 21), reason: 'begun by 21:40');
    expect(today.length, 22);
    // The oldest day: only the hours after the week's start (22:00).
    expect(CatchupDays.times(-7, all, now),
        [DateTime(2026, 11, 25, 22), DateTime(2026, 11, 25, 23)]);
    // A start between hours comes first.
    final late = DateTime(2026, 12, 2, 21, 10);
    expect(CatchupDays.times(-1, [one], late), [
      DateTime(2026, 12, 1, 21, 30),
      DateTime(2026, 12, 1, 22),
      DateTime(2026, 12, 1, 23),
    ]);
  });

  test('suggested: the same hour on a past day, an hour back today', () {
    final yesterday = CatchupDays.times(-1, all, now);
    expect(CatchupDays.suggested(yesterday, -1, now, null),
        DateTime(2026, 12, 1, 21));
    final today = CatchupDays.times(0, all, now);
    expect(
        CatchupDays.suggested(today, 0, now, null), DateTime(2026, 12, 2, 20));
    // The time on screen wins when it's on that day.
    expect(
        CatchupDays.suggested(yesterday, -1, now, DateTime(2026, 12, 1, 8, 30)),
        DateTime(2026, 12, 1, 8));
    // Before the first offered time: the first.
    expect(
        CatchupDays.suggested(CatchupDays.times(-7, all, now), -7, now, null),
        DateTime(2026, 11, 25, 22));
  });

  test('reaching: the channels whose catch-up goes back that far', () {
    expect(CatchupDays.reaching(all, DateTime(2026, 11, 29, 12), now), [week]);
    expect(
        CatchupDays.reaching(all, DateTime(2026, 12, 1, 9), now), [week, two]);
    expect(CatchupDays.reaching(all, DateTime(2026, 12, 1, 23), now), all);
  });

  test('day offsets and labels', () {
    expect(CatchupDays.offsetOf(DateTime(2026, 11, 30, 23, 59), now), -2);
    expect(CatchupDays.offsetOf(DateTime(2026, 12, 2), now), 0);
    expect(CatchupDays.offsetOf(DateTime(2026, 12, 3, 1), now), 1);
    expect(CatchupDays.dayLabel(0, now), 'Today');
    expect(CatchupDays.dayLabel(-1, now), 'Yesterday');
    expect(CatchupDays.dayLabel(-3, now), 'Sun 29');
    expect(CatchupDays.dayLabel(-8, now), 'Tue 24 Nov');
  });
}
