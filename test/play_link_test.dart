
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/play_link.dart';
import 'package:nox_iptv/services/launcher_channels.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/channel_link_dialog.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// vespertv://play: the link that plays one live channel.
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

Channel _channel(String playlist, String rawId, String name,
        {String? streamId}) =>
    Channel(
        id: '$playlist::$rawId',
        rawId: rawId,
        playlistId: playlist,
        name: name,
        group: 'G',
        url: 'http://x/$rawId.ts',
        streamId: streamId);

String _nameOf(String id) => {'a': 'Home', 'b': 'Cabin & Co'}[id] ?? '';

Channel? _find(String link, List<Channel> channels) =>
    PlayLink.find(Uri.parse(link), channels, playlistName: _nameOf);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('which channel a link names', () {
    final channels = [
      _channel('a', 'tsn1', 'TSN 1', streamId: '11'),
      _channel('a', 'xt_live_12', 'Télé-Québec'),
      _channel('a', 'e', 'ESPN', streamId: '13'),
      _channel('a', 'ep', 'ESPN+', streamId: '14'),
      _channel('b', 'tsn1', 'TSN 1', streamId: '11'),
    ];

    test('stream_id: the provider id, first playlist first', () {
      expect(_find('vespertv://play?stream_id=11', channels)?.id, 'a::tsn1');
      expect(
          _find('vespertv://play?stream_id=12', channels)?.name, 'Télé-Québec');
      expect(_find('vespertv://play?stream_id=99', channels), isNull);
      // Never a part of another id.
      expect(_find('vespertv://play?stream_id=1', channels), isNull);
    });

    test('playlist narrows, ignoring case', () {
      expect(
          _find('vespertv://play?stream_id=11&playlist=cabin%20%26%20co',
                  channels)
              ?.id,
          'b::tsn1');
      expect(
          _find('vespertv://play?channel=TSN+1&playlist=Cabin+%26+Co', channels)
              ?.id,
          'b::tsn1');
      expect(_find('vespertv://play?stream_id=11&playlist=Nope', channels),
          isNull);
    });

    test('channel: as written first, then case, accents and punctuation', () {
      expect(_find('vespertv://play?channel=ESPN%2B', channels)?.name, 'ESPN+');
      expect(_find('vespertv://play?channel=ESPN', channels)?.name, 'ESPN');
      expect(_find('vespertv://play?channel=tele%20quebec', channels)?.name,
          'Télé-Québec');
      expect(_find('vespertv://play?channel=tsn%201', channels)?.id, 'a::tsn1');
      // The whole name, not a part of it.
      expect(_find('vespertv://play?channel=TSN', channels), isNull);
    });

    test('nothing to look for, or a broken link', () {
      expect(_find('vespertv://play', channels), isNull);
      expect(_find('vespertv://play?stream_id=', channels), isNull);
      expect(_find('vespertv://play?channel=%20', channels), isNull);
      expect(_find('vespertv://play?channel=%E9', channels), isNull);
    });

    test("a channel's own link finds it again", () {
      final withId = _channel('b', 'x', 'A & B + C', streamId: '77');
      expect(PlayLink.of(withId), 'vespertv://play?stream_id=77');
      final m3u = _channel('b', 'ch_3', 'A & B + C #1');
      final link = PlayLink.of(m3u, playlistName: 'Cabin & Co');
      expect(
          link,
          'vespertv://play?channel=A%20%26%20B%20%2B%20C%20%231'
          '&playlist=Cabin%20%26%20Co');
      expect(_find(link, [...channels, m3u])?.id, 'b::ch_3');
    });
  });

  group('for the viewer in use', () {
    late Directory temp;
    late _DirStorage storage;
    late PlaylistManager manager;
    late CatalogDatabase catalog;
    late AppPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      temp = await Directory.systemTemp.createTemp('vesper_chlink_');
      addTearDown(() => temp.delete(recursive: true));
      storage = _DirStorage(temp);
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
      addTearDown(catalog.close);
      manager = PlaylistManager(storage, catalog);
      addTearDown(manager.dispose);
      Future<void> add(String id, String name, int order,
          Map<String, String> channels) async {
        final file = File('${temp.path}/$id.m3u');
        await file.writeAsString([
          '#EXTM3U',
          for (final e in channels.entries) ...[
            '#EXTINF:-1 group-title="${e.value}",${e.key}',
            'http://x/$id/${e.key.hashCode}.ts',
          ],
          '',
        ].join('\n'));
        await manager.addPlaylist(PlaylistProfile(
            id: id,
            name: name,
            mode: 'm3u',
            m3uUrl: Uri.file(file.path).toString(),
            sortOrder: order,
            createdAt: DateTime(2026)));
        await manager.loadPlaylist(id);
      }

      await add('p', 'Home', 0, {
        'CNN': 'NEWS',
        'Hidden One': 'HIDDEN',
        'Vault One': 'VAULT',
        'Gone Channel': 'NEWS',
      });
      await add('q', 'Cabin', 1, {'CNN': 'NEWS', 'Cabin TV': 'NEWS'});
      await storage.setHiddenGroups('p', {'HIDDEN'});
      manager.applyActiveViewer();
      await manager.setGroupLocked('p', 'VAULT', true);
      await manager.setChannelsHidden(
          manager.channels.where((c) => c.name == 'Gone Channel').toList(),
          true);
    });

    Future<String?> resolve(String query) async =>
        (await PlayLink.resolve(Uri.parse('vespertv://play?$query'), manager))
            ?.playlistId;

    test('what the viewer sees plays, the first playlist first', () async {
      expect(await resolve('channel=CNN'), 'p');
      expect(await resolve('channel=CNN&playlist=cabin'), 'q');
      expect(await resolve('channel=Cabin%20TV'), 'q');
    });

    test('hidden and PIN-locked channels are refused', () async {
      expect(await resolve('channel=Hidden%20One'), isNull);
      expect(await resolve('channel=Gone%20Channel'), isNull);
      expect(await resolve('channel=Vault%20One'), isNull);
      // Also once the PIN opened the group: the link comes from outside.
      manager.openGroupLock('p', 'VAULT');
      expect(await resolve('channel=Vault%20One'), isNull);
    });

    test("a playlist off for this profile is not this viewer's", () async {
      await manager.setPlaylistShown('q', false);
      expect(await resolve('channel=Cabin%20TV'), isNull);
      expect(await resolve('channel=CNN&playlist=Cabin'), isNull);
      expect(await resolve('channel=CNN'), 'p');
    });

    test('the waiting link: played full screen, or a notice', () async {
      const native = MethodChannel('vespertv/launcher');
      String? pending;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(native, (call) async {
        if (call.method == 'hasLink') return pending != null;
        if (call.method != 'takeLink') return null;
        final link = pending;
        pending = null;
        return link;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      final opened = <LauncherCard>[];
      var ready = false;
      final launcher = LauncherChannels.instance
        // An Android phone: links work there too, not only on TVs.
        ..debugAndroid = true
        ..attach(
            storage: storage,
            playback: PlaybackService(storage, manager),
            playlist: manager,
            hub: ArchiveService(storage),
            prefs: prefs)
        ..canOpen = (() => ready)
        ..open = ((card) async => opened.add(card));
      addTearDown(() {
        launcher
          ..debugAndroid = null
          ..canOpen = (() => false)
          ..open = null;
        TopNotice.current.value = null;
      });

      pending = 'vespertv://play?channel=cnn&playlist=Cabin';
      expect(await launcher.hasPendingLink, isTrue);
      await launcher.openPending();
      expect(opened, isEmpty, reason: 'not before a viewer is picked');
      ready = true;
      await launcher.openPending();
      expect(opened.single.type, 'channel');
      expect(opened.single.channel!.id, startsWith('q::'));
      expect(launcher.openedRecently, isTrue);
      expect(TopNotice.current.value, isNull);

      pending = 'vespertv://play?channel=Vault%20One';
      await launcher.openPending();
      expect(opened.length, 1);
      expect(TopNotice.current.value?.text, 'Channel not found for this link');

      // The launcher's own links stay TV only: on a phone they are taken
      // and dropped, never opened.
      prefs.isTelevision = false;
      pending = 'vespertv://launcher/find?q=cnn';
      await launcher.openPending();
      pending = 'vespertv://launcher?k=fav:q::cnn';
      await launcher.openPending();
      expect(opened.length, 1);
      expect(await launcher.hasPendingLink, isFalse);
    });

    Future<void> showDialogFor(WidgetTester tester, {required bool tv}) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      prefs.isTelevision = tv;
      final cnn = manager.channels.firstWhere((c) => c.name == 'CNN');
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<PlaylistManager>.value(value: manager),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showChannelLinkDialog(context, cnn),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('the TV shows the link and a QR code', (tester) async {
      await showDialogFor(tester, tv: true);
      expect(find.text('vespertv://play?channel=CNN&playlist=Home'),
          findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('Copy link'), findsNothing);
      expect(tester.getRect(find.text('Close')).bottom, lessThan(540));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a phone or computer can copy it', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await showDialogFor(tester, tv: false);
      await tester.ensureVisible(find.text('Copy link'));
      await tester.tap(find.text('Copy link'));
      await tester.pumpAndSettle();
      expect(copied, 'vespertv://play?channel=CNN&playlist=Home');
      expect(find.text('Link copied'), findsOneWidget);
    });
  });
}
