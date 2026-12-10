
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/player_controls.dart';
import 'package:nox_iptv/widgets/player_pill.dart';
import 'package:nox_iptv/widgets/phone_pill_bar.dart';

// Phones / tablets: the full-screen player in the iPhone player's look
// (owner, 2026-11-09). The bar keeps the seek bar with both times, the
// badges and the buttons; the title moved to the top bar and play/pause
// +-10 to the middle of the picture (PlayerTouchTransport).

class _Controller extends VideoPlayerHdrController {
  _Controller() : super.networkUrl(Uri.parse('https://example.com/movie')) {
    value = const VideoPlayerHdrValue(
        duration: Duration(hours: 2, minutes: 25),
        position: Duration(minutes: 5),
        isInitialized: true,
        size: Size(1920, 1080));
  }
  @override
  bool isVideoTrackSupportAvailable() => false;
  @override
  bool isAudioTrackSupportAvailable() => false;
}

void main() {
  Future<void> pump(WidgetTester tester, Size size, Widget child) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: AppPreferences(storage),
      child: MaterialApp(home: Scaffold(body: child)),
    ));
  }

  Widget bar() => Align(
        alignment: Alignment.bottomCenter,
        child: PlayerControls(
          insetForSystemBars: true,
          touchLayout: true,
          controller: _Controller(),
          title: 'Spider-Man: Brand New Day',
          channelId: 'c',
          isLive: false,
          isFavorite: false,
          onToggleFavorite: () {},
        ),
      );

  for (final size in const [Size(412, 900), Size(915, 412)]) {
    testWidgets('touch bar at $size: times + seek, no title or transport',
        (tester) async {
      await pump(tester, size, bar());
      expect(tester.takeException(), isNull);
      expect(find.text('Spider-Man: Brand New Day'), findsNothing);
      expect(find.byIcon(Icons.play_arrow), findsNothing);
      expect(find.byIcon(Icons.replay_10), findsNothing);
      expect(find.text('05:00'), findsOneWidget);
      expect(find.text('2:25:00'), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
      // The favourite button at full touch size, above the nav bar.
      final star = find.byIcon(Icons.star_border);
      expect(star, findsOneWidget);
      expect(tester.getSize(star).width, greaterThanOrEqualTo(24));
      expect(tester.getBottomLeft(star).dy, lessThan(size.height - 48));
    });
  }

  testWidgets('middle transport: -10 / play / +10 on a movie, play on live',
      (tester) async {
    await pump(
        tester,
        const Size(915, 412),
        Center(
            child: PlayerTouchTransport(
                controller: _Controller(), isLive: false)));
    expect(find.byIcon(Icons.replay_10), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    expect(find.byIcon(Icons.forward_10), findsOneWidget);
    expect(tester.getSize(find.byIcon(Icons.play_arrow)).width, 48);

    await pump(
        tester,
        const Size(915, 412),
        Center(
            child:
                PlayerTouchTransport(controller: _Controller(), isLive: true)));
    expect(find.byIcon(Icons.replay_10), findsNothing);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
  });

  // Owner, 2026-11-29 (phone, landscape): Data pool on, no way to open it -
  // a remote reaches it from the options row's Stream info, a phone had none.
  testWidgets('touch bar: Stream info opens the Data pool card',
      (tester) async {
    var opened = 0;
    await pump(
        tester,
        const Size(915, 412),
        Align(
          alignment: Alignment.bottomCenter,
          child: PlayerControls(
            insetForSystemBars: true,
            touchLayout: true,
            controller: _Controller(),
            title: 'Transporter 3',
            channelId: 'c',
            isLive: false,
            onStreamInfo: () => opened++,
          ),
        ));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.analytics_outlined));
    expect(opened, 1);

    // Data pool display off: PlayerScreen passes nothing, no button.
    await pump(tester, const Size(915, 412), bar());
    expect(find.byIcon(Icons.analytics_outlined), findsNothing);
  });

  // Owner, 2026-11-29: the bottom buttons in the main tabs' pill; More (and
  // Audio & subtitles) swap the pill for their own, Back returns.
  group('player pill', () {
    late PlaybackService playback;

    var overlayToggles = 0;
    Widget movieBar({bool active = true, bool overlay = false}) =>
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: playback),
          ],
          child: Align(
            alignment: Alignment.bottomCenter,
            child: PlayerControls(
              insetForSystemBars: true,
              touchLayout: true,
              showActions: true,
              active: active,
              controller: _Controller(),
              title: 'Marshals',
              channelId: 'c',
              isLive: false,
              isFavorite: true,
              onToggleFavorite: () {},
              onToggleMore: () {},
              onNext: () {},
              onPrevious: () {},
              onStreamInfo: () {},
              onToggleDataOverlay: overlay ? () => overlayToggles++ : null,
            ),
          ),
        );

    Future<void> pumpBar(WidgetTester tester, Size size,
        {bool active = true, bool overlay = false}) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      playback =
          PlaybackService(storage, PlaylistManager(storage, CatalogDatabase()));
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: AppPreferences(storage)),
        ],
        child: MaterialApp(
            home: Scaffold(body: movieBar(active: active, overlay: overlay))),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> rebuild(WidgetTester tester, {required bool active}) async {
      final storage = StorageService();
      await storage.init();
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: AppPreferences(storage)),
        ],
        child: MaterialApp(home: Scaffold(body: movieBar(active: active))),
      ));
      await tester.pumpAndSettle();
    }

    for (final size in const [Size(412, 900), Size(915, 412)]) {
      testWidgets('movie at $size: first pill, More and Audio swap it',
          (tester) async {
        await pumpBar(tester, size);
        expect(tester.takeException(), isNull);
        for (final label in const [
          'Favourite',
          'Next episode',
          'Audio & subtitles',
          'Info',
          'More'
        ]) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        // A favourite: the gold star.
        expect(
            tester.widget<Icon>(find.byIcon(Icons.star)).color, Colors.amber);
        expect(find.text('Previous episode'), findsNothing);

        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
        expect(find.text('Back'), findsOneWidget);
        expect(find.text('Previous episode'), findsOneWidget);
        expect(find.text('Skip'), findsOneWidget);
        expect(find.text('Favourite'), findsNothing);

        await tester.tap(find.text('Back'));
        await tester.pumpAndSettle();
        expect(find.text('Favourite'), findsOneWidget);
        expect(find.text('Back'), findsNothing);

        await tester.tap(find.text('Audio & subtitles'));
        await tester.pumpAndSettle();
        expect(find.text('Audio sync'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    // Owner, 2026-11-29: a Hide / Show overlay button, only while Settings >
    // Data pool overlay is on (the caller passes it then).
    testWidgets("More has Hide overlay while the overlay's switch is on",
        (tester) async {
      overlayToggles = 0;
      await pumpBar(tester, const Size(412, 900), overlay: true);
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hide overlay'));
      await tester.pumpAndSettle();
      expect(overlayToggles, 1);

      await tester.pumpWidget(const SizedBox());
      await pumpBar(tester, const Size(412, 900));
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Hide overlay'), findsNothing,
          reason: 'no button while the switch is off');
    });

    // cillfog, 2026-11-29 (phone in portrait): the gap after More was
    // smaller than the one before Favourite: five 70 px slots didn't fit
    // and the scroll cut the last one.
    testWidgets('a narrow phone: the first pill fits, even gaps at both ends',
        (tester) async {
      await pumpBar(tester, const Size(340, 760));
      expect(tester.takeException(), isNull);
      final shell = tester.getRect(find.byType(PhonePillShell));
      Rect slot(String label) => tester.getRect(find
          .ancestor(of: find.text(label), matching: find.byType(PhonePillSlot))
          .first);
      final first = slot('Favourite'), last = slot('More');
      expect(first.left, greaterThanOrEqualTo(shell.left));
      expect(last.right, lessThanOrEqualTo(shell.right));
      expect(((first.left - shell.left) - (shell.right - last.right)).abs(),
          lessThan(2));
      expect(last.width, greaterThanOrEqualTo(PlayerPill.minSlotWidth));
      // A wide screen: wider slots.
      await pumpBar(tester, const Size(915, 412));
      expect(slot('More').width, PlayerPill.wideSlotWidth);
    });

    // Owner, 2026-11-29 (phone on its side): "the pill could be more
    // centered or take up more space".
    testWidgets('a phone on its side: the pill in the middle, wider slots',
        (tester) async {
      await pumpBar(tester, const Size(915, 412));
      expect(tester.takeException(), isNull);
      final shell = tester.getRect(find.byType(PhonePillShell));
      expect((shell.center.dx - 915 / 2).abs(), lessThan(8));
      expect(shell.width, greaterThan(915 * 0.4));
    });

    testWidgets('the first pill is back once the controls hide',
        (tester) async {
      await pumpBar(tester, const Size(915, 412));
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Back'), findsOneWidget);
      await rebuild(tester, active: false);
      await rebuild(tester, active: true);
      expect(find.text('Back'), findsNothing);
      expect(find.text('Favourite'), findsOneWidget);
    });
  });

  testWidgets('TV keeps the one-row bar with the title and transport',
      (tester) async {
    await pump(
        tester,
        const Size(1280, 720),
        Align(
          alignment: Alignment.bottomCenter,
          child: PlayerControls(
            controller: _Controller(),
            title: 'Spider-Man: Brand New Day',
            channelId: 'c',
            isLive: false,
          ),
        ));
    expect(find.text('Spider-Man: Brand New Day'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
  });
}
