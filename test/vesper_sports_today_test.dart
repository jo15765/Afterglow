import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/sports.dart';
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

/// sports_today showed the first 25 games of the day, finished ones
/// included, and matched channels for those 25 only: on a day with 48 live
/// NCAA games an AI app saw about half of them (Kal-el23, Discord,
/// 2026-12-05). Every game is listed now, live first, with state /
/// no_channel filters, counts and pages.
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
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}

SportsGame _game(String id, String home, String away, GameState state,
        {Duration from = Duration.zero}) =>
    SportsGame(
      id: id,
      league: sportsLeagueById('nba')!,
      start: DateTime.now().add(from),
      state: state,
      statusText: state == GameState.post ? 'Final' : '',
      home:
          SportsTeam(id: home, name: home, shortName: home, abbreviation: home),
      away:
          SportsTeam(id: away, name: away, shortName: away, abbreviation: away),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PlaylistManager manager;
  late VesperToolbox box;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('vesper_today_');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/list.m3u');
    await file.writeAsString([
      '#EXTM3U',
      '#EXTINF:-1 tvg-id="lp1" group-title="US| NBA LEAGUE PASS",NBA 01: Celtics vs. Knicks',
      'http://x/1.ts',
      '#EXTINF:-1 tvg-id="tsn1" group-title="CA| SPORTS",CA: TSN 1',
      'http://x/2.ts',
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

  /// 30 finished games (earliest of the day, first in the old order), 40
  /// live and 10 upcoming; the live Celtics game has its channel picked.
  Future<List<SportsGame>> busyDay() async {
    final games = [
      for (var i = 0; i < 30; i++)
        _game('f$i', 'Home F$i', 'Away F$i', GameState.post,
            from: Duration(hours: -6, minutes: i)),
      for (var i = 0; i < 39; i++)
        _game('l$i', 'Home L$i', 'Away L$i', GameState.live,
            from: Duration(hours: -1, minutes: i)),
      _game('celtics', 'Knicks', 'Celtics', GameState.live,
          from: const Duration(minutes: -10)),
      for (var i = 0; i < 10; i++)
        _game('u$i', 'Home U$i', 'Away U$i', GameState.pre,
            from: Duration(hours: 2, minutes: i)),
    ];
    final celtics = games.firstWhere((g) => g.id == 'celtics');
    final lp1 = manager.channels.firstWhere((c) => c.name.startsWith('NBA 01'));
    final saved = await box.call('game_channel', {
      'picks': [
        {'game': box.refFor(celtics), 'channel': box.refFor(lp1)}
      ],
    });
    expect((saved['saved'] as List).length, 1, reason: '$saved');
    return games;
  }

  List<Map<String, Object?>> listed(Map<String, Object?> answer) =>
      (answer['games'] as List).cast<Map<String, Object?>>();

  test('every live game first, past the old 25, with the day\'s counts',
      () async {
    final r = await sportsTodayAnswer(box, await busyDay(), {});
    final games = listed(r);
    expect(games, hasLength(60), reason: 'one page of 60');
    expect(games.take(40).every((g) => g['state'] == 'live'), isTrue);
    expect(games.skip(40).take(10).every((g) => g['state'] == 'pre'), isTrue);
    expect(games.skip(50).every((g) => g['state'] == 'post'), isTrue);
    expect(r['counts'], {
      'live': 40,
      'live_without_channel': 39,
      'upcoming': 10,
      'upcoming_without_channel': 10,
      'finished': 30,
    });
    expect('${r['note_more']}', contains('page 2'));
  });

  test('state live + no_channel: only the live games nothing matched',
      () async {
    final r = await sportsTodayAnswer(
        box, await busyDay(), {'state': 'live', 'no_channel': true});
    final games = listed(r);
    expect(games, hasLength(39));
    expect(games.every((g) => g['state'] == 'live'), isTrue);
    expect(games.every((g) => g['no_channel'] == true), isTrue);
    expect(games.any((g) => '${g['game']}'.contains('Celtics')), isFalse);
    expect(r.containsKey('note_more'), isFalse);
  });

  test('a game with a channel says which; page 2 brings the rest', () async {
    final day = await busyDay();
    final live = listed(await sportsTodayAnswer(box, day, {'state': 'live'}));
    final celtics = live.firstWhere((g) => '${g['game']}'.contains('Celtics'));
    expect((celtics['channel'] as Map)['title'], startsWith('NBA 01'));
    expect(celtics.containsKey('no_channel'), isFalse);

    final second = await sportsTodayAnswer(box, day, {'page': 2});
    expect(listed(second), hasLength(20));
    expect(listed(second).every((g) => g['state'] == 'post'), isTrue);
    expect(second.containsKey('note_more'), isFalse);
  });

  test('no games that day / nothing matching the filter say so', () async {
    final none = await sportsTodayAnswer(box, const [], {});
    expect(listed(none), isEmpty);
    expect('${none['note']}', contains('No games'));

    final over = [
      _game('f', 'Home', 'Away', GameState.post,
          from: const Duration(hours: -3)),
    ];
    final r = await sportsTodayAnswer(box, over, {'state': 'live'});
    expect(listed(r), isEmpty);
    expect('${r['note']}', contains('matches'));
    expect((r['counts'] as Map)['finished'], 1);
  });
}
