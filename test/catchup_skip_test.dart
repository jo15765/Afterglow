import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/services/catchup_format.dart';
import 'package:nox_iptv/services/catchup_resume.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_back_to_now_test.dart' show CuPlaylist, CuStorage, FakePlayer;

/// GitHub #31 (LOG-5C67GR, Shield): a 4 min skip in a `.ts` catch-up took
/// 18.3 s while media3 searched the 6.93 GB file one request at a time.
/// Past what the player holds, the skip now asks for a new replay from
/// there; inside it, the player seeks as before.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('seekInMemory', () {
    const s = Duration(seconds: 1);
    test('the reported jump: 0:13 -> 4:11 with 1:56 loaded = not in memory',
        () {
      expect(
          CatchupFormat.seekInMemory(const Duration(milliseconds: 13630),
              const Duration(milliseconds: 251904), 115936),
          isFalse);
    });

    test('ahead: inside what is downloaded, less a second', () {
      expect(CatchupFormat.seekInMemory(s * 60, s * 88, 30000), isTrue);
      expect(CatchupFormat.seekInMemory(s * 60, s * 89.5, 30000), isFalse);
    });

    test('back: within the 30 s kept behind, less 2 s', () {
      expect(CatchupFormat.seekInMemory(s * 100, s * 75, 0), isTrue);
      expect(CatchupFormat.seekInMemory(s * 100, s * 70, 0), isFalse);
    });

    test('not known = seek as before', () {
      expect(CatchupFormat.seekInMemory(s * 10, s * 600, null), isTrue);
    });
  });

  final now = DateTime.utc(2026, 11, 30, 22, 0, 30);
  final live = Channel(
    id: 'p::court.us',
    rawId: 'court.us',
    playlistId: 'p',
    name: 'COURT TV',
    group: 'News',
    url: 'http://host:80/live/u/pw/11.ts',
    catchupDays: 3,
    catchupKind: CatchupKind.xc,
    streamId: '11',
  );
  final guide = [
    for (var h = 16; h < 24; h++)
      EpgProgram(
          channelId: 'court.us',
          title: 'Show $h',
          start: DateTime.utc(2026, 11, 30, h),
          stop: DateTime.utc(2026, 11, 30, h + 1)),
  ];

  late PlaybackService playback;
  late CuPlaylist playlist;
  late List<FakePlayer> players;
  int? bufferedMs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final storage = CuStorage();
    await storage.init();
    CatchupResume.init(storage);
    CatchupResume.clock = () => now;
    playlist = CuPlaylist(storage);
    players = [];
    bufferedMs = null;
    final log = <String>[];
    playback = PlaybackService(storage, playlist)
      ..clock = (() => now)
      ..catchupGuide = ((_) => guide)
      ..statsOf =
          ((_) async => bufferedMs == null ? null : {'bufferedMs': bufferedMs})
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

  Future<void> startTs(WidgetTester tester) async {
    playback.debugLearnCatchupTsOnly('p');
    await playback.playCatchup(live, DateTime.utc(2026, 11, 30, 16));
    await settle(tester);
    players.last.value = players.last.value
        .copyWith(position: const Duration(milliseconds: 13630));
  }

  cuTest('.ts: a skip past what is loaded asks for a new replay from there',
      (tester) async {
    await startTs(tester);
    final first = players.last;
    bufferedMs = 115936;
    await playback.seekPlayer(first, const Duration(milliseconds: 251904));
    await settle(tester);
    expect(players, hasLength(2), reason: 'a new request');
    expect(first.seekedTo, isNull, reason: 'no search in the long file');
    expect(playback.catchup!.requestStart, DateTime.utc(2026, 11, 30, 16, 4));
    expect(players.last.url, contains('2026-11-30:16-04'));
    // The request starts on the minute; the player goes the rest of the way.
    expect(players.last.seekedTo, const Duration(milliseconds: 11904));
  });

  // LOG-QXWZUW (Shield, 1140): the new request starts on the minute and the
  // seek the rest of the way went to media3's search of the long file again:
  // 17-26 s of still picture. It now waits until that far is downloaded.
  cuTest('.ts: the new request seeks to its start point once it is downloaded',
      (tester) async {
    await startTs(tester);
    bufferedMs = 2000;
    await playback.seekPlayer(
        players.last, const Duration(milliseconds: 251904));
    await settle(tester);
    expect(players, hasLength(2), reason: 'a new request');
    final second = players.last;
    expect(second.seekedTo, isNull, reason: '11.9 s is not downloaded yet');
    expect(second.value.isPlaying, isFalse);
    bufferedMs = 13500;
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(second.seekedTo, const Duration(milliseconds: 11904));
    expect(second.value.isPlaying, isTrue);
  });

  cuTest('.ts: a download that stops short of the start point seeks anyway',
      (tester) async {
    await startTs(tester);
    bufferedMs = 2000;
    await playback.seekPlayer(
        players.last, const Duration(milliseconds: 251904));
    await settle(tester);
    final second = players.last;
    expect(second.seekedTo, isNull);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(second.seekedTo, const Duration(milliseconds: 11904));
  });

  cuTest('.ts: a skip inside what is loaded seeks as before', (tester) async {
    await startTs(tester);
    bufferedMs = 115936;
    await playback.seekPlayer(players.last, const Duration(seconds: 43));
    await settle(tester);
    expect(players, hasLength(1));
    expect(players.last.seekedTo, const Duration(seconds: 43));
  });

  cuTest('nothing known about the buffer: seeks as before', (tester) async {
    await startTs(tester);
    await playback.seekPlayer(players.last, const Duration(minutes: 4));
    await settle(tester);
    expect(players, hasLength(1));
    expect(players.last.seekedTo, const Duration(minutes: 4));
  });

  cuTest('.m3u8 catch-up seeks (one segment at that time)', (tester) async {
    await playback.playCatchup(live, DateTime.utc(2026, 11, 30, 16));
    await settle(tester);
    expect(players.last.url, contains('.m3u8'));
    bufferedMs = 5000;
    await playback.seekPlayer(players.last, const Duration(minutes: 4));
    await settle(tester);
    expect(players, hasLength(1));
    expect(players.last.seekedTo, const Duration(minutes: 4));
  });
}
