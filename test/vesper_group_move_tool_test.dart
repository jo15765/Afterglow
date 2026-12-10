import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_tools.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Owner (2026-12-01): "our MCP can not move providers groups ... two
/// people tried today without success" ("Move all US prefixed groups to the
/// top"). The groups tool now has action move.
class _Host implements VesperHost {
  @override
  Future<bool> confirm(String question, Map<String, Object?> args) async =>
      true;
  @override
  Future<void> playChannel(Channel channel) async {}
  @override
  Future<void> openSeries(XtreamSeries series) async {}
  @override
  Future<bool> openSection(String section, {String? query}) async => true;
  @override
  void showMessage(String text) {}
}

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

  test('a prefix is a tag or a word at the start', () {
    expect(groupHasPrefix('US| ESPN', 'US'), isTrue);
    expect(groupHasPrefix('|US| News', 'us'), isTrue);
    expect(groupHasPrefix('[US] HBO', 'US'), isTrue);
    expect(groupHasPrefix('US - Sports', 'US'), isTrue);
    expect(groupHasPrefix('us: local', 'US'), isTrue);
    expect(groupHasPrefix('US', 'US'), isTrue);
    expect(groupHasPrefix('USA Network', 'US'), isFalse);
    expect(groupHasPrefix('MUSIC', 'US'), isFalse);
    expect(groupHasPrefix('UK| BBC', 'US'), isFalse);
    expect(groupHasPrefix('USA Network', 'USA'), isTrue);
    expect(groupHasPrefix('FR| TF1', 'FR|'), isTrue);
    expect(groupHasPrefix('FR - TF1', 'FR|'), isFalse);
    expect(groupHasPrefix('4K| Movies', '4K'), isTrue);
  });

  late PlaylistManager manager;
  late VesperToolbox box;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_gmove_');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/list.m3u');
    final groups = [
      'UK| BBC',
      'US| ESPN',
      'MUSIC',
      '|US| NEWS',
      'USA NETWORK',
      'CA| TSN',
      'US - SPORTS',
    ];
    await file.writeAsString([
      '#EXTM3U',
      for (var i = 0; i < groups.length; i++) ...[
        '#EXTINF:-1 tvg-id="c$i" group-title="${groups[i]}",Channel $i',
        'http://x/$i.ts',
      ],
      '',
    ].join('\n'));
    final storage = _DirStorage(temp);
    await storage.init();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
    addTearDown(catalog.close);
    manager = PlaylistManager(storage, catalog);
    addTearDown(manager.dispose);
    await manager.addPlaylist(PlaylistProfile(
        id: 'p',
        name: 'Home',
        mode: 'm3u',
        m3uUrl: Uri.file(file.path).toString(),
        sortOrder: 0,
        createdAt: DateTime(2026)));
    await manager.loadPlaylist('p');
    final prefs = AppPreferences(storage);
    await prefs.init();
    box = VesperToolbox(
      playlist: manager,
      playback: PlaybackService(storage, manager),
      epg: EpgService(storage),
      storage: storage,
      prefs: prefs,
      host: _Host(),
    );
  });

  List<String> order() => [for (final g in manager.tvGroups) g.title];

  test('move every US group to the top, in their own order', () async {
    final answer = await box
        .call('groups', {'action': 'move', 'tab': 'tv', 'prefix': 'US'}) as Map;
    expect(answer['count'], 3);
    expect(order(), [
      'US| ESPN',
      '|US| NEWS',
      'US - SPORTS',
      'UK| BBC',
      'MUSIC',
      'USA NETWORK',
      'CA| TSN',
    ]);
  });

  test('bottom, before / after a group, by words or by name', () async {
    await box.call('groups',
        {'action': 'move', 'tab': 'tv', 'contains': 'music', 'to': 'bottom'});
    expect(order().last, 'MUSIC');
    await box.call('groups', {
      'action': 'move',
      'tab': 'tv',
      'prefix': 'US',
      'to': 'after',
      'target': 'ca| tsn',
    });
    expect(order(), [
      'UK| BBC',
      'USA NETWORK',
      'CA| TSN',
      'US| ESPN',
      '|US| NEWS',
      'US - SPORTS',
      'MUSIC',
    ]);
    await box.call('groups', {
      'action': 'move',
      'tab': 'tv',
      'group': 'MUSIC',
      'to': 'before',
      'target': 'UK| BBC',
    });
    expect(order().first, 'MUSIC');
    // Saved: a reload keeps it.
    await manager.loadPlaylist('p');
    expect(order().first, 'MUSIC');
  });

  test('nothing to move is said, not done', () async {
    final none = await box
        .call('groups', {'action': 'move', 'tab': 'tv', 'prefix': 'DE'});
    expect(none['error'], contains('No group matches'));
    final noTarget = await box.call('groups', {
      'action': 'move',
      'tab': 'tv',
      'prefix': 'US',
      'to': 'before',
      'target': 'Nope',
    });
    expect(noTarget['error'], contains('Nope'));
    final which = await box.call('groups', {'action': 'move', 'tab': 'tv'});
    expect(which['error'], contains('Say which groups'));
    expect(order().first, 'UK| BBC');
  });
}
