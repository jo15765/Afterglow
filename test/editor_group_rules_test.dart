import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/playlist_editor_server.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Rename rules on Live TV group names (Discord, Thefibertek, 2026-12-03:
/// "is there a way to get rid of USA prefix from my groups without me doing
/// each one by one"): the rule renames, merges, and the retitled groups keep
/// their place, star, colour, channel order and hidden state.
class _RealHttp extends HttpOverrides {}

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

EditRule groupRule(String find, {String replace = '', bool regex = false}) =>
    EditRule(
        type: 'replace',
        find: find,
        replace: replace,
        regex: regex,
        field: 'group');

void main() {
  group('PlaylistEdits.ruleGroupTitle', () {
    test('removes a prefix, tidies spaces, keeps a title it would empty', () {
      final e = PlaylistEdits(rules: [groupRule('USA | ')]);
      expect(e.groupTitle('USA | NEWS'), 'NEWS');
      expect(e.groupTitle('usa | sports'), 'sports', reason: 'any case');
      expect(e.groupTitle('UK | NEWS'), 'UK | NEWS');
      expect(
          PlaylistEdits(rules: [groupRule('NEWS')]).groupTitle('NEWS'), 'NEWS');
      expect(e.renamesGroups, isTrue);
    });

    test('regex, disabled rules and name rules', () {
      final e = PlaylistEdits(rules: [
        groupRule(r'^\s*(US|USA)\s*[|:]\s*', regex: true),
        EditRule(
            type: 'replace',
            find: 'NEWS',
            replace: 'X',
            field: 'group',
            enabled: false),
        EditRule(type: 'replace', find: 'SPORTS', replace: 'Y'),
      ]);
      expect(e.groupTitle('US: SPORTS'), 'SPORTS',
          reason: 'a channel-name rule never touches groups');
      expect(e.groupTitle('USA|NEWS'), 'NEWS');
      expect(
          PlaylistEdits(rules: [
            EditRule(type: 'replace', find: 'SPORTS', replace: 'Y')
          ]).renamesGroups,
          isFalse);
    });

    test('a hand rename wins; a title mapped to itself keeps the provider\'s',
        () {
      final e = PlaylistEdits(
        rules: [groupRule('USA | ')],
        groupNames: {'USA | NEWS': 'My news', 'USA | KIDS': 'USA | KIDS'},
      );
      expect(e.groupTitle('USA | NEWS'), 'My news');
      expect(e.groupTitle('USA | KIDS'), 'USA | KIDS');
      expect(e.groupTitle('USA | MOVIES'), 'MOVIES');
      expect(e.ruleGroupTitle('USA | NEWS'), 'NEWS');
    });

    test('kept through JSON (field group on a replace rule)', () {
      final e = PlaylistEdits.decode(
          PlaylistEdits(rules: [groupRule('USA | ')]).encode());
      expect(e.rules.single.field, 'group');
      expect(e.groupTitle('USA | NEWS'), 'NEWS');
    });

    test('24/7 categories share one group and VOD stays separate', () {
      final e = PlaylistEdits();
      expect(e.groupTitle('24/7 | Comedy'), '24/7 Channels');
      expect(e.groupTitle('24/7 | Ultimate VOD'), '24/7 | Ultimate VOD');
      expect(e.groupTitle('Local ABC'), 'Local ABC');
      expect(
          PlaylistEdits(groupNames: {'24/7 | Comedy': 'Comedy'})
              .groupTitle('24/7 | Comedy'),
          'Comedy');
    });
  });

  group('editor page', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late PlaylistManager manager;
    late PlaybackService playback;
    late PlaylistEditorServer server;
    late HttpClient client;
    late Uri base;

    setUp(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      SharedPreferences.setMockInitialValues({});
      PlaylistEditorServer.clearGroupUndo();
      final temp = await Directory.systemTemp.createTemp('vesper_grprules_');
      addTearDown(() => temp.delete(recursive: true));
      final storage = _DirStorage(temp);
      await storage.init();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      addTearDown(catalog.close);
      manager = PlaylistManager(storage, catalog);
      final rows = <String>[
        for (final (g, n) in [
          ('USA | ENTERTAINMENT', 'AMC'),
          ('USA | ENTERTAINMENT', 'FX'),
          ('USA | DOCUMENTARY', 'NatGeo'),
          ('USA | NEWS', 'CNN'),
          ('NEWS', 'BBC World'),
          ('UK | SPORTS', 'Sky Sports'),
        ]) ...[
          '#EXTINF:-1 tvg-id="${n.toLowerCase()}" group-title="$g",$n',
          'http://x/${n.hashCode}.ts',
        ],
      ];
      final file = File('${temp.path}/p.m3u');
      await file.writeAsString(['#EXTM3U', ...rows, ''].join('\n'));
      await manager.addPlaylist(PlaylistProfile(
        id: 'p',
        name: 'Home',
        mode: 'm3u',
        m3uUrl: Uri.file(file.path).toString(),
        sortOrder: 0,
        createdAt: DateTime(2026),
      ));
      await manager.loadPlaylist('p');
      playback = PlaybackService(storage, manager);
      server = PlaylistEditorServer(manager, playback, storage);
      await server.start();
      base = Uri.parse(server.address!);
      client =
          HttpOverrides.runWithHttpOverrides(() => HttpClient(), _RealHttp());
    });

    tearDown(() async {
      client.close(force: true);
      await server.stop();
      server.dispose();
      playback.dispose();
      manager.dispose();
    });

    Future<Map> request(String path, {Object? body}) async {
      final req = await client.openUrl(
          body == null ? 'GET' : 'POST', base.resolve(path));
      req.headers.set('x-editor-code', server.code);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      final data = await utf8.decoder.bind(res).join();
      return data.isEmpty ? {} : jsonDecode(data) as Map;
    }

    Future<void> saveRules(List<EditRule> rules) async {
      final ch = await request('/api/channels?pl=p');
      final edits = Map<String, dynamic>.from(ch['edits'] as Map);
      edits['rules'] = [for (final r in rules) r.toJson()];
      final r = await request('/api/edits?pl=p', body: {'edits': edits});
      expect(r['error'], isNull, reason: '$r');
    }

    List<String> shown() => [
          for (final g in manager.tvGroups)
            if (!g.isHidden) '${g.title} ${g.channels.length}',
        ];
    List<String> hidden() => [
          for (final g in manager.tvGroups)
            if (g.isHidden) g.title,
        ];

    test(
        'a group rule renames, merges, and the groups keep place, star, '
        'colour and hidden state', () async {
      // The viewer's own layout before the rule.
      final session = manager.editorSession('p')!;
      await session.setTvGroupLayout(order: [
        'UK | SPORTS',
        'USA | NEWS',
        'USA | DOCUMENTARY',
        'USA | ENTERTAINMENT',
        'NEWS',
      ], hidden: {
        'USA | DOCUMENTARY',
        'NEWS',
      });
      await manager.setGroupFavorited('p', 'USA | ENTERTAINMENT', true);
      await manager.setGroupColor('p', 'USA | ENTERTAINMENT', '#ff8800');

      await saveRules([groupRule('USA | ')]);

      expect(shown(), ['UK | SPORTS 1', 'NEWS 2', 'ENTERTAINMENT 2'],
          reason: 'NEWS: USA | NEWS (shown) merged with NEWS (hidden) stays '
              'shown, at USA | NEWS\'s place');
      expect(hidden(), ['DOCUMENTARY'], reason: 'hidden before, hidden now');
      expect(manager.isGroupFavorited('p', 'ENTERTAINMENT'), isTrue);
      expect(session.groupColors['ENTERTAINMENT'], '#ff8800');

      // The page shows the new titles without knowing the rules.
      final ch = await request('/api/channels?pl=p');
      expect((ch['gt'] as Map)['USA | NEWS'], 'NEWS');
      final g = await request('/api/groups?pl=p');
      final docs = (g['groups'] as List)
          .cast<Map>()
          .firstWhere((x) => x['t'] == 'USA | DOCUMENTARY');
      expect(docs['d'], 'DOCUMENTARY');
      expect(docs['r'], 'DOCUMENTARY');

      // Removing the rule brings the provider's names back, state too.
      await saveRules([]);
      expect(hidden(), contains('USA | DOCUMENTARY'));
      expect(manager.isGroupFavorited('p', 'USA | ENTERTAINMENT'), isTrue);
    });

    test('Save groups after a rule: only real renames are stored', () async {
      await saveRules([groupRule('USA | ')]);
      final g = await request('/api/groups?pl=p');
      // What the page sends untouched: every group under its title now.
      final names = {
        for (final x in (g['groups'] as List).cast<Map>())
          if (x['d'] != (x['r'] ?? x['t'])) x['t']: x['d'],
      };
      expect(names, isEmpty);
      // The provider's name back on one group despite the rule, and one
      // hand rename.
      await request('/api/groups?pl=p', body: {
        'names': {'USA | NEWS': 'USA | NEWS', 'USA | DOCUMENTARY': 'Docs'},
        'order': [for (final o in g['order'] as List) (o as Map)['d']],
        'hidden': [],
      });
      final session = manager.editorSession('p')!;
      expect(session.edits.groupNames,
          {'USA | NEWS': 'USA | NEWS', 'USA | DOCUMENTARY': 'Docs'});
      expect(manager.tvGroups.map((g) => g.title),
          containsAll(['USA | NEWS', 'NEWS', 'Docs', 'ENTERTAINMENT']));
    });

    test('Groups tab Undo: a merge into a hidden name, saved, then taken back',
        () async {
      final session = manager.editorSession('p')!;
      await session.setTvGroupLayout(hidden: {'NEWS'});
      var g = await request('/api/groups?pl=p');
      expect(g['undo'], 0);
      // The page merges USA | NEWS into NEWS (hidden) and saves.
      await request('/api/groups?pl=p', body: {
        'names': {'USA | NEWS': 'NEWS'},
        'order': [for (final o in g['order'] as List) (o as Map)['d']]
          ..remove('USA | NEWS'),
        'hidden': [],
      });
      expect(shown(), contains('NEWS 2'));
      g = await request('/api/groups?pl=p');
      expect(g['undo'], 1);
      final undone = await request('/api/groups/undo?pl=p', body: {});
      expect(undone, {'ok': true, 'undo': 0});
      expect(session.edits.groupNames, isEmpty);
      expect(hidden(), ['NEWS']);
      expect(shown(), contains('USA | NEWS 1'));
      expect(await request('/api/groups/undo?pl=p', body: {}),
          {'ok': false, 'undo': 0});
    });

    test('preview counts the groups a draft renames', () async {
      final ch = await request('/api/channels?pl=p');
      final edits = Map<String, dynamic>.from(ch['edits'] as Map);
      edits['rules'] = [groupRule('USA | ').toJson()];
      final r = await request('/api/preview?pl=p', body: {'edits': edits});
      expect(r['groupsRenamed'], 3);
      expect((r['gt'] as Map)['USA | ENTERTAINMENT'], 'ENTERTAINMENT');
      expect(
          manager.tvGroups.map((g) => g.title), contains('USA | ENTERTAINMENT'),
          reason: 'a preview changes nothing');
    });
  });
}
