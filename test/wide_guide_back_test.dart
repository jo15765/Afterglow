import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:provider/provider.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GuidePlaylist extends PlaylistManager {
  GuidePlaylist(StorageService storage) : super(storage, CatalogDatabase());

  final live = Channel(
      id: 'p::one',
      rawId: 'one',
      playlistId: 'p',
      name: 'Test channel',
      group: 'Test group',
      url: 'https://example.com/live');

  @override
  List<Channel> get channels => [live];

  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'Test group', playlistId: 'p', channels: [live])
      ];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [live];
}

class MovieGuidePlaylist extends GuidePlaylist {
  MovieGuidePlaylist(super.storage);
  final movies = [
    for (var i = 0; i < 8; i++)
      Channel(
          id: 'p::xt_vod_$i',
          rawId: 'xt_vod_$i',
          playlistId: 'p',
          name: 'Film $i',
          group: 'Movie group $i',
          url: 'https://example.com/movie$i')
  ];
  @override
  List<M3uGroup> get vodGroups => [
        for (final movie in movies)
          M3uGroup(title: movie.group, playlistId: 'p', channels: [movie])
      ];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      category == 'vod'
          ? movies
              .where((c) => groupTitle == null || c.group == groupTitle)
              .toList()
          : [live];
}

class GuideEpg extends EpgService {
  GuideEpg(super.storage);

