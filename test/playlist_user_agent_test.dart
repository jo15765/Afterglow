
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/settings/playlist_manager_screen.dart';
import 'package:nox_iptv/services/aether/aether_player.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/catchup_session.dart';
import 'package:nox_iptv/services/desktop_stream_setup.dart';
import 'package:nox_iptv/services/external_player.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/player_user_agent.dart';
import 'package:nox_iptv/services/playlist_dns.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_user_agent.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_merge.dart';
import 'package:nox_iptv/services/xtream_switch.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/native_video_hole.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_android/video_player_android.dart';

import 'catchup_back_to_now_test.dart' show CuPlaylist, CuStorage, FakePlayer;

/// Discord suggestion "Custom useragent support" (MattTheTekie, 2026-12-07):
/// some providers only play, or only play without ads, in apps they know.
/// Settings > Playlist Manager > a playlist > User agent: Default / an app /
/// Custom, saved on the playlist, used for everything that talks to its
/// provider. Order: a channel's own (M3U) > the playlist's > the app's.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PlaylistProfile profile(
          {String id = 'p',
          String mode = 'xtream',
          String? preset,
          String? custom}) =>
      PlaylistProfile(
        id: id,
        name: 'Home',
        mode: mode,
        xtreamServer: mode == 'xtream' ? 'http://panel.example:8080' : null,
        xtreamUsername: mode == 'xtream' ? 'u' : null,
        xtreamPassword: mode == 'xtream' ? 'pw' : null,
        m3uUrl: mode == 'm3u'
            ? 'http://panel.example:8080/get.php?username=u&password=pw&type=m3u_plus'
            : null,
        sortOrder: 0,
        createdAt: DateTime.utc(2026, 12, 7),
        userAgentPreset: preset,
        userAgentCustom: custom,
      );

  Channel channel(
          {String playlistId = 'p',
          String raw = 'xt_live_1',
          Map<String, String>? headers}) =>
      Channel(
        id: '$playlistId::$raw',
        rawId: raw,
        playlistId: playlistId,
        name: 'TSN 1',
        group: 'Sports',
        url: 'http://panel.example:8080/live/u/pw/1.ts',
        playlistHeaders: headers ?? const {},
      );

  final tivimate = UserAgentPreset.tivimate.agent;

  tearDown(() {
    PlaylistUserAgent.instance.debugReset();
    PlaylistDns.instance.debugReset();
  });

  group('PlaylistProfile', () {
    test('a preset and a custom text survive toJson / fromJson', () {
      for (final p in [
        profile(preset: 'tivimate'),
        profile(preset: 'custom', custom: 'MyBox/1.0'),
      ]) {
        final back = PlaylistProfile.fromJson(
            jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
        expect(back.userAgentPreset, p.userAgentPreset);
        expect(back.userAgentCustom, p.userAgentCustom);
        expect(PlaylistUserAgent.of(back), PlaylistUserAgent.of(p));
      }
      expect(
          PlaylistUserAgent.of(profile(preset: 'custom', custom: 'MyBox/1.0')),
          'MyBox/1.0');
      expect(PlaylistUserAgent.of(profile(preset: 'tivimate')), tivimate);
    });

    test(
        'Default writes no new key: the JSON an older build reads is unchanged',
        () {
      final json = profile().toJson();
      expect(json.containsKey('userAgentPreset'), isFalse);
      expect(json.containsKey('userAgentCustom'), isFalse);
      // An older build's list (no such keys) reads as Default.
      final old = Map<String, dynamic>.from(json)..remove('userAgentPreset');
      expect(PlaylistUserAgent.of(PlaylistProfile.fromJson(old)), isNull);
      // The new keys are plain strings beside the old ones: a reader that
      // knows only the old keys (an older build's fromJson) skips them.
      final withAgent = profile(preset: 'vlc').toJson();
      expect(withAgent['userAgentPreset'], 'vlc');
      expect(withAgent.keys.toSet().difference(json.keys.toSet()),
          {'userAgentPreset'});
    });

    test("a newer build's preset is kept and acts as Default; junk is ignored",
        () {
      final json = profile().toJson()
        ..['userAgentPreset'] = 'someNewApp'
        ..['userAgentCustom'] = 42;
      final p = PlaylistProfile.fromJson(json);
      expect(p.userAgentPreset, 'someNewApp');
      expect(p.userAgentCustom, isNull);
      expect(PlaylistUserAgent.of(p), isNull);
      expect(p.toJson()['userAgentPreset'], 'someNewApp');
    });

    test(
        'copyWith keeps the choice (Xtream switch, edits); clearUserAgent clears',
        () {
      final p = profile(preset: 'custom', custom: 'MyBox/1.0');
      final edited = p.copyWith(name: 'Renamed', mode: 'xtream');
      expect(edited.userAgentPreset, 'custom');
      expect(edited.userAgentCustom, 'MyBox/1.0');
      final cleared = p.copyWith(clearUserAgent: true);
      expect(cleared.userAgentPreset, isNull);
      expect(cleared.userAgentCustom, isNull);
    });

    test('typed text becomes one clean header line', () {
      expect(PlaylistUserAgent.clean('  A\r\nB\tC  '), 'A B C');
      expect(PlaylistUserAgent.clean('   '), isNull);
      expect(PlaylistUserAgent.clean('x' * 400)!.length,
          PlaylistUserAgent.maxLength);
      // Custom with nothing typed = Default.
      expect(PlaylistUserAgent.of(profile(preset: 'custom')), isNull);
    });
  });

  group('travels with the playlist', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('Transfer, backups and sync carry it; reading the list registers it',
        () async {
      final storage = StorageService();
      await storage.init();
      await storage.setPlaylists([profile(preset: 'smarters')]);
      PlaylistUserAgent.instance.debugReset();
      for (final exported in [
        storage.exportForTransfer(),
        storage.exportForBackup(),
        storage.exportForSync(),
      ]) {
        final v = (exported[AppConstants.keyPlaylists] as Map)['v'] as String;
        expect(jsonDecode(v)[0]['userAgentPreset'], 'smarters');
      }
      // Another device importing it.
      final values = storage.exportForTransfer();
      SharedPreferences.setMockInitialValues({});
      final other = StorageService();
      await other.init();
      await other.importForTransfer(values);
      expect(other.getPlaylists().single.userAgentPreset, 'smarters');
      expect(PlaylistUserAgent.instance.forPlaylist('p'),
          UserAgentPreset.smarters.agent);
    });

    test("sync merge takes another device's choice", () {
      String list(PlaylistProfile p) => jsonEncode([p.toJson()]);
      Map<String, Object?> tagged(String v) => {'t': 's', 'v': v};
      final before = tagged(list(profile()));
      final after = tagged(list(profile(preset: 'kodi')));
      final merged = mergeSync(
        base: SyncSnapshot({AppConstants.keyPlaylists: before}, const {}),
        local: {AppConstants.keyPlaylists: before},
        remote: SyncSnapshot({AppConstants.keyPlaylists: after},
            const {AppConstants.keyPlaylists: 100}),
        pending: const {},
      );
      final v = (merged.values[AppConstants.keyPlaylists] as Map)['v'];
      expect(jsonDecode(v as String)[0]['userAgentPreset'], 'kodi');
    });

    test('a first join that adopts the remote id keeps it', () {
      final local = {
        AppConstants.keyPlaylists: {
          't': 's',
          'v': jsonEncode([
            profile(id: 'local', preset: 'custom', custom: 'MyBox/1.0').toJson()
          ])
        },
      };
      final remote = {
        AppConstants.keyPlaylists: {
          't': 's',
          'v': jsonEncode([profile(id: 'remote').toJson()])
        },
      };
      final rows = jsonDecode(
          ((matchSyncPlaylists(local, remote)[AppConstants.keyPlaylists]
              as Map)['v'] as String)) as List;
      expect(rows.single['id'], 'remote');
      expect(rows.single['userAgentPreset'], 'custom');
      expect(rows.single['userAgentCustom'], 'MyBox/1.0');
    });

    test('an M3U switched to its Xtream login keeps it', () async {
      XtreamSwitch.debugCheck = (server, user, pass, id) async {};
      addTearDown(() => XtreamSwitch.debugCheck = null);
      final switched = await XtreamSwitch.profileFor(
          profile(mode: 'm3u', preset: 'tivimate'),
          followRedirects: false);
      expect(switched!.isXtream, isTrue);
      expect(switched.userAgentPreset, 'tivimate');
    });
  });

  group('order: channel > playlist > app', () {
    setUp(() => PlaylistUserAgent.instance
        .notePlaylists([profile(preset: 'tivimate'), profile(id: 'q')]));

    test('the registry knows each playlist and its servers', () {
      final ua = PlaylistUserAgent.instance;
      expect(ua.forPlaylist('p'), tivimate);
      expect(ua.forPlaylist('q'), isNull);
      expect(ua.forPlaylist('archive'), isNull);
      expect(ua.headersFor('p'), {'User-Agent': tivimate});
      // The provider's own guide (its server) vs a free guide elsewhere.
      expect(
          ua.forUrl(
              'http://panel.example:8080/xmltv.php?username=u&password=pw'),
          tivimate);
      expect(ua.forUrl('https://epg.example.org/guide.xml.gz'), isNull);
    });

    test("a channel's own User-Agent wins, any case", () {
      final ua = PlaylistUserAgent.instance;
      expect(ua.channelHeaders(channel()), {'User-Agent': tivimate});
      expect(ua.channelHeaders(channel(headers: {'User-Agent': 'Own/1'})),
          {'User-Agent': 'Own/1'});
      expect(PlaylistUserAgent.withAgent({'user-agent': 'Own/1'}, tivimate),
          {'user-agent': 'Own/1'});
      expect(ua.channelHeaders(channel(playlistId: 'q')), isEmpty);
    });

    test('Android players: every stream header map carries it', () {
      final dns = PlaylistDns.instance;
      expect(dns.streamHeaders(channel())['User-Agent'], tivimate);
      expect(
          dns.streamHeaders(
              channel(headers: {'User-Agent': 'Own/1'}))['User-Agent'],
          'Own/1');
      // No choice: no header, the player's default (PlayerUserAgent).
      expect(dns.streamHeaders(channel(playlistId: 'q')), isEmpty);
    });

    test('a native channel change sends the header agent as its agent',
        () async {
      AndroidVideoPlayer.defaultUserAgent =
          PlayerUserAgent.forVersion('1.0.76');
      addTearDown(() => AndroidVideoPlayer.defaultUserAgent = 'ExoPlayer');
      final sent = <Map<Object?, Object?>>[];
      const surface = MethodChannel('vespertv/native_surface');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(surface, (call) async {
        sent.add(call.arguments as Map<Object?, Object?>);
        return {'accepted': true};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(surface, null));
      await NativeVideoSurface.replaceLive(3, channel().url,
          hls: false, headers: PlaylistDns.instance.streamHeaders(channel()));
      await NativeVideoSurface.replaceLive(3, channel().url,
          hls: false,
          headers:
              PlaylistDns.instance.streamHeaders(channel(playlistId: 'q')));
      expect(sent[0]['userAgent'], tivimate);
      expect(sent[1]['userAgent'],
          'AfterglowTV/1.0.76 (Linux; Android) ExoPlayerLib/1.9.2');
    });

    testWidgets('Android first play opens the player with it', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = CuStorage();
      await storage.init();
      final playlist = CuPlaylist(storage);
      final opened = <Map<String, String>>[];
      final playback = PlaybackService(storage, playlist)
        ..createController =
            (url, {closedCaptionFile, httpHeaders = const {}}) {
          opened.add(httpHeaders);
          return FakePlayer(url, []);
        };
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]));
      messenger.setMockMethodCallHandler(
          const MethodChannel('vespertv/stats'), (call) async => null);
      // StorageService.init read the (empty) list: register ours again.
      PlaylistUserAgent.instance
          .notePlaylists([profile(preset: 'tivimate'), profile(id: 'q')]);
      await playback.play(channel());
      await tester.pump(const Duration(milliseconds: 300));
      await playback
          .play(channel(raw: 'xt_live_2', headers: {'User-Agent': 'Own/1'}));
      await tester.pump(const Duration(milliseconds: 300));
      expect(opened.first['User-Agent'], tivimate);
      expect(opened.last['User-Agent'], 'Own/1');
      await playback.stop();
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      playlist.dispose();
    });

    test('mpv / AetherEngine (Apple TV, iPhone, computers) send it', () async {
      const plugin = MethodChannel('vesper/aether');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final opens = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(plugin, (call) async {
        if (call.method == 'open') {
          opens.add(call.arguments as Map<Object?, Object?>);
        }
        return {'ok': true};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(plugin, null));
      final player = Player(platformPlayer: AetherPlayer(tag: 'ua'));
      addTearDown(player.dispose);
      await openDesktopStream(player, channel(), play: false);
      await openDesktopStream(player, channel(headers: {'User-Agent': 'Own/1'}),
          play: false);
      await openDesktopStream(player, channel(playlistId: 'q'), play: false);
      expect(opens.map((o) => (o['headers'] as Map)['User-Agent']),
          [tivimate, 'Own/1', kDesktopStreamUserAgent]);
    });

    test('MX Player gets it; the default stays the player\'s', () {
      expect(ExternalPlayer.headersFor(channel())['User-Agent'], tivimate);
      expect(
          ExternalPlayer.headersFor(
              channel(headers: {'User-Agent': 'Own/1'}))['User-Agent'],
          'Own/1');
      expect(
          ExternalPlayer.headersFor(channel(playlistId: 'q'),
              userAgent: 'App/1')['User-Agent'],
          'App/1');
    });

    test("catch-up keeps the channel's own and the playlist's", () {
      final own = CatchupSession.channelFor(
          channel(headers: {'User-Agent': 'Own/1'}),
          DateTime.utc(2026, 12, 7, 18),
          'http://panel.example:8080/timeshift/u/pw/60/2026-12-07:18-00/1.ts');
      expect(own.httpHeaders, {'User-Agent': 'Own/1'});
      final plain = CatchupSession.channelFor(channel(),
          DateTime.utc(2026, 12, 7, 18), 'http://panel.example:8080/x.ts');
      expect(plain.playlistId, 'p');
      expect(PlaylistUserAgent.instance.channelHeaders(plain),
          {'User-Agent': tivimate});
    });

    test('Send log names each playlist with a choice, not the others', () {
      expect(PlaylistUserAgent.instance.describe(),
          ['User agent: "Home" = TiviMate · $tivimate']);
    });
  });

  group('Settings > Playlist Manager > User agent', () {
    Future<_Manager> pump(WidgetTester tester, PlaylistProfile p) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final manager = _Manager(p);
      final prefs = AppPreferences(StorageService())
        ..layoutMode = 'auto'
        ..palette = AppConstants.cyberpunkPalettes.first;
      await tester.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider<PlaylistManager>.value(value: manager),
            ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ],
          child: MaterialApp(
              home: Scaffold(
                  body: Consumer<PlaylistManager>(
                      builder: (context, m, _) => PlaylistUserAgentChoice(
                          profile: m.profiles.single))))));
      await tester.pumpAndSettle();
      return manager;
    }

    Future<void> pick(WidgetTester tester, String label) async {
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    testWidgets('a preset is saved on the playlist and shown', (tester) async {
      final manager = await pump(tester, profile());
      expect(find.text('Default'), findsOneWidget);
      expect(find.textContaining('Sends:'), findsNothing);
      await pick(tester, 'TiviMate');
      expect(manager.saved.single.userAgentPreset, 'tivimate');
      expect(find.text('Sends: $tivimate'), findsOneWidget);
      await pick(tester, 'Default');
      expect(manager.saved.last.userAgentPreset, isNull);
      expect(find.textContaining('Sends:'), findsNothing);
    });

    testWidgets('Custom asks for the text; Cancel keeps the old choice',
        (tester) async {
      final manager = await pump(tester, profile(preset: 'vlc'));
      await pick(tester, 'Custom');
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(manager.saved, isEmpty);
      expect(find.text('VLC'), findsOneWidget);

      await pick(tester, 'Custom');
      await tester.enterText(find.byType(TextField), 'MyBox/2.0 (Android 12)');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(manager.saved.single.userAgentPreset, 'custom');
      expect(manager.saved.single.userAgentCustom, 'MyBox/2.0 (Android 12)');
      expect(find.text('Sends: MyBox/2.0 (Android 12)'), findsOneWidget);
      // Edit… opens the same dialog with the text in it.
      await tester.tap(find.text('Edit…'));
      await tester.pumpAndSettle();
      expect(find.text('MyBox/2.0 (Android 12)'), findsWidgets);
    });
  });
}

class _Manager extends PlaylistManager {
  _Manager(PlaylistProfile p)
      : _profile = p,
        super(StorageService(), CatalogDatabase());

  PlaylistProfile _profile;
  final saved = <PlaylistProfile>[];

  @override
  List<PlaylistProfile> get profiles => [_profile];

  @override
  Future<void> updatePlaylist(PlaylistProfile profile) async {
    saved.add(profile);
    _profile = profile;
    notifyListeners();
  }
}
