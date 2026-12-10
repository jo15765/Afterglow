import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/series_details.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/series_detail_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/external_player.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';

import 'wide_guide_back_test.dart' show GuidePlaylist;

/// Media Hub episodes have no link before a stream is picked: hold OK >
/// Open in external player goes through the page's
/// `playEpisodeExternally` (owner, 2026-12-03: "Media hub doesn't offer the
/// external player anywhere but through the option bar").
void main() {
  late StorageService storage;
  late AppPreferences prefs;
  late GuidePlaylist playlist;
  late PlaybackService playback;
  late List<String> played;
  late List<String> external;

  final episodes = [
    for (var n = 1; n <= 2; n++)
      Channel(
          id: 'archive::arc_ep_src_tt1:1:$n',
          rawId: 'arc_ep_src_tt1:1:$n',
          playlistId: 'archive',
          name: 'Episode $n',
          group: 'Show',
          url: '')
  ];
  final details = SeriesDetails(episodes: {
    episodes[0].id: const EpisodeDetails(season: 1, episodeNumber: 1),
    episodes[1].id: const EpisodeDetails(season: 1, episodeNumber: 2),
  });

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    SharedPreferences.setMockInitialValues({});
    await L10n.apply('en');
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    playlist = GuidePlaylist(storage);
    playback = PlaybackService(storage, playlist);
    played = [];
    external = [];
    ExternalPlayer.onAndroid = () => true;
  });

  tearDown(() {
    playback.dispose();
    playlist.dispose();
    prefs.dispose();
    ExternalPlayer.onAndroid = () => false;
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
        ],
        child: MaterialApp(
            home: SeriesDetailScreen(
          series: XtreamSeries(
              seriesId: 0,
              playlistId: 'archive',
              name: 'Show',
              categoryId: 'archive'),
          showFavorite: false,
          loadEpisodes: () async =>
              (episodes: {1: episodes}, plot: null, details: details),
          playEpisode: (episode, all) async => played.add(episode.id),
          playEpisodeExternally: (episode) async => external.add(episode.id),
        ))));
    await tester.pumpAndSettle();
  }

  testWidgets('Player app set up: hold an episode > Open in external player',
      (tester) async {
    await storage.setExternalPlayerApp('org.videolan.vlc', label: 'VLC');
    await open(tester);
    await tester.longPress(find.text('Episode 2').first);
    await tester.pumpAndSettle();
    expect(find.text('Open in external player'), findsOneWidget);
    await tester.tap(find.text('Open in external player'));
    await tester.pumpAndSettle();
    expect(external, [episodes[1].id]);
    expect(played, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('not set up (or not Android): hold = the watched toggle',
      (tester) async {
    await open(tester);
    await tester.longPress(find.text('Episode 2').first);
    await tester.pumpAndSettle();
    expect(find.text('Open in external player'), findsNothing);
    expect(storage.isFullyWatched(episodes[1].id), isTrue);

    await storage.setExternalPlayerApp('org.videolan.vlc', label: 'VLC');
    ExternalPlayer.onAndroid = () => false;
    await tester.longPress(find.text('Episode 1').first);
    await tester.pumpAndSettle();
    expect(find.text('Open in external player'), findsNothing);
    expect(storage.isFullyWatched(episodes[0].id), isTrue);
    expect(external, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
