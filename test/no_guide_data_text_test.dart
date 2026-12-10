import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/guide_updating_cue.dart';
import 'package:nox_iptv/widgets/live_channel_info_card.dart';
import 'package:nox_iptv/widgets/search_list_tiles.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-03: the player's Channel schedule, its info card / bar and
/// Search's channel lines say "Loading guide…" instead of "No program data"
/// while a full guide update runs, like the guide's rows. Only that text
/// follows `EpgService.loadingGuide`: the screen around it never rebuilds.
final _channel = Channel(
    id: 'p::none.ca',
    rawId: 'none.ca',
    playlistId: 'p',
    name: 'No guide channel',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/1.ts');

void main() {
  late StorageService storage;
  late EpgService epg;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    epg = EpgService(storage);
  });

  tearDown(() => epg.dispose());

  testWidgets("Search's channel line: Loading guide… during a full update",
      (tester) async {
    var outerBuilds = 0;
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<EpgService>.value(
      value: epg,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) {
            outerBuilds++;
            return SearchChannelTile(
                channel: _channel,
                focusNode: focus,
                scale: 1,
                onTap: () {},
                onFocusGained: () {});
          }),
        ),
      ),
    ));
    expect(find.text('No program data'), findsOneWidget);
    final builds = outerBuilds;

    epg.updating.value = (guide: 1, guides: 2);
    await tester.pump();
    expect(find.text('Loading guide…'), findsOneWidget);
    expect(find.text('No program data'), findsNothing);
    // The next guide: nothing changes, nothing rebuilds.
    epg.updating.value = (guide: 2, guides: 2);
    await tester.pump();
    expect(find.text('Loading guide…'), findsOneWidget);

    epg.updating.value = null;
    await tester.pump();
    expect(find.text('No program data'), findsOneWidget);
    expect(outerBuilds, builds, reason: 'Search never rebuilt for it');
  });

  testWidgets("the player's info card: Loading guide… during a full update",
      (tester) async {
    final playlist = PlaylistManager(storage, CatalogDatabase());
    addTearDown(playlist.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<EpgService>.value(value: epg),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: LiveChannelInfoCard(
              channel: _channel,
              scheduleFocus: focus,
              onScheduleKey: (_, __) => KeyEventResult.ignored,
              onSchedule: () {}),
        ),
      ),
    ));
    expect(find.text('No program data available'), findsOneWidget);
    epg.updating.value = (guide: 0, guides: 0);
    await tester.pump();
    expect(find.text('Loading guide…'), findsOneWidget);
    expect(find.byType(NoGuideDataText), findsOneWidget);
    epg.updating.value = null;
    await tester.pump();
    expect(find.text('No program data available'), findsOneWidget);
  });

  testWidgets('without an EpgService above: the usual text', (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: NoGuideDataText(short: true))));
    expect(find.text('No program data'), findsOneWidget);
  });
}