  @override
  List<EpgProgram> getPrograms(String channelId) => [];
}

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });
  Future<void> pumpHome(WidgetTester tester, Size size,
      {bool television = false,
      bool movies = false,
      bool refined = false}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = television;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = true;
    prefs.setRefinedFinish(refined);
    final playlist =
        movies ? MovieGuidePlaylist(storage) : GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    // Drain the one-off launch-update delay/timeout in virtual test time.
    // Widget tests block HTTP; no real update request is made.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
  }

  testWidgets(
      'refined TV tabs and groups follow full-video translucency in place',
      (tester) async {
    await pumpHome(tester, const Size(1280, 720),
        television: true, refined: true);
    final tabs = find
        .byWidgetPredicate((w) => w.runtimeType.toString() == '_SelectableRow')
        .first;
    final groups = find
        .byWidgetPredicate((w) => w.runtimeType.toString() == '_GroupRow')
        .first;
    final tabState = tester.state(tabs);
    final groupState = tester.state(groups);
    final context = tester.element(find.byType(TvHomeScreen));
    final prefs = context.read<AppPreferences>();
    final focus = FocusManager.instance.primaryFocus;

    void verify(Finder row, bool translucent) {
      final decoration = tester
          .widgetList<Container>(
              find.descendant(of: row, matching: find.byType(Container)))
          .map((w) => w.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((d) => d.gradient != null);
      expect(decoration.borderRadius, BorderRadius.circular(8));
      final stops = (decoration.gradient! as LinearGradient).colors;
      if (translucent) {
        expect(stops.every((c) => c.a <= 0.33), isTrue);
      } else {
        expect(stops.every((c) => c.a >= 0.78), isTrue);
      }
      expect(RefinedFinishBackdrop.of(tester.element(row)), translucent);
    }

    verify(tabs, true);
    verify(groups, true);
    prefs.setRefinedFinish(false);
    await tester.pumpAndSettle();
    expect(tester.state(tabs), same(tabState));
    expect(tester.state(groups), same(groupState));
    expect(FocusManager.instance.primaryFocus, same(focus));
    prefs.setRefinedFinish(true);
    await tester.pumpAndSettle();
    verify(tabs, true);
    verify(groups, true);
    expect(tester.state(tabs), same(tabState));
    expect(tester.state(groups), same(groupState));
    expect(FocusManager.instance.primaryFocus, same(focus));
    prefs.setGuideFullVideo(false);
    await tester.pumpAndSettle();
    verify(tabs, false);
    verify(groups, false);
    prefs.setGuideFullVideo(true);
    await tester.pumpAndSettle();
    verify(tabs, true);
    verify(groups, true);
    // Both focused chrome and idle rows keep the same see-through finish.
    Focus.of(tester.element(find.text('Test group'))).requestFocus();
    await tester.pumpAndSettle();
    verify(groups, true);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('guide transparency updates backgrounds without replacing focus',
      (tester) async {
    await pumpHome(tester, const Size(1280, 720),
        television: true, refined: true);
    final tabs = find
        .byWidgetPredicate((w) => w.runtimeType.toString() == '_SelectableRow')
        .first;
    final state = tester.state(tabs);
    final focus = FocusManager.instance.primaryFocus;
    final prefs =
        tester.element(find.byType(TvHomeScreen)).read<AppPreferences>();
    final scrims = find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.child is RefinedFinishBackdrop);
    expect(scrims, findsAtLeast(2));

    void verify(double alpha) {
      for (final box in tester.widgetList<DecoratedBox>(scrims)) {
        expect((box.decoration as BoxDecoration).color!.a,
            closeTo(alpha, 0.00001));
      }
      expect(tester.state(tabs), same(state));
      expect(FocusManager.instance.primaryFocus, same(focus));
    }

    verify(0.55);
    for (final percent in [75, 0, 100]) {
      prefs.setGuideTransparency(percent);
      await tester.pumpAndSettle();
      verify(1 - percent / 100);
    }
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'picking an unbuilt movie group materializes and focuses its poster',
      (tester) async {
    await pumpHome(tester, const Size(1280, 720),
        television: true, movies: true);
    // Movies: On Demand's default (its choices fold in the column).
    await tester.tap(find.text('On Demand'));
    await tester.pumpAndSettle();
    final group = find.text('Movie group 5');
    await tester.ensureVisible(group);
    await tester.tap(group);
    await tester.pumpAndSettle();
    final primary = FocusManager.instance.primaryFocus;
    expect(primary, isNot(isA<FocusScopeNode>()));
    expect(FocusScope.of(primary!.context!).debugLabel, 'tv-col2');
    expect(find.text('Film 5'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cold focus loss recovers a concrete TV tab selector',
      (tester) async {
    await pumpHome(tester, const Size(1280, 720), television: true);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-tab-TV');
    expect(tester.takeException(), isNull);
  });

  testWidgets('return from Media Hub focuses TV with the guide closed',
      (tester) async {
    await pumpHome(tester, const Size(1280, 720), television: true);
    await tester.tap(find.text('Media Hub'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-tab-TV');
    expect(find.byType(TvHomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty movie carousel keeps a real group selector',
      (tester) async {
    await pumpHome(tester, const Size(1280, 720), television: true);
    // Movies: On Demand's default (its choices fold in the column).
    await tester.tap(find.text('On Demand'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    expect(tester.takeException(), isNull);
  });

  for (final size in [
    const Size(720, 720),
    const Size(840, 960),
    const Size(1024, 600)
  ]) {
    testWidgets('wide non-TV guide has working Back at $size', (tester) async {
      await pumpHome(tester, size);
      expect(find.byTooltip('Back'), findsNothing);
      await tester.tap(find.text('Test group'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      // First Back opens groups; second opens tabs, without exiting.
      expect(find.byTooltip('Back'), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back'), findsNothing);
      expect(find.byType(TvHomeScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
        variant: const TargetPlatformVariant(
            {TargetPlatform.android, TargetPlatform.windows}));
  }

  for (final systemBack in [false, true]) {
    testWidgets(
        '${systemBack ? 'System' : 'Touch'} Back reopens columns when focus cannot move during resize',
        (tester) async {
      await pumpHome(tester, const Size(840, 960));
      await tester.tap(find.text('Test group'));
      await tester.pumpAndSettle();
      final columns = tester
          .widgetList<FocusScope>(find.byType(FocusScope))
          .map((w) => w.focusNode)
          .whereType<FocusScopeNode>()
          .where((n) => n.debugLabel == 'tv-col1' || n.debugLabel == 'tv-tabs')
          .toList();
      expect(columns, hasLength(2));
      // Touch navigation must work even while the newly laid-out column
      // cannot accept focus (for example during fold/unfold reparenting).
      for (final node in columns) {
        node.canRequestFocus = false;
      }
      await tester.pump();
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.text('Test group').hitTestable(), findsNothing);
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip('Back'));
      }
      await tester.pumpAndSettle();
      expect(find.text('Test group').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byTooltip('Back'));
      }
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back'), findsNothing);
      expect(find.byType(TvHomeScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('compact portrait retains its existing single back arrow',
      (tester) async {
    await pumpHome(tester, const Size(400, 850));
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_back), findsNothing);
    expect(find.byType(TvHomeScreen), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('folding and unfolding keeps a way back from the guide',
      (tester) async {
    await pumpHome(tester, const Size(840, 960));
    await tester.tap(find.text('Test group'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back'), findsOneWidget);
    tester.view.physicalSize = const Size(400, 850);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing);
    tester.view.physicalSize = const Size(840, 960);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Test group').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'expanded Timeline uses full height, persists and keeps guide state and Back',
      (tester) async {
    await pumpHome(tester, const Size(1920, 1080));
    await tester.tap(find.text('Test group'));
    await tester.pumpAndSettle();
    final guide = find
        .byWidgetPredicate((w) => w.runtimeType.toString() == '_TimelineGuide');
    final originalState = tester.state(guide);
    final collapsedHeight = tester.getSize(guide).height;
    final context = tester.element(find.byType(TvHomeScreen));
    final prefs = context.read<AppPreferences>();
    expect(prefs.guideExpanded, isFalse);
    prefs.setGuideExpanded(true);
    await tester.pumpAndSettle();
    expect(tester.getSize(guide).height, greaterThan(collapsedHeight * 1.8));
    expect(tester.state(guide), same(originalState));
    final restored = AppPreferences(context.read<StorageService>());
    await restored.init();
    expect(restored.guideExpanded, isTrue);
    restored.dispose();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Test group').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('real TV keeps remote navigation without a header back button',
      (tester) async {
    await pumpHome(tester, const Size(1920, 1080), television: true);
    await tester.tap(find.text('Test group'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
