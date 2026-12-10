import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/free_guides.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Free guides by country (owner, 2026-11-30): epgshare01's own file list,
/// the countries a playlist's groups name, and the add -> link -> load ->
/// remove round trip.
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

/// The site's index as nginx lists it (2026-11-30, cut down).
const _index = '''<html>
<head><title>Index of /epgshare01/</title></head>
<body>
<h1>Index of /epgshare01/</h1><hr><pre><a href="../">../</a>
<a href="0_READ_ME_FIRST_AS_I_CONTAIN_VERY_HELPFUL_INFO.html">0_READ_ME_FIRST_AS_I_CONTAIN_VERY_HELPFUL_INFO...&gt;</a> 19-Oct-2025 00:39                2833
<a href="epg_ripper_ALL_SOURCES1.xml.gz">epg_ripper_ALL_SOURCES1.xml.gz</a>                     30-Nov-2026 11:39           199845871
<a href="epg_ripper_BEIN1.xml.gz">epg_ripper_BEIN1.xml.gz</a>                            30-Nov-2026 11:39              812345
<a href="epg_ripper_BR1.xml.gz">epg_ripper_BR1.xml.gz</a>                              30-Nov-2026 11:39             1203456
<a href="epg_ripper_BR2.xml.gz">epg_ripper_BR2.xml.gz</a>                              30-Nov-2026 11:39              903456
<a href="epg_ripper_DUMMY_CHANNELS.xml.gz">epg_ripper_DUMMY_CHANNELS.xml.gz</a>                   30-Nov-2026 11:39                1234
<a href="epg_ripper_UK1.pdf">epg_ripper_UK1.pdf</a>                                 30-Nov-2026 11:36              219428
<a href="epg_ripper_UK1.txt">epg_ripper_UK1.txt</a>                                 30-Nov-2026 11:36               17358
<a href="epg_ripper_UK1.xml.gz">epg_ripper_UK1.xml.gz</a>                              30-Nov-2026 11:39             2908790
<a href="epg_ripper_US_LOCALS1.xml.gz">epg_ripper_US_LOCALS1.xml.gz</a>                       30-Nov-2026 11:39             4508790
</pre><hr></body>
</html>''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('the site\'s list', () {
    final guides = FreeGuides.parseIndex(_index);

    test('every guide file, not the 200 MB one or the dummy channels', () {
      expect([for (final g in guides) g.code],
          ['BEIN1', 'BR1', 'BR2', 'UK1', 'US_LOCALS1']);
      final uk = guides.firstWhere((g) => g.code == 'UK1');
      expect(
          uk.url, 'https://epgshare01.online/epgshare01/epg_ripper_UK1.xml.gz');
      expect(uk.bytes, 2908790);
      expect(uk.updated, DateTime.utc(2026, 11, 30, 11, 39));
    });

    test('names and flags', () {
      String name(String code) => guides.firstWhere((g) => g.code == code).name;
      expect(name('UK1'), 'United Kingdom');
      expect(name('BR2'), 'Brazil 2');
      expect(name('BEIN1'), 'beIN');
      expect(name('US_LOCALS1'), 'US local channels');
      final uk = guides.firstWhere((g) => g.code == 'UK1');
      expect(uk.country, 'UK');
      expect(uk.flag, '🇬🇧');
      expect(guides.firstWhere((g) => g.code == 'BEIN1').country, isNull);
    });
  });

  test('the country a group names', () {
    const cases = {
      'UK | Sports': 'UK',
      'USA | Local ABC': 'US',
      'US: News': 'US',
      'CA | Francais ⚜️': 'CA',
      '🇳🇿 New Zealand': 'NZ',
      '🇬🇧 Sky Sports': 'UK',
      'Japan - 日本': 'JP',
      'España | MoviStar+ Estrenos': 'ES',
      'Netherlands | ViaPlay Events': 'NL',
      'Czechia': 'CZ',
      'IE | Ireland': 'IE',
      'DE | CinePlay 24/7': 'DE',
    };
    cases.forEach((title, code) =>
        expect(FreeGuides.countryOfGroup(title), code, reason: title));
    for (final none in [
      'Live | Serie A 🇮🇹', // a flag at the end: a league, not a country
      'AR | beIN SPORTS', // AR is Arabic in playlists, Argentina at the site
      'EN✦ Sky Store Premiere',
      '24/7 | Movies',
      'INTL | 4K UHD 🏆',
      'Sports',
    ]) {
      expect(FreeGuides.countryOfGroup(none), isNull, reason: none);
    }
  });

  group('adding a country', () {
    late Directory temp;
    late Database db;
    late EpgDatabase epgDb;
    const ukUrl = 'https://epgshare01.online/epgshare01/epg_ripper_UK1.xml.gz';

    setUp(() async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      databaseFactory = databaseFactoryFfi;
      temp = await Directory.systemTemp.createTemp('vesper_free_guides_');
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await EpgDatabase.createSchema(db);
      epgDb = EpgDatabase(database: db);
      FreeGuideFill.instance.debugReset();
      FreeGuides.debugReset();
    });
    tearDown(() async {
      await db.close();
      await temp.delete(recursive: true);
    });

    String ukGuide() {
      String t(DateTime d) {
        String two(int v) => v.toString().padLeft(2, '0');
        return '${d.year}${two(d.month)}${two(d.day)}'
            '${two(d.hour)}${two(d.minute)}00 +0000';
      }

      final now = DateTime.now().toUtc();
      final hour = DateTime.utc(now.year, now.month, now.day, now.hour);
      final b = StringBuffer('<?xml version="1.0"?><tv>'
          '<channel id="BBCOne.uk"><display-name>BBC One</display-name>'
          '</channel>'
          '<channel id="ITV1.uk"><display-name>ITV 1</display-name></channel>');
      for (final ch in ['BBCOne.uk', 'ITV1.uk']) {
        for (var h = -1; h < 3; h++) {
          final s = hour.add(Duration(hours: h));
          b.write('<programme start="${t(s)}" '
              'stop="${t(s.add(const Duration(hours: 1)))}" channel="$ch">'
              '<title>$ch $h</title></programme>');
        }
      }
      b.write('</tv>');
      return b.toString();
    }

    test('links the channels that surely match, loads them, removes them',
        () async {
      final list = File('${temp.path}/list.m3u');
      await list.writeAsString([
        '#EXTM3U',
        '#EXTINF:-1 tvg-id="bbc1.provider" group-title="UK | Entertainment",'
            'UK: BBC One HD',
        'http://x/1.ts',
        '#EXTINF:-1 tvg-id="news.provider" group-title="UK | Entertainment",'
            'UK: Nothing Like It',
        'http://x/2.ts',
      ].join('\n'));
      final storage = _DirStorage(temp);
      await storage.init();
      final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      addTearDown(catalog.close);
      final playlists = PlaylistManager(storage, catalog);
      addTearDown(playlists.dispose);
      await playlists.addPlaylist(PlaylistProfile(
          id: 'p',
          name: 'List',
          mode: 'm3u',
          m3uUrl: Uri.file(list.path).toString(),
          epgUrl: '',
          sortOrder: 0,
          createdAt: DateTime(2026)));
      await playlists.loadPlaylist('p');
      final epg = EpgService(storage, database: epgDb)
        ..beforeRefresh = playlists.ensureLiveChannelsLoaded
        ..guideFilters = playlists.guideFilters;
      addTearDown(epg.dispose);

      final requested = <String>[];
      Future<T> online<T>(Future<T> Function() body) => http.runWithClient(
          body,
          () => MockClient((request) async {
                final url = request.url.toString();
                requested.add(url);
                if (url == FreeGuides.indexUrl) {
                  return http.Response(_index, 200);
                }
                if (url == ukUrl) return http.Response(ukGuide(), 200);
                return http.Response('', 404);
              }));

      final guides = await online(FreeGuides.fetchIndex);
      final choices = freeGuideChoices(guides,
          playlists: playlists, epg: epg, playlistId: 'p');
      final uk = choices.firstWhere((c) => c.key == 'UK');
      expect(choices.first, same(uk),
          reason: 'its groups name the UK and have channels without a guide');
      expect(uk.withoutGuide, 2);
      expect(uk.added, isFalse);

      final report = await online(() => FreeGuideFill.instance.add(uk.guides,
          playlistId: 'p', playlists: playlists, epg: epg, storage: storage));
      expect(report, isNotNull);
      expect(report!.linked, 1, reason: 'BBC One HD = BBC One; the other no');
      expect(report.byGuide, {'United Kingdom': 1});
      expect(report.notLoaded, isEmpty);
      final profile = playlists.profiles.single;
      expect(profile.extraEpgUrls, [ukUrl]);
      final session = playlists.editorSession('p')!;
      expect(session.epgIdOverrides.values, ['bbcone.uk'],
          reason: 'guide ids are kept normalized');
      expect(epg.hasPrograms('BBCOne.uk'), isTrue,
          reason: 'loaded again for the linked channel');
      expect(epg.hasPrograms('ITV1.uk'), isFalse,
          reason: 'no channel of the playlist is ITV 1');
      expect(FreeGuideFill.instance.progress.value?.step, FreeGuideStep.done);
      expect(
          freeGuideChoices(guides,
                  playlists: playlists, epg: epg, playlistId: 'p')
              .firstWhere((c) => c.key == 'UK')
              .added,
          isTrue);

      await online(() => FreeGuideFill.instance.remove(ukUrl,
          playlistId: 'p', playlists: playlists, epg: epg, storage: storage));
      expect(playlists.profiles.single.extraEpgUrls, isEmpty);
      expect(session.epgIdOverrides, isEmpty,
          reason: 'the link it made goes with it');
    });
  });
}
