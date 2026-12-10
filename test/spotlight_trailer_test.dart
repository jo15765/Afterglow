import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/remote_button_actions.dart';
import 'package:nox_iptv/widgets/card_trailer.dart';
import 'package:nox_iptv/widgets/hub_spotlight.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Owner, 2026-11-30 (photo of the TV Shows slideshow): "On the what's new
/// slide show can our pause/play remote starts the trailer for that movie
/// or show".
class _Video extends VideoPlayerPlatform {
  final created = <String>[];
  final calls = <String>[];
  final events = StreamController<VideoEvent>.broadcast(sync: true);
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    created.add(options.dataSource.uri!);
    return created.length;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events.stream;
  @override
  Future<void> dispose(int playerId) async => calls.add('dispose');
  @override
  Future<void> play(int playerId) async => calls.add('play');
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async =>
      calls.add('volume:$volume');
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Widget buildView(int playerId) => const SizedBox.expand();
}

List<ArchiveMeta> _shows(int n) => [
      for (var i = 1; i <= n; i++)
        ArchiveMeta(
            id: 'show$i',
            type: ArchiveType.series,
            name: 'Show $i',
            genres: const ['Drama'])
    ];

Uri _file(String id) =>
    Uri.parse('https://rr1.googlevideo.com/videoplayback?itag=18&id=$id');

void main() {
  late _Video video;
  late List<String> asked;
  late FocusNode play;

  setUp(() {
    final previous = VideoPlayerPlatform.instance;
    video = _Video();
    VideoPlayerPlatform.instance = video;
    asked = [];
    addTearDown(() => VideoPlayerPlatform.instance = previous);
  });

  Future<void> pump(WidgetTester tester,
      {Future<Uri?> Function(ArchiveMeta meta)? find,
      bool touch = false,
      bool compact = false,
      double height = 360,
      bool Function(ArchiveMeta meta)? trailerFor}) async {
    play = FocusNode(debugLabel: 'play');
    addTearDown(play.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          HubSpotlight(
            items: _shows(3),
            height: height,
            compact: compact,
            playFocusNode: play,
            onPlay: (_) {},
            onOpen: (_) {},
            findTrailer: find ??
                (meta) async {
                  asked.add(meta.id);
                  return _file(meta.id);
                },
            touch: touch,
            trailerFor: trailerFor,
          ),
          // Somewhere else to put the remote.
          const Focus(autofocus: false, child: Text('rows')),
        ]),
      ),
    ));
    play.requestFocus();
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('Play/Pause plays the slide\'s trailer, with sound; again stops',
      (tester) async {
    await pump(tester);
    expect(find.byType(CardTrailer), findsNothing);
    await press(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(asked, ['show1']);
    final trailer = tester.widget<CardTrailer>(find.byType(CardTrailer));
    expect(trailer.uri, _file('show1'));
    await tester.pump();
    video.events.add(VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(minutes: 2),
        size: const Size(640, 360)));
    await tester.pump();
    await tester.pump();
    expect(video.calls, containsAllInOrder(['volume:1.0', 'play']));

    // The slides wait while it plays.
    await tester.pump(HubSpotlight.advanceEvery * 2);
    expect(find.text('Show 1'), findsOneWidget);

    await press(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(find.byType(CardTrailer), findsNothing);
    // The player's own disposal finishes (its position timer).
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
    expect(video.calls, contains('dispose'));
    await tester.pumpWidget(const SizedBox());
  });

  // Owner, 2026-12-01 (Homatics, 1110): "nothing played from either media hub
  // or home slideshow". His Play / Pause is a learned remote button
  // (Settings > Remote buttons), which takes the key before the focus tree:
  // a learned Play / Pause now reaches what the remote is on first.
  testWidgets('a learned Play / Pause button reaches the slideshow',
      (tester) async {
    await pump(tester);
    final took = RemoteButtonActions.sendMediaKey(
        LogicalKeyboardKey.mediaPlayPause, PhysicalKeyboardKey.mediaPlayPause);
    await tester.pump();
    await tester.pump();
    expect(took, isTrue);
    expect(asked, ['show1']);
    expect(find.byType(CardTrailer), findsOneWidget);
    // Again = stop, as the remote's own key.
    RemoteButtonActions.sendMediaKey(
        LogicalKeyboardKey.mediaPlayPause, PhysicalKeyboardKey.mediaPlayPause);
    await tester.pump();
    expect(find.byType(CardTrailer), findsNothing);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a learned Play / Pause somewhere else is left to the old path',
      (tester) async {
    await pump(tester);
    final rows = FocusNode(debugLabel: 'rows');
    addTearDown(rows.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Focus(focusNode: rows, autofocus: true, child: const Text('x'))));
    await tester.pump();
    expect(
        RemoteButtonActions.sendMediaKey(LogicalKeyboardKey.mediaPlayPause,
            PhysicalKeyboardKey.mediaPlayPause),
        isFalse);
    expect(asked, isEmpty);
  });

  testWidgets('another slide or the remote leaving stops it', (tester) async {
    await pump(tester);
    await press(tester, LogicalKeyboardKey.mediaPlay);
    expect(find.byType(CardTrailer), findsOneWidget);
    // Left on Play: the previous slide, without a trailer.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    // Cut, not crossfaded: the trailer (and its sound) goes at once.
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(CardTrailer), findsNothing);
    expect(find.text('Show 3'), findsOneWidget);

    await press(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(find.byType(CardTrailer), findsOneWidget);
    // The remote goes to the rows.
    await tester.pump(const Duration(milliseconds: 500));
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump();
    expect(find.byType(CardTrailer), findsNothing,
        reason: 'its sound would play on under the rows');
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no trailer: says so at the top, the slides move on',
      (tester) async {
    await pump(tester, find: (_) async => null);
    await press(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(find.byType(CardTrailer), findsNothing);
    expect(TopNotice.current.value?.text, 'No trailer found for this title.');
    await tester.pump(HubSpotlight.advanceEvery);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Show 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // Owner, 2026-12-01: phones had no way to start it (no Play / Pause).
  testWidgets('a phone: the Trailer button plays it, again stops it',
      (tester) async {
    await pump(tester, touch: true);
    expect(find.byTooltip('Trailer'), findsOneWidget);
    await tester.tap(find.byTooltip('Trailer'));
    await tester.pump();
    await tester.pump();
    expect(asked, ['show1']);
    expect(find.byType(CardTrailer), findsOneWidget);
    await tester.tap(find.byTooltip('Trailer'));
    await tester.pump();
    expect(find.byType(CardTrailer), findsNothing);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a TV: no Trailer button (Play / More info keep their order)',
      (tester) async {
    await pump(tester, touch: false);
    expect(find.byTooltip('Trailer'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'a slide with none here (a show on Apple TV): no button, Play/Pause '
      "stays the page's", (tester) async {
    await pump(tester, touch: true, trailerFor: (_) => false);
    expect(find.byTooltip('Trailer'), findsNothing);
    await press(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(asked, isEmpty);
    expect(find.byType(CardTrailer), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a 390-wide phone: Play, More info and Trailer fit the slide',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await pump(tester, touch: true, compact: true, height: 300);
    // An overflow would fail the test (Flutter reports it as an error).
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('More info'), findsOneWidget);
    expect(find.byTooltip('Trailer'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
