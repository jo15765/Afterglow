import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/models/xtream_category.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/settings/group_management_screen.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_merge.dart';
import 'package:nox_iptv/services/user_groups.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Groups locked with the parental PIN (owner, 2026-12-04, from Nuvio One's
/// list: "PIN on any group or category"). A locked group stays in its
/// groups column with a lock; its channels are out of every list, search,
/// row and player until the PIN opens it for this run.
class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String> rawCachePath(String name, String ext) async =>
      '${dir.path}/$name.$ext';
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> writeCacheFile(String name, String content) =>
      File('${dir.path}/$name.json').writeAsString(content);

  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // PlaybackService.dispose releases the screen wake lock.
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]));

  late PlaylistManager manager;
  late StorageService storage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_group_locks_');
    addTearDown(() => temp.delete(recursive: true));
    storage = _DirStorage(temp);
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    manager = PlaylistManager(storage, catalog);
    addTearDown(manager.dispose);
    await storage.setViewerProfiles([
      ViewerProfile.main(),
      ViewerProfile(
          id: 'wife',
          name: 'wife',
          colorIndex: 1,
          isRestricted: false,
          createdAt: DateTime(2026)),
    ]);
    final file = File('${temp.path}/home.m3u');
    await file.writeAsString([
      '#EXTM3U',
      '#EXTINF:-1 tvg-id="cnn" group-title="NEWS",CNN',
      'http://x/cnn.ts',
      '#EXTINF:-1 tvg-id="n1" group-title="ADULTS",Night One',
      'http://x/n1.ts',
      '#EXTINF:-1 tvg-id="n2" group-title="ADULTS",Night Two',
      'http://x/n2.ts',
      '#EXTINF:-1 tvg-id="tsn" group-title="SPORTS",TSN',
      'http://x/tsn.ts',
      '',
    ].join('\n'));
    await manager.addPlaylist(PlaylistProfile(
        id: 'home',
        name: 'home',
        mode: 'm3u',
        m3uUrl: Uri.file(file.path).toString(),
        enabled: true,
        sortOrder: 0,
        createdAt: DateTime(2026)));
    await manager.loadPlaylist('home');
  });

  List<String> names({String? group}) => [
        for (final c
            in manager.visibleChannels(groupTitle: group, category: 'tv'))
          c.name
      ];

  Channel channel(String name) =>
      manager.channels.firstWhere((c) => c.name == name);

  test('locked: listed with a lock, its channels out of everything', () async {
    final night = channel('Night One');
    await manager.toggleFavorite(night);
    expect(manager.favoriteLiveChannels.map((c) => c.name), ['Night One']);

    await manager.setGroupLocked('home', 'ADULTS', true);
    expect(storage.getGroupLocks('home'), {'ADULTS'});
    final adults = manager.tvGroups.firstWhere((g) => g.title == 'ADULTS');
    expect(adults.isHidden, isTrue,
        reason: 'every list that leaves hidden groups out leaves it out');
    expect(manager.listsLockedGroup(adults), isTrue,
        reason: 'the groups column lists it, with a lock');
    expect(manager.hasGroupLock('home', 'ADULTS'), isTrue);
    expect(manager.isGroupLockedNow('home', 'ADULTS'), isTrue);
    expect(manager.isGroupTitleLockedNow('ADULTS'), isTrue);
    expect(names(), unorderedEquals(['CNN', 'TSN']));
    expect(names(group: 'ADULTS'), isEmpty);
    expect(manager.favoriteLiveChannels, isEmpty,
        reason: 'a favourite of a locked group waits for the PIN');
    expect(manager.isChannelLocked(night), isTrue);
    expect(manager.isChannelLocked(channel('CNN')), isFalse);
    expect(manager.savedHiddenGroupsFor('home'), isEmpty,
        reason: 'a lock is not a hide');

    manager.openGroupLock('home', 'ADULTS');
    expect(manager.isGroupLockedNow('home', 'ADULTS'), isFalse);
    expect(manager.hasGroupLock('home', 'ADULTS'), isTrue);
    expect(manager.hasOpenedGroupLocks, isTrue);
    expect(names(group: 'ADULTS'), ['Night One', 'Night Two']);
    expect(manager.favoriteLiveChannels.map((c) => c.name), ['Night One']);
    expect(manager.isChannelLocked(night), isFalse);
    expect(manager.isChannelUnderLock(night), isTrue,
        reason: 'opened, still kept off the launcher rows');
    expect(manager.isChannelUnderLock(channel('CNN')), isFalse);

    expect(manager.closeGroupLocks(), isTrue);
    expect(manager.isGroupLockedNow('home', 'ADULTS'), isTrue);
    expect(names(group: 'ADULTS'), isEmpty);
    expect(manager.closeGroupLocks(), isFalse, reason: 'nothing open now');
  });

  test('hides and locks stay apart; removing the lock is saved as []',
      () async {
    await manager.setGroupLocked('home', 'ADULTS', true);
    await manager.setGroupHidden('home', 'SPORTS', true);
    expect(storage.getHiddenGroups('home'), {'SPORTS'},
        reason: 'the lock never went into the hidden groups');
    // "Show" on the locked group (Group Management, Vesper) keeps the lock.
    await manager.setGroupHidden('home', 'ADULTS', false);
    expect(manager.isGroupLockedNow('home', 'ADULTS'), isTrue);
    // Group Management shows the viewer's own hide state.
    final listed = savedHideState(manager, manager.tvGroups);
    expect(listed.firstWhere((g) => g.title == 'ADULTS').isHidden, isFalse);
    expect(listed.firstWhere((g) => g.title == 'SPORTS').isHidden, isTrue);
    // A group the viewer hid AND locked stays out of the groups column.
    await manager.setGroupHidden('home', 'ADULTS', true);
    final adults = manager.tvGroups.firstWhere((g) => g.title == 'ADULTS');
    expect(manager.listsLockedGroup(adults), isFalse);
    await manager.setGroupHidden('home', 'ADULTS', false);

    await manager.setGroupLocked('home', 'ADULTS', false);
    expect(manager.hasGroupLock('home', 'ADULTS'), isFalse);
    expect(names(group: 'ADULTS'), ['Night One', 'Night Two']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('${AppConstants.keyGroupLocks}_home'), isEmpty,
        reason: 'kept as an empty list so the removal syncs');
  });

  test('a renamed locked group keeps its lock', () async {
    await manager.setGroupLocked('home', 'ADULTS', true);
    final to = await manager.renameLiveGroup('home', 'ADULTS', 'Late night');
    expect(to, 'Late night');
    expect(storage.getGroupLocks('home'), {'ADULTS'},
        reason: "stored by the provider's title");
    final renamed = manager.tvGroups.firstWhere((g) => g.title == 'Late night');
    expect(manager.listsLockedGroup(renamed), isTrue);
    expect(manager.isGroupLockedNow('home', 'Late night'), isTrue);
    expect(names(group: 'Late night'), isEmpty);
    expect(storage.getHiddenGroups('home'), isEmpty);
    manager.openGroupLock('home', 'Late night');
    expect(names(group: 'Late night'), ['Night One', 'Night Two']);
  });

  test('a moved or copied channel stays locked with its group', () async {
    final title = await manager.createUserGroup('Picks');
    await manager.placeChannels(
        [channel('Night One'), channel('CNN')], GroupRef.own(title),
        copy: false);
    expect(names(group: title), unorderedEquals(['Night One', 'CNN']));
    await manager.setGroupLocked('home', 'ADULTS', true);
    expect(names(group: title), ['CNN'],
        reason: 'moving it into an own group must not get around the lock');
    expect(names(), unorderedEquals(['CNN', 'TSN']));
  });

  test('another profile: groups the PIN opened lock again', () async {
    await manager.setGroupLocked('home', 'ADULTS', true);
    manager.openGroupLock('home', 'ADULTS');
    await storage.setActiveViewerId('wife');
    manager.applyActiveViewer();
    expect(manager.isGroupLockedNow('home', 'ADULTS'), isTrue,
        reason: 'one lock for the household, locked again on a switch');
    expect(names(group: 'ADULTS'), isEmpty);
  });

  test('History and the player leave a locked channel alone', () async {
    final playback = PlaybackService(storage, manager);
    addTearDown(playback.dispose);
    await playback.recordWatched(channel('CNN'));
    await playback.recordWatched(channel('Night One'));
    await manager.setGroupLocked('home', 'ADULTS', true);
    expect(playback.recentlyPlayed.map((c) => c.name), ['CNN']);
    expect(playback.recentLiveChannels().map((c) => c.name), ['CNN']);

    await playback.play(channel('Night One'));
    expect(playback.currentChannel, isNull);
    expect(playback.error, contains('locked with the PIN'));

    manager.openGroupLock('home', 'ADULTS');
    expect(playback.recentlyPlayed.map((c) => c.name), ['Night One', 'CNN']);
  });

  test('an episode of a show in a locked TV Shows category is locked',
      () async {
    final session = PlaylistSession(
        profile: PlaylistProfile(
            id: 'p',
            name: 'p',
            mode: 'm3u',
            m3uUrl: 'http://x/list.m3u',
            enabled: true,
            sortOrder: 0,
            createdAt: DateTime(2026)),
        storage: storage,
        catalogDb: CatalogDatabase(),
        favoriteIds: () => <String>{},
        favoriteSeriesIds: () => <String>{},
        isRestrictedViewer: () => false,
        onNotify: () {});
    session.seriesCategories = [XtreamCategory(id: '7', name: 'Kids shows')];
    session.seriesByCategoryName['Kids shows'] = [
      XtreamSeries(
          seriesId: 42, playlistId: 'p', name: 'Show A', categoryId: '7'),
    ];
    // An Xtream episode: its group is the show's name, not the category.
    Channel episode(int show, String name) => Channel(
        id: 'p::xt_ep_$show',
        rawId: 'xt_ep_$show',
        playlistId: 'p',
        name: 'S1E1',
        group: name,
        url: 'http://x/$show.mkv',
        onDemand: true,
        seriesId: show);
    await session.setGroupLocked('Kids shows', true, tab: 'series');
    expect(session.isChannelLockedNow(episode(42, 'Show A')), isTrue);
    expect(session.isChannelLockedNow(episode(43, 'Show B')), isFalse);
    expect(session.visibleSeries('Kids shows'), isEmpty);
    expect(storage.getGroupLocks('p'), {'Kids shows'});
    session.openGroupLock('Kids shows');
    expect(session.isChannelLockedNow(episode(42, 'Show A')), isFalse);
    expect(session.isChannelUnderLock(episode(42, 'Show A')), isTrue);
    expect(session.visibleSeries('Kids shows'), hasLength(1));
  });

  test('sync: locks are remapped, kept when a device leaves them out', () {
    expect(
        keepSyncListWhenMissing(
            '${AppConstants.keyGroupLocks}_home', {AppConstants.mainViewerId}),
        isTrue);
    expect(StorageService.isLiveSyncKey('${AppConstants.keyGroupLocks}_home'),
        isTrue);
    final local = <String, Object?>{
      AppConstants.keyPlaylists: {
        't': 's',
        'v': '[{"id":"mine","mode":"m3u","m3uUrl":"http://p/list.m3u"}]'
      },
      '${AppConstants.keyGroupLocks}_mine': {
        't': 'l',
        'v': ['ADULTS']
      },
    };
    final remote = <String, Object?>{
      AppConstants.keyPlaylists: {
        't': 's',
        'v': '[{"id":"theirs","mode":"m3u","m3uUrl":"http://p/list.m3u"}]'
      },
    };
    final matched = matchSyncPlaylists(local, remote);
    expect(matched.containsKey('${AppConstants.keyGroupLocks}_theirs'), isTrue,
        reason: "the lock follows the playlist's id on the other device");
  });
}
