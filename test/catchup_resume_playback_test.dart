import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/services/catchup_resume.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_back_to_now_test.dart' show CuPlaylist, CuStorage, FakePlayer;

/// Android's player notes where catch-up was left (CatchupResume): while it
/// plays, when it stops, on a channel change; caught up with live = none.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 11, 30, 22, 0, 30);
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
  final other = Channel(
      id: 'p::plain',
      rawId: 'plain',
      playlistId: 'p',
      name: 'Plain',
      group: 'News',
      url: 'http://host:80/live/u/pw/12.ts');
  // Hour-long programmes from 16:00 to midnight.
  final guide = [
    for (var h = 16; h < 24; h++)
      EpgProgram(
          channelId: 'cbc.ca',
          title: 'Show $h',
          start: DateTime.utc(2026, 11, 30, h),
          stop: DateTime.utc(2026, 11, 30, h + 1)),
  ];

  late PlaybackService playback;
  late CuPlaylist playlist;
  late List<FakePlayer> players;
  late DateTime clockNow;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final storage = CuStorage();
    await storage.init();
    CatchupResume.init(storage);
    clockNow = now;
    CatchupResume.clock = () => clockNow;
    playlist = CuPlaylist(storage);
    players = [];
    final log = <String>[];
    playback = PlaybackService(storage, playlist)
      ..clock = (() => clockNow)
      ..catchupGuide = ((_) => guide)
      ..createController = (url, {closedCaptionFile, httpHeaders = const {}}) {
        final p = FakePlayer(url, log);
        players.add(p);
        return p;
      };
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
  });

  tearDown(() {
    playback.dispose();
    playlist.dispose();
    CatchupResume.debugReset();
  });

  void cuTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        await playback.stop();
        await tester.pump(const Duration(seconds: 20));
      });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  void playTo(Duration position) =>
      players.last.value = players.last.value.copyWith(position: position);

  cuTest('stopping catch-up remembers the place; reopening carries on there',
      (tester) async {
    await playback.playCatchup(live, DateTime.utc(2026, 11, 30, 18));
    await settle(tester);
    playTo(const Duration(minutes: 24, seconds: 30));
    await playback.stop();
    final place = DateTime.utc(2026, 11, 30, 18, 24, 30);
    expect(
        CatchupResume.placeFor(live.id, DateTime.utc(2026, 11, 30, 18)), place);
    // The guide's OK on that programme: from the place.
    final reopened = CatchupResume.reopen(live, DateTime.utc(2026, 11, 30, 18));
    expect(reopened.at, place);
    expect(reopened.notice, startsWith('Resumed at '));
    await playback.playCatchup(live, reopened.at);
    await settle(tester);
    expect(playback.catchup!.requestStart, DateTime.utc(2026, 11, 30, 18, 24));
    expect(players.last.seekedTo, const Duration(seconds: 30));
  });

  cuTest('the place follows while it plays (every 5 s, written every 15 s)',
      (tester) async {
    await playback.playCatchup(live, DateTime.utc(2026, 11, 30, 19));
    await settle(tester);
    playTo(const Duration(minutes: 10));
    await tester.pump(const Duration(seconds: 5));
    expect(CatchupResume.placeFor(live.id, DateTime.utc(2026, 11, 30, 19)),
        DateTime.utc(2026, 11, 30, 19, 10));
  });

  cuTest('a channel change remembers where catch-up was', (tester) async {
    await playback.playCatchup(live, DateTime.utc(2026, 11, 30, 20));
    await settle(tester);
    playTo(const Duration(minutes: 33));
    await playback.play(other);
    await settle(tester);
    expect(CatchupResume.placeFor(live.id, DateTime.utc(2026, 11, 30, 20)),
        DateTime.utc(2026, 11, 30, 20, 33));
  });

  cuTest('Back to now keeps the place; catching up with live forgets it',
      (tester) async {
    // Watch from the start of the programme on now (22:00-23:00).
    clockNow = DateTime.utc(2026, 11, 30, 22, 40);
    await playback.playCatchup(live, DateTime.utc(2026, 11, 30, 22));
    await settle(tester);
    playTo(const Duration(minutes: 12));
    await playback.backToLive();
    await settle(tester);
    expect(CatchupResume.placeFor(live.id, DateTime.utc(2026, 11, 30, 22)),
        DateTime.utc(2026, 11, 30, 22, 12));
    // Carried on through catch-up until live: the rest of the programme
    // plays live, so there is nothing to come back to.
    await playback.playCatchup(live, DateTime.utc(2026, 11, 30, 22, 12));
    await settle(tester);
    clockNow = DateTime.utc(2026, 11, 30, 22, 55);
    playTo(const Duration(minutes: 42, seconds: 20));
    await playback.stop();
    expect(CatchupResume.placeFor(live.id, DateTime.utc(2026, 11, 30, 22)),
        isNull);
  });
}
