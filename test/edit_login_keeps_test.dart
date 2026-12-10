import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/settings/add_playlist_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xtream_switch.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Edit login built a new profile and copied only a few settings over, so
/// saving it lost the playlist's backup servers, extra guides, tab
/// priorities...

class _Manager extends PlaylistManager {
  _Manager(StorageService storage) : super(storage, CatalogDatabase());
  final entries = <PlaylistProfile>[];
  final saved = <PlaylistProfile>[];
  @override
  List<PlaylistProfile> get profiles => entries;
  @override
  String? get error => null;
  @override
  bool get isLoading => false;
  @override
  Future<void> updatePlaylist(PlaylistProfile profile) async {
    entries[entries.indexWhere((p) => p.id == profile.id)] = profile;
    saved.add(profile);
  }

  @override
  Future<void> switchPlaylistType(PlaylistProfile profile) =>
      updatePlaylist(profile);

  @override
  Future<void> loadPlaylist(String id) async {}
}

PlaylistProfile _xtream() => PlaylistProfile(
      id: 'p1',
      name: 'Home',
      mode: 'xtream',
      xtreamServer: 'http://one.example:8080',
      xtreamUsername: 'user',
      xtreamPassword: 'pass',
      enabled: false,
      sortOrder: 3,
      liveSortOrder: 2,
      vodSortOrder: 1,
      seriesSortOrder: 0,
      syncFrequencyDays: 3,
      syncFrequencyHours: 6,
      autoSync: true,
      liveHls: true,
      createdAt: DateTime(2026, 1, 2, 3, 4, 5, 6, 7),
      expiresAt: DateTime(2027),
      maxConnections: 2,
      serverTimeOffsetMinutes: 60,
      backupServers: ['http://two.example', 'http://three.example'],
      lastWorkingServer: 'http://two.example',
      extraEpgUrls: ['http://guides.example/a.xml'],
      userAgentPreset: 'custom',
      userAgentCustom: 'Test/1',
    );

PlaylistProfile _m3u() => PlaylistProfile(
      id: 'm1',
      name: 'List',
      mode: 'm3u',
      m3uUrl: 'http://lists.example/a.m3u',
      sortOrder: 1,
      liveSortOrder: 4,
      liveHls: true,
      createdAt: DateTime(2026),
      backupServers: ['http://two.example'],
      extraEpgUrls: ['http://guides.example/a.xml'],
      playlistEpgUrls: ['http://lists.example/guide.xml'],
    );

void main() {
  Future<(_Manager, List<ChangeNotifier>)> open(
      WidgetTester tester, PlaylistProfile profile) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    final manager = _Manager(storage)..entries.add(profile);
    final playback = PlaybackService(storage, manager);
    final epg = EpgService(storage);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: manager),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
        ],
        child: MaterialApp(
            navigatorKey: navigator,
            home: const Scaffold(body: Text('home')))));
    navigator.currentState!.push(MaterialPageRoute(
        builder: (_) => AddPlaylistScreen(editPlaylistId: profile.id)));
    await tester.pumpAndSettle();
    return (manager, <ChangeNotifier>[playback, prefs, epg]);
  }

  /// Types each value of [typed] into the field now holding its key, saves,
  /// and gives the profile saved.
  Future<Map<String, dynamic>> edit(WidgetTester tester,
      PlaylistProfile profile, Map<String, String> typed) async {
    final (manager, services) = await open(tester, profile);
    for (final e in typed.entries) {
      await tester.enterText(find.widgetWithText(TextField, e.key), e.value);
      await tester.pump();
    }
    await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
    // The guide's first fetch is not awaited; nothing here waits on it.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    final saved = manager.saved.single.toJson();
    await tester.pumpWidget(const SizedBox());
    for (final s in services) {
      s.dispose();
    }
    return saved;
  }

  /// [before] saved again with only [changed] different.
  Map<String, dynamic> expected(
          PlaylistProfile before, Map<String, dynamic> changed) =>
      PlaylistProfile.fromJson({...before.toJson(), ...changed}).toJson();

  String guide(String server, String password, {String user = 'user'}) =>
      '$server/xmltv.php?username=$user&password=$password';

  testWidgets('a new password keeps everything else', (tester) async {
    final saved = await edit(tester, _xtream(), {'pass': 'changed'});
    expect(
        saved,
        expected(_xtream(), {
          'xtreamPassword': 'changed',
          'epgUrl': guide('http://one.example:8080', 'changed'),
        }));
  });

  /// What described the old login, read again at the next connect.
  const oldAccount = <String, dynamic>{
    'expiresAt': null,
    'maxConnections': null,
    'serverTimeOffsetMinutes': null,
    // The typed server is tried first, not the old one's stand-in.
    'lastWorkingServer': null,
  };

  testWidgets('a new server, same user: the backup servers stay',
      (tester) async {
    final saved = await edit(
        tester, _xtream(), {'http://one.example:8080': 'http://new.example'});
    expect(
        saved,
        expected(_xtream(), {
          ...oldAccount,
          'xtreamServer': 'http://new.example',
          'epgUrl': guide('http://new.example', 'pass'),
        }));
    expect(saved['backupServers'], _xtream().backupServers);
  });

  testWidgets('a new user, same server: the backup servers stay',
      (tester) async {
    final saved = await edit(tester, _xtream(), {'user': 'other'});
    expect(
        saved,
        expected(_xtream(), {
          ...oldAccount,
          'xtreamUsername': 'other',
          'epgUrl': guide('http://one.example:8080', 'pass', user: 'other'),
        }));
    expect(saved['backupServers'], _xtream().backupServers);
  });

  testWidgets('a new server and user: another provider, no old backups',
      (tester) async {
    final saved = await edit(tester, _xtream(),
        {'http://one.example:8080': 'http://new.example', 'user': 'other'});
    expect(
        saved,
        expected(_xtream(), {
          ...oldAccount,
          'xtreamServer': 'http://new.example',
          'xtreamUsername': 'other',
          'epgUrl': guide('http://new.example', 'pass', user: 'other'),
          'backupServers': <String>[],
        }));
  });

  testWidgets('another provider\'s get.php link drops the old backups too',
      (tester) async {
    XtreamSwitch.debugCheck = (server, username, password, id) async {};
    addTearDown(() => XtreamSwitch.debugCheck = null);
    final (manager, services) = await open(tester, _xtream());
    await tester.tap(find.text('M3U URL'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'M3U Playlist URL'),
        'http://new.example/get.php?username=other&password=x&type=m3u_plus');
    await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    final saved = manager.saved.single;
    expect(saved.mode, 'xtream');
    expect(saved.xtreamServer, 'http://new.example');
    expect(saved.backupServers, isEmpty);
    expect(saved.extraEpgUrls, _xtream().extraEpgUrls);
    await tester.pumpWidget(const SizedBox());
    for (final s in services) {
      s.dispose();
    }
  });

  testWidgets('a renamed M3U keeps its settings and its list\'s guides',
      (tester) async {
    final saved = await edit(tester, _m3u(), {'List': 'Renamed'});
    expect(saved, expected(_m3u(), {'name': 'Renamed', 'epgUrl': ''}));
  });

  testWidgets('a new M3U link forgets the old list\'s guides', (tester) async {
    final saved = await edit(tester, _m3u(),
        {'http://lists.example/a.m3u': 'http://lists.example/b.m3u'});
    expect(
        saved,
        expected(_m3u(), {
          'm3uUrl': 'http://lists.example/b.m3u',
          'epgUrl': '',
          'playlistEpgUrls': null,
        }));
  });
}
