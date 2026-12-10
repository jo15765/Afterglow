import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/stream_drm.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/external_player.dart';
import 'package:nox_iptv/services/remote_buttons.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Channel _ch(String raw,
        {String url = 'http://provider.example/live/u/p/1.ts',
        bool onDemand = false,
        Map<String, String> headers = const {}}) =>
    Channel(
      id: 'pl::$raw',
      rawId: raw,
      playlistId: 'pl',
      name: 'Name $raw',
      group: 'Group',
      url: url,
      onDemand: onDemand,
      playlistHeaders: headers,
    );

final _live = _ch('tsn1.ca');
final _movie =
    _ch('xt_vod_42', url: 'http://provider.example/movie/u/p/42.mkv');
final _episode =
    _ch('xt_ep_7', url: 'http://provider.example/series/u/p/7.mp4');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final player = ExternalPlayer.instance;
  late StorageService storage;
  late List<MethodCall> calls;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    calls = [];
    player.reset();
    ExternalPlayer.onAndroid = () => true;
    TopNotice.current.value = null;
    await L10n.apply('en');
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(ExternalPlayer.methodChannel, null);
    player.reset();
  });

  /// The Kotlin side: [check] / [open] answers (a throw = its error).
  void mockBridge(
      {Object? Function(MethodCall call)? check,
      Object? Function(MethodCall call)? open,
      Object? Function(MethodCall call)? apps}) {
    messenger.setMockMethodCallHandler(ExternalPlayer.methodChannel,
        (call) async {
      calls.add(call);
      return switch (call.method) {
        'check' => check?.call(call),
        'open' => open?.call(call),
        'apps' => apps?.call(call),
        _ => null,
      };
    });
  }

  group('which plays go to another app', () {
    bool handled(Channel c, ExternalPlayerMode mode, {bool android = true}) =>
        ExternalPlayer.shouldHandle(c, mode, android: android);

    test('live channels follow Live TV / Everything', () {
      expect(handled(_live, ExternalPlayerMode.live), isTrue);
      expect(handled(_live, ExternalPlayerMode.all), isTrue);
      expect(handled(_live, ExternalPlayerMode.vod), isFalse);
      expect(handled(_live, ExternalPlayerMode.off), isFalse);
    });

    test('movies and episodes follow Movies & episodes / Everything', () {
      for (final c in [
        _movie,
        _episode,
        // M3U movie: an ordinary tvg-id, typed by its group.
        _ch('ch_12', url: 'http://m3u.example/film.mp4', onDemand: true),
        // Media Hub title.
        _ch('arc_vod_tt123', url: 'https://debrid.example/file.mkv'),
      ]) {
        expect(handled(c, ExternalPlayerMode.vod), isTrue, reason: c.rawId);
        expect(handled(c, ExternalPlayerMode.all), isTrue, reason: c.rawId);
        expect(handled(c, ExternalPlayerMode.live), isFalse, reason: c.rawId);
      }
    });

    test('catch-up and Media Hub Live TV count as Live TV', () {
      final catchup = _ch('${Channel.catchupPrefix}tsn1_123',
          url:
              'http://provider.example/timeshift/u/p/60/2026-12-03:20-00/1.ts');
      expect(ExternalPlayer.kindOf(catchup), ExternalPlayKind.live);
      // Its link comes when it plays.
      final hubLive = _ch('hublive_abc', url: '');
      expect(ExternalPlayer.kindOf(hubLive), ExternalPlayKind.live);
      expect(handled(hubLive, ExternalPlayerMode.live), isTrue);
    });

    test('DRM, trailers, recordings and local files always play here', () {
      final drm = _ch('rtp1',
          url: 'https://rtp.example/live.mpd',
          headers: {StreamDrm.headerKey: '{"system":"clearkey"}'});
      final trailer =
          Channel.trailer(title: 'Trailer', url: 'https://cdn.example/t.mp4');
      final recording = _ch('${Channel.recordingPrefix}9',
          url: '/storage/emulated/0/Movies/Afterglow TV/game.ts');
      final download = _ch('xt_vod_5', url: '/data/user/0/app/files/movie.mkv');
      final fileUri = _ch('xt_vod_6', url: 'file:///sdcard/movie.mkv');
      final usenet = _ch('arc_vod_tt9', url: 'http://127.0.0.1:41234/stream/1');
      final noLink = _ch('xt_vod_7', url: '');
      for (final c in [
        drm,
        trailer,
        recording,
        download,
        fileUri,
        usenet,
        noLink
      ]) {
        expect(ExternalPlayer.kindOf(c), isNull, reason: c.rawId);
        expect(handled(c, ExternalPlayerMode.all), isFalse, reason: c.rawId);
      }
    });

    test('never off Android', () {
      expect(handled(_live, ExternalPlayerMode.all, android: false), isFalse);
      expect(handled(_movie, ExternalPlayerMode.all, android: false), isFalse);
    });

    test('Live TV taken = no full-screen resume at launch', () async {
      expect(ExternalPlayer.takesLiveTv(storage), isFalse);
      await storage.setExternalPlayerMode('vod');
      expect(ExternalPlayer.takesLiveTv(storage), isFalse);
      await storage.setExternalPlayerMode('live');
      expect(ExternalPlayer.takesLiveTv(storage), isTrue);
      ExternalPlayer.onAndroid = () => false;
      expect(ExternalPlayer.takesLiveTv(storage), isFalse);
    });
  });

  test('headers: the playlist\'s, no DRM entry, Afterglow TV\'s User-Agent', () {
    final c = _ch('a', headers: {
      'Referer': 'https://site.example/',
      StreamDrm.headerKey: '{"system":"clearkey"}',
    });
    expect(ExternalPlayer.headersFor(c, userAgent: 'Afterglow TV/1.0'), {
      'Referer': 'https://site.example/',
      'User-Agent': 'Afterglow TV/1.0',
    });
    // The channel's own agent wins, whatever its case.
    final own = _ch('b', headers: {'user-agent': 'Provider/2'});
    expect(ExternalPlayer.headersFor(own, userAgent: 'Afterglow TV/1.0'),
        {'user-agent': 'Provider/2'});
  });

  group('settings storage', () {
    test('off and never set by default; Ask each time is a choice', () async {
      expect(storage.getExternalPlayerMode(), 'off');
      expect(storage.getExternalPlayerApp(), isNull);
      expect(storage.externalPlayerAppChosen(), isFalse);
      await storage.setExternalPlayerMode('all');
      await storage.setExternalPlayerApp('org.videolan.vlc', label: 'VLC');
      expect(storage.getExternalPlayerMode(), 'all');
      expect(storage.getExternalPlayerApp(), 'org.videolan.vlc');
      expect(storage.getExternalPlayerAppLabel(), 'VLC');
      expect(storage.externalPlayerAppChosen(), isTrue);
      // Ask each time: chosen, no app name.
      await storage.setExternalPlayerApp('');
      expect(storage.getExternalPlayerApp(), isNull);
      expect(storage.getExternalPlayerAppLabel(), isNull);
      expect(storage.externalPlayerAppChosen(), isTrue);
      // Back to never set.
      await storage.setExternalPlayerApp(null);
      expect(storage.externalPlayerAppChosen(), isFalse);
    });

    test('never transferred or synced; a backup keeps it', () async {
      await storage.setExternalPlayerMode('live');
      await storage.setExternalPlayerApp('com.mxtech.videoplayer.ad',
          label: 'MX Player');
      const keys = [
        AppConstants.keyExternalPlayerMode,
        AppConstants.keyExternalPlayerApp,
        AppConstants.keyExternalPlayerAppLabel,
      ];
      final transfer = storage.exportForTransfer();
      final sync = storage.exportForSync();
      final backup = storage.exportForBackup();
      for (final key in keys) {
        expect(transfer.containsKey(key), isFalse, reason: key);
        expect(sync.containsKey(key), isFalse, reason: key);
        expect(backup.containsKey(key), isTrue, reason: key);
      }
    });
  });

  group('hand-off', () {
    test('setting off, not attached or not Android: nothing is asked',
        () async {
      mockBridge(check: (_) => null, open: (_) => {'code': -1});
      expect(await player.handOff(_live), isFalse);
      player.attach(storage, null);
      expect(await player.handOff(_live), isFalse);
      await storage.setExternalPlayerMode('vod');
      expect(await player.handOff(_live), isFalse);
      await storage.setExternalPlayerMode('all');
      ExternalPlayer.onAndroid = () => false;
      expect(await player.handOff(_live), isFalse);
      expect(calls, isEmpty);
    });

    test('a DRM channel plays here without asking Android', () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('all');
      mockBridge(check: (_) => null, open: (_) => {'code': -1});
      final drm = _ch('rtp1',
          url: 'https://rtp.example/live.mpd',
          headers: {StreamDrm.headerKey: '{"system":"clearkey"}'});
      expect(await player.handOff(drm), isFalse);
      expect(calls, isEmpty);
    });

    test('the picked app is gone: Afterglow TV plays it, with a notice', () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('live');
      await storage.setExternalPlayerApp('org.videolan.vlc', label: 'VLC');
      mockBridge(
          check: (_) => throw PlatformException(code: 'APP_GONE'),
          open: (_) => {'code': -1});
      expect(await player.handOff(_live), isFalse);
      expect(calls.map((c) => c.method), ['check']);
      expect(calls.single.arguments,
          {'url': _live.url, 'package': 'org.videolan.vlc'});
      expect(TopNotice.current.value?.text,
          'VLC is not installed any more. Playing in Afterglow TV.');
    });

    test('no app opens it (Ask each time) or the launch fails: fallback',
        () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('all');
      mockBridge(check: (_) => throw PlatformException(code: 'NO_APP'));
      expect(await player.handOff(_movie), isFalse);
      expect(TopNotice.current.value?.text,
          'No other app can play this. Playing in Afterglow TV.');

      TopNotice.current.value = null;
      calls.clear();
      mockBridge(
          check: (_) => null,
          open: (_) => throw PlatformException(code: 'CANT_OPEN'));
      expect(await player.handOff(_movie), isFalse);
      expect(calls.map((c) => c.method), ['check', 'open']);
      expect(TopNotice.current.value, isNotNull);
    });

    test('a build without the bridge plays here, no notice', () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('all');
      // No handler at all = MissingPluginException.
      expect(await player.handOff(_live), isFalse);
      expect(TopNotice.current.value, isNull);
    });

    test('a movie opens at its place and saves where the app stopped',
        () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('vod');
      await storage.setExternalPlayerApp('org.videolan.vlc', label: 'VLC');
      await storage.setLastPosition(_movie.id, 60000);
      mockBridge(
          check: (_) => null,
          // VLC: extra_position / extra_duration, read into one shape.
          open: (_) => {'code': -1, 'position': 125000, 'duration': 5400000});
      expect(await player.handOff(_movie), isTrue);
      final open = calls.last;
      expect(open.method, 'open');
      final args = Map<String, Object?>.from(open.arguments as Map);
      expect(args['url'], _movie.url);
      expect(args['title'], _movie.name);
      expect(args['package'], 'org.videolan.vlc');
      expect(args['position'], 60000);
      expect((args['headers'] as Map).containsKey('User-Agent'), isTrue);
      expect(storage.getLastPosition(_movie.id), 125000);
      expect(storage.getLastDuration(_movie.id), 5400000);
    });

    test('MX Player at the end (no position) = watched; a 0 never wipes',
        () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('all');
      await storage.setLastDuration(_episode.id, 2400000);
      mockBridge(
          check: (_) => null,
          open: (_) => {'code': -1, 'endBy': 'playback_completion'});
      expect(await player.handOff(_episode), isTrue);
      expect(storage.getLastPosition(_episode.id), 2400000);
      expect(storage.isFullyWatched(_episode.id), isTrue);

      await storage.setLastPosition(_movie.id, 90000);
      mockBridge(
          check: (_) => null,
          open: (_) => {'code': -1, 'position': 0, 'duration': 0});
      expect(await player.handOff(_movie), isTrue);
      expect(storage.getLastPosition(_movie.id), 90000);
    });

    test('back without a result: nothing saved, still handled', () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('all');
      await storage.setLastPosition(_movie.id, 30000);
      mockBridge(check: (_) => null, open: (_) => null);
      expect(await player.handOff(_movie), isTrue);
      expect(storage.getLastPosition(_movie.id), 30000);
    });

    test('VLC: its place read from its session; a refusal is said once',
        () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('all');
      await storage.setExternalPlayerApp('org.videolan.vlc', label: 'VLC');
      // VlcProgressWatch followed VLC's session (no activity result).
      mockBridge(
          check: (_) => null,
          open: (_) => {
                'code': null,
                'position': 1077000,
                'duration': 5246000,
                'vlc': 'followed'
              });
      expect(await player.handOff(_movie), isTrue);
      expect(storage.getLastPosition(_movie.id), 1077000);
      expect(storage.getLastDuration(_movie.id), 5246000);
      expect(TopNotice.current.value, isNull);

      // VLC turned Afterglow TV away (no storage access): the place stays, the
      // notice says why, once; never for live channels.
      mockBridge(
          check: (_) => null, open: (_) => {'code': null, 'vlc': 'refused'});
      expect(await player.handOff(_live), isTrue);
      expect(TopNotice.current.value, isNull);
      expect(await player.handOff(_movie), isTrue);
      expect(storage.getLastPosition(_movie.id), 1077000);
      expect(TopNotice.current.value?.text, contains('storage access'));
      TopNotice.current.value = null;
      expect(await player.handOff(_movie), isTrue);
      expect(TopNotice.current.value, isNull);
    });

    test('live: no start position, the channel becomes the last one', () async {
      player.attach(storage, null);
      await storage.setExternalPlayerMode('live');
      mockBridge(check: (_) => null, open: (_) => {'code': 0});
      expect(await player.handOff(_live), isTrue);
      final args = Map<String, Object?>.from(calls.last.arguments as Map);
      expect(args['position'], 0);
      expect(args['package'], isNull);
      expect(storage.getLastChannelId(), _live.id);
    });
  });

  group('per stream (Open in external player, the player tile)', () {
    test('force ignores Off but keeps the DRM / local / Android refusals',
        () async {
      player.attach(storage, null);
      expect(storage.getExternalPlayerMode(), 'off');
      mockBridge(check: (_) => null, open: (_) => {'code': -1});
      // Off: the automatic path leaves it here...
      expect(await player.handOff(_movie), isFalse);
      expect(calls, isEmpty);
      // ...the viewer's pick goes.
      expect(await player.handOff(_movie, force: true), isTrue);
      expect(calls.map((c) => c.method), ['check', 'open']);

      calls.clear();
      final drm = _ch('rtp1',
          url: 'https://rtp.example/live.mpd',
          headers: {StreamDrm.headerKey: '{"system":"clearkey"}'});
      final file = _ch('xt_vod_5', url: '/data/user/0/app/files/movie.mkv');
      final usenet = _ch('arc_vod_tt9', url: 'http://127.0.0.1:41234/s/1');
      final trailer =
          Channel.trailer(title: 'Trailer', url: 'https://cdn.example/t.mp4');
      for (final c in [drm, file, usenet, trailer]) {
        expect(player.canOpen(c), isFalse, reason: c.rawId);
        expect(await player.handOff(c, force: true), isFalse, reason: c.rawId);
      }
      ExternalPlayer.onAndroid = () => false;
      expect(player.canOpen(_live), isFalse);
      expect(await player.handOff(_live, force: true), isFalse);
      expect(calls, isEmpty);
    });

    test('the app gone: same notice, Afterglow TV plays it', () async {
      player.attach(storage, null);
      await storage.setExternalPlayerApp('org.videolan.vlc', label: 'VLC');
      mockBridge(check: (_) => throw PlatformException(code: 'APP_GONE'));
      expect(await player.handOff(_live, force: true), isFalse);
      expect(TopNotice.current.value?.text,
          'VLC is not installed any more. Playing in Afterglow TV.');
    });

    test('the tile: from where the player was, then its place is saved',
        () async {
      player.attach(storage, null);
      await storage.setLastPosition(_episode.id, 10000);
      mockBridge(
          check: (_) => null,
          open: (_) => {'code': -1, 'position': 50000, 'duration': 60000});
      expect(
          await player.handOff(_episode,
              force: true, from: const Duration(seconds: 42)),
          isTrue);
      final args = Map<String, Object?>.from(calls.last.arguments as Map);
      expect(args['position'], 42000);
      expect(storage.getLastPosition(_episode.id), 50000);
    });

    test('the tile shows once the feature is in use, for streams it takes',
        () async {
      bool shows(Channel c) => ExternalPlayer.showsPlayerButton(c, storage);
      // Never set: no tile (Open in external player still in hold menus).
      expect(shows(_live), isFalse);
      expect(ExternalPlayer.inUse(storage), isFalse);
      // Ask each time, chosen.
      await storage.setExternalPlayerApp('');
      expect(shows(_live), isTrue);
      expect(shows(_movie), isTrue);
      // An app.
      await storage.setExternalPlayerApp('org.videolan.vlc', label: 'VLC');
      expect(shows(_episode), isTrue);
      // Automatic on, no app chosen.
      await storage.setExternalPlayerApp(null);
      await storage.setExternalPlayerMode('live');
      expect(shows(_movie), isTrue);
      // Never for a stream that stays here, never off Android.
      final drm = _ch('rtp1',
          url: 'https://rtp.example/live.mpd',
          headers: {StreamDrm.headerKey: '{"system":"clearkey"}'});
      expect(shows(drm), isFalse);
      expect(shows(_ch('rec_1', url: '/storage/rec.ts')), isFalse);
      ExternalPlayer.onAndroid = () => false;
      expect(shows(_live), isFalse);
      // The instance form reads the attached storage.
      ExternalPlayer.onAndroid = () => true;
      expect(player.showsPlayerButtonFor(_live), isFalse);
      player.attach(storage, null);
      expect(player.showsPlayerButtonFor(_live), isTrue);
    });

    test('the arrows offer "Open in external player" on Android only', () {
      expect(PlayerArrow.actions.map((a) => a.$1),
          contains('opt:external_player'));
      expect(
          PlayerArrow.optionTileOf('opt:external_player'), 'external_player');
      expect(PlayerArrow.offered('opt:external_player'), isTrue);
      expect(PlayerArrow.offered('opt:search'), isTrue);
      ExternalPlayer.onAndroid = () => false;
      expect(PlayerArrow.offered('opt:external_player'), isFalse);
      expect(PlayerArrow.offered('opt:search'), isTrue);
    });
  });

  group('settings rows', () {
    late AppPreferences prefs;
    late List<SettingsCategory> categories;

    Future<void> pump(WidgetTester tester) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(builder: (context) {
              categories =
                  SettingsCatalog(context, refresh: () {}).build().toList();
              return const SizedBox();
            }),
          ),
        ),
      ));
    }

    List<SettingsChoice> rows() => [
          for (final c in categories)
            for (final s in c.sections)
              for (final i in s.items)
                if (i is SettingsChoice && i.id.startsWith('external_player'))
                  i,
        ];

    testWidgets(
        'Player app + automatic in Playback > Player, Android only, '
        'Player app always there', (tester) async {
      await tester.runAsync(() async {
        prefs = AppPreferences(storage);
        await prefs.init();
        mockBridge(
            apps: (_) => [
                  {'package': 'org.videolan.vlc', 'label': 'VLC'},
                ]);
        await player.loadApps();
      });
      await pump(tester);
      final playback = categories.firstWhere((c) => c.id == 'playback');
      final section = playback.sections
          .firstWhere((s) => s.items.any((i) => i.id == 'external_player'));
      expect(section.title, 'Player');
      expect(
          rows().map((r) => r.id), ['external_player_app', 'external_player']);
      final app = rows().first;
      // Never set: "Not set", nothing ticked.
      expect(app.valueLabel, 'Not set');
      expect(app.options.map((o) => o.label), ['Ask each time', 'VLC']);
      expect(app.options.any((o) => o.value == app.selected), isFalse);
      final auto = rows().last;
      expect(auto.title, 'Open in the external player automatically');
      expect(auto.selected, 'off');
      expect(auto.options.map((o) => o.value), ['off', 'live', 'vod', 'all']);

      // Picking Ask each time = chosen (the player's tile shows).
      await tester.runAsync(() async {
        app.onPick('');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      expect(storage.externalPlayerAppChosen(), isTrue);
      await pump(tester);
      expect(rows().first.valueLabel, 'Ask each time');
      expect(rows().first.help, isNot(contains('storage access')));
      // Still there with automatic Off (Off = only per stream now).
      expect(rows().map((r) => r.id), contains('external_player_app'));

      // VLC chosen: its help says what VLC needs (place + sound).
      await tester.runAsync(() async {
        rows().first.onPick('org.videolan.vlc');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      await pump(tester);
      expect(rows().first.help, contains('VLC needs storage access'));
      expect(rows().first.help, contains('passthrough'));

      ExternalPlayer.onAndroid = () => false;
      await pump(tester);
      expect(rows(), isEmpty);
    });
  });

  test('the installed player apps, for Settings', () async {
    mockBridge(
        apps: (_) => [
              {'package': 'org.videolan.vlc', 'label': 'VLC'},
              {'package': 'com.brouken.player', 'label': 'Just Player'},
            ]);
    final apps = await player.loadApps();
    expect(apps.map((a) => a.label), ['VLC', 'Just Player']);
    expect(player.apps?.first.package, 'org.videolan.vlc');

    ExternalPlayer.onAndroid = () => false;
    expect(await player.loadApps(), isEmpty);
  });

  // Afterglow TV fork: US English only (FORK.md); strings stay as
  // written whatever language is requested.
  test('new strings stay in US English', () async {
    await L10n.apply('fr');
    for (final s in [
      'Open in the external player automatically',
      'Movies & episodes',
      'Player app',
      'Ask each time',
      'Not set',
      'Open in external player',
      'External player',
      'Play with',
      'No other app can play this. Playing in Afterglow TV.',
      'Play in external player',
    ]) {
      expect(tr(s), s, reason: s);
    }
    await L10n.apply('en');
  });
}
