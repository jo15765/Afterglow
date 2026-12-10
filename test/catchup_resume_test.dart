import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/services/catchup_resume.dart';
import 'package:nox_iptv/services/catchup_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/time_format.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Catch-up resume (CatchupResume): where each programme was left, what
/// counts as watched, and that it stays on this device.
void main() {
  final live = Channel(
    id: 'p::cbc.ca',
    rawId: 'cbc.ca',
    playlistId: 'p',
    name: 'CBC',
    group: 'News',
    url: 'http://host:80/live/u/pw/11.ts',
    catchupDays: 2,
    catchupKind: CatchupKind.xc,
    streamId: '11',
  );
  final news = EpgProgram(
      channelId: 'cbc.ca',
      title: 'News',
      start: DateTime.utc(2026, 11, 30, 18),
      stop: DateTime.utc(2026, 11, 30, 19));
  final film = EpgProgram(
      channelId: 'cbc.ca',
      title: 'Film',
      start: DateTime.utc(2026, 11, 30, 19),
      stop: DateTime.utc(2026, 11, 30, 21));
  final guide = [news, film];

  late StorageService storage;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    CatchupResume.init(storage);
    now = DateTime.utc(2026, 11, 30, 22);
    CatchupResume.clock = () => now;
  });

  tearDown(CatchupResume.debugReset);

  CatchupSession session(DateTime start, {DateTime? until}) => CatchupSession(
      live: live,
      requestStart: start,
      channel: CatchupSession.channelFor(live, start, 'http://host/cu'),
      until: until);

  test('remembers where a programme was left and reopens there', () {
    final at = DateTime.utc(2026, 11, 30, 18, 43, 20);
    CatchupResume.note(live.id, news, at, leaving: true);
    expect(CatchupResume.placeFor(live.id, news.start), at);
    expect(CatchupResume.watchedFraction(live.id, news.start, news.stop),
        closeTo(43.33 / 60, 0.01));
    final reopened = CatchupResume.reopen(live, news.start);
    expect(reopened.at, at);
    expect(reopened.notice, 'Resumed at ${TimeFormat.hm.format(at.toLocal())}');
    // Another programme on the channel starts at its start.
    final other = CatchupResume.reopen(live, film.start);
    expect(other.at, film.start);
    expect(other.notice, isNull);
  });

  test('the first minute, the last minutes and caught-up places are forgotten',
      () {
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 20),
        leaving: true);
    expect(CatchupResume.placeFor(live.id, news.start), isNotNull);
    // Watched to its last two minutes: watched, gone.
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 58, 30),
        leaving: true);
    expect(CatchupResume.placeFor(live.id, news.start), isNull);
    // Under a minute in: nothing to come back to.
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 0, 40),
        leaving: true);
    expect(CatchupResume.placeFor(live.id, news.start), isNull);
    // The last 5 % of a long programme counts as watched too.
    CatchupResume.note(live.id, film, DateTime.utc(2026, 11, 30, 20, 55),
        leaving: true);
    expect(CatchupResume.placeFor(live.id, film.start), isNull);
    // Catch-up that caught up with live: the rest played live.
    now = DateTime.utc(2026, 11, 30, 19, 32);
    CatchupResume.note(live.id, film, DateTime.utc(2026, 11, 30, 19, 30),
        leaving: true);
    expect(CatchupResume.placeFor(live.id, film.start), isNull);
  });

  test('writes a moving place every 15 s, leaving always', () {
    final key = CatchupResume.keyFor(live.id, news.start);
    String? saved() {
      final raw = storage.getCatchupPlaces();
      if (raw == null) return null;
      final at = (jsonDecode(raw) as Map)[key]?[0] as int?;
      return at == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(at * 1000, isUtc: true)
              .toIso8601String();
    }

    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 10));
    expect(saved(), '2026-11-30T18:10:00.000Z');
    now = now.add(const Duration(seconds: 5));
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 10, 5));
    expect(saved(), '2026-11-30T18:10:00.000Z', reason: 'within 15 s');
    now = now.add(const Duration(seconds: 11));
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 10, 16));
    expect(saved(), '2026-11-30T18:10:16.000Z');
    now = now.add(const Duration(seconds: 2));
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 10, 18),
        leaving: true);
    expect(saved(), '2026-11-30T18:10:18.000Z');
  });

  test('stopped at the end of its programme: that one is watched', () {
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 40),
        leaving: true);
    // Paused 2 min past the guide's end (the grace): the next programme
    // gets no place, the one it was started on is done.
    CatchupResume.noteSession(
        session(DateTime.utc(2026, 11, 30, 18, 40), until: news.stop),
        guide,
        DateTime.utc(2026, 11, 30, 19, 2),
        leaving: true);
    expect(CatchupResume.placeFor(live.id, news.start), isNull);
    expect(CatchupResume.placeFor(live.id, film.start), isNull);
    // Keep playing (no stop point): the next programme is being watched.
    CatchupResume.noteSession(session(DateTime.utc(2026, 11, 30, 18, 40)),
        guide, DateTime.utc(2026, 11, 30, 19, 25),
        leaving: true);
    expect(CatchupResume.placeFor(live.id, film.start),
        DateTime.utc(2026, 11, 30, 19, 25));
  });

  test('each profile has its own places', () async {
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 30),
        leaving: true);
    await storage.setActiveViewerId('kids');
    expect(CatchupResume.placeFor(live.id, news.start), isNull);
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 12),
        leaving: true);
    await storage.setActiveViewerId(AppConstants.mainViewerId);
    expect(CatchupResume.placeFor(live.id, news.start),
        DateTime.utc(2026, 11, 30, 18, 30));
  });

  test('old places go, and at most 150 are kept', () {
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 30),
        leaving: true);
    // 16 days later another programme is noted: the old place is dropped.
    now = now.add(const Duration(days: 16));
    for (var i = 0; i < 160; i++) {
      final start = DateTime.utc(2026, 12, 9).add(Duration(hours: i));
      final p = EpgProgram(
          channelId: 'cbc.ca',
          title: '#$i',
          start: start,
          stop: start.add(const Duration(hours: 1)));
      now = now.add(const Duration(seconds: 1));
      CatchupResume.note(live.id, p, start.add(const Duration(minutes: 20)),
          leaving: true);
    }
    expect(CatchupResume.placeFor(live.id, news.start), isNull);
    final raw = jsonDecode(storage.getCatchupPlaces()!) as Map;
    expect(raw.length, CatchupResume.maxPlaces);
    // The newest are the ones kept.
    expect(
        CatchupResume.placeFor(live.id,
            DateTime.utc(2026, 12, 9).add(const Duration(hours: 159))),
        isNotNull);
    expect(CatchupResume.placeFor(live.id, DateTime.utc(2026, 12, 9)), isNull);
  });

  test('stays on this device: never synced or transferred', () async {
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 30),
        leaving: true);
    expect(storage.getCatchupPlaces(), isNotNull);
    expect(storage.exportForSync().keys,
        isNot(contains(AppConstants.keyCatchupPlaces)));
    expect(storage.exportForTransfer().keys,
        isNot(contains(AppConstants.keyCatchupPlaces)));
  });

  test('the guide line is told when a place changes', () {
    var told = 0;
    void listener() => told++;
    CatchupResume.changes.addListener(listener);
    addTearDown(() => CatchupResume.changes.removeListener(listener));
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 30),
        leaving: true);
    expect(told, 1);
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 59),
        leaving: true);
    expect(told, 2, reason: 'forgotten');
    CatchupResume.note(live.id, news, DateTime.utc(2026, 11, 30, 18, 59),
        leaving: true);
    expect(told, 2, reason: 'nothing to forget');
  });
}
