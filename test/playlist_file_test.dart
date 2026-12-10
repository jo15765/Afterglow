import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/local_playlist_files.dart';
import 'package:nox_iptv/services/m3u_parser.dart';
import 'package:nox_iptv/services/playlist_file_import.dart';

/// Add Playlist > File (2026-12-05): the light check, the copy and its
/// name, what counts as a playlist from a file, and the clean-up.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vesper_file_test_');
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });

  Future<File> write(String name, Object content) async {
    final file = File('${temp.path}/$name');
    if (content is String) {
      await file.writeAsString(content);
    } else {
      await file.writeAsBytes(content as List<int>);
    }
    return file;
  }

  const m3u = '#EXTM3U url-tvg="https://example.com/guide.xml"\n'
      '#EXTINF:-1 tvg-id="one" group-title="News",One\n'
      'https://example.com/one.ts\n';

  test('the light check: channel lists pass, HLS and other files do not',
      () async {
    Future<PlaylistFileProblem?> check(String name, Object content) async =>
        PlaylistFileImport.problemOf(await write(name, content));

    expect(await check('a.m3u', m3u), isNull);
    // Byte order mark, CRLF, comments and blank lines before the first entry.
    expect(
        await check('b.m3u',
            '\uFEFF#EXTM3U\r\n\r\n# my list\r\n#EXTINF:-1,One\r\nhttp://x/1\r\n'),
        isNull);
    // No #EXTM3U line at all: still a list.
    expect(await check('c.txt', '#EXTINF:-1,One\nhttp://x/1\n'), isNull);
    // One stream's segments, or its qualities: #EXT-X- comes first.
    expect(
        await check('media.m3u8',
            '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXTINF:6.0,\nseg0.ts\n'),
        PlaylistFileProblem.hls);
    expect(
        await check('master.m3u8',
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\nlow.m3u8\n'),
        PlaylistFileProblem.hls);
    expect(await check('page.html', '<!doctype html><html></html>'),
        PlaylistFileProblem.notPlaylist);
    expect(await check('list.json', '["https://x/1"]'),
        PlaylistFileProblem.notPlaylist);
    expect(await check('empty.m3u', ''), PlaylistFileProblem.empty);
    expect(await check('blank.m3u', '\n\n  \n'), PlaylistFileProblem.empty);
    // A big file without line breaks (a video): only its first 4 MB are read.
    expect(await check('video.m3u', List<int>.filled(5 * 1024 * 1024, 0x41)),
        PlaylistFileProblem.notPlaylist);
  });

  test('a picked file is copied under its own name and keeps working',
      () async {
    final source = await write('My List.m3u', m3u);
    final files = PlaylistFileImport(
        destination: temp,
        picker: () async => (path: source.path, name: 'My List.m3u'));
    final picked = (await files.pick())!;
    expect(picked.name, 'My List.m3u');
    expect(picked.suggestedName, 'My List');
    expect(picked.size, utf8.encode(m3u).length);
    expect(p(picked.file.parent.path), endsWith('imported_playlists'));
    expect(picked.file.path, isNot(source.path));
    final url = picked.file.uri.toString();
    expect(LocalPlaylistFiles.isCopyUrl(url), isTrue);
    expect(LocalPlaylistFiles.isLocalCopy(url), isTrue);
    expect(LocalPlaylistFiles.pickedNameOf(url), 'My List.m3u');
    // The original can go: the playlist reads the copy (Update Content too).
    await source.delete();
    final channels = await M3uParser.fetchAndParse(url, playlistId: 'f');
    expect(channels.single.url, 'https://example.com/one.ts');
    // Leaving Add Playlist without adding deletes it.
    await files.discard(picked);
    expect(await picked.file.exists(), isFalse);
  });

  test('a picked HLS manifest or web page leaves no copy behind', () async {
    for (final content in [
      '#EXTM3U\n#EXT-X-TARGETDURATION:8\nsegment.ts\n',
      '<html><body>Sign in</body></html>',
    ]) {
      final source = await write('bad.m3u8', content);
      final files = PlaylistFileImport(
          destination: temp,
          picker: () async => (path: source.path, name: 'bad.m3u8'));
      await expectLater(files.pick(), throwsA(isA<PlaylistFileException>()));
      final dir = Directory('${temp.path}/imported_playlists');
      expect(
          await dir.exists() ? await dir.list().toList() : const [], isEmpty);
    }
    final cancelled =
        PlaylistFileImport(destination: temp, picker: () async => null);
    expect(await cancelled.pick(), isNull);
  });

  test('names: picked name, older copies, safe file names', () {
    final dir = Platform.isWindows
        ? r'C:\data\imported_playlists'
        : '/data/imported_playlists';
    String url(String name) => Uri.file('$dir${Platform.pathSeparator}$name',
            windows: Platform.isWindows)
        .toString();
    expect(LocalPlaylistFiles.pickedNameOf(url('1733400000000000-My List.m3u')),
        'My List.m3u');
    // Import from storage's copies have only a number.
    expect(
        LocalPlaylistFiles.pickedNameOf(url('1733400000000000.m3u')), isNull);
    expect(LocalPlaylistFiles.isCopyUrl(url('1733400000000000.m3u')), isTrue);
    expect(
        LocalPlaylistFiles.isCopyUrl('https://example.com/list.m3u'), isFalse);
    expect(
        LocalPlaylistFiles.isCopyUrl(Uri.file('/sdcard/list.m3u').toString()),
        isFalse);
    final old = PlaylistProfile(
        id: 'old',
        name: 'USB list',
        mode: 'm3u',
        m3uUrl: url('1733400000000000.m3u'),
        sortOrder: 0,
        createdAt: DateTime(2026));
    expect(LocalPlaylistFiles.isFilePlaylist(old), isTrue);
    expect(LocalPlaylistFiles.displayName(old), 'USB list');
    expect(
        LocalPlaylistFiles.isFilePlaylist(
            old.copyWith(m3uUrl: 'https://example.com/list.m3u')),
        isFalse);
    expect(
        LocalPlaylistFiles.isFilePlaylist(PlaylistProfile(
            id: 'flag',
            name: 'Flagged',
            mode: 'm3u',
            m3uUrl: 'https://example.com/list.m3u',
            sortOrder: 0,
            createdAt: DateTime(2026),
            localFile: true)),
        isTrue);

    expect(
        LocalPlaylistFiles.safeFileName('a/b\\c:d*e?.m3u'), 'a_b_c_d_e_.m3u');
    expect(LocalPlaylistFiles.safeFileName('  .hidden.m3u. '), 'hidden.m3u');
    expect(LocalPlaylistFiles.safeFileName('   '), 'playlist.m3u');
    expect(LocalPlaylistFiles.safeFileName('Κανάλια ελληνικά.m3u'),
        'Κανάλια ελληνικά.m3u');
    final long = LocalPlaylistFiles.safeFileName('${'x' * 200}.m3u8');
    expect(long.length, 80);
    expect(long, endsWith('.m3u8'));
  });

  test('the flag goes through JSON and copyWith, and only when set', () {
    final profile = PlaylistProfile(
        id: 'f',
        name: 'File',
        mode: 'm3u',
        m3uUrl: 'file:///x/imported_playlists/1-a.m3u',
        sortOrder: 0,
        createdAt: DateTime(2026),
        localFile: true);
    expect(profile.toJson()['localFile'], isTrue);
    expect(PlaylistProfile.fromJson(profile.toJson()).localFile, isTrue);
    expect(profile.copyWith(name: 'B').localFile, isTrue);
    final plain = profile.copyWith(localFile: false);
    expect(plain.toJson().containsKey('localFile'), isFalse);
    expect(PlaylistProfile.fromJson(plain.toJson()).localFile, isFalse);
  });

  test('which entries stay on this device', () async {
    final copy = await File('${temp.path}/imported_playlists/5-a.m3u')
        .create(recursive: true);
    final here = copy.uri.toString();
    // Another device's copy synced by an older build: a path like ours, no
    // such file here. Leaving it out would delete it on its own device.
    final elsewhere =
        File('${temp.path}/imported_playlists/9-b.m3u').uri.toString();
    expect(
        LocalPlaylistFiles.isDeviceOnlyEntry(
            {'id': 'a', 'mode': 'm3u', 'm3uUrl': here}),
        isTrue);
    expect(
        LocalPlaylistFiles.isDeviceOnlyEntry(
            {'id': 'b', 'mode': 'm3u', 'm3uUrl': elsewhere}),
        isFalse);
    expect(
        LocalPlaylistFiles.isDeviceOnlyEntry(
            {'id': 'c', 'mode': 'm3u', 'm3uUrl': elsewhere, 'localFile': true}),
        isTrue);
    expect(
        LocalPlaylistFiles.isDeviceOnlyEntry(
            {'id': 'd', 'mode': 'm3u', 'm3uUrl': 'https://example.com/l'}),
        isFalse);
    expect(
        LocalPlaylistFiles.isDeviceOnlyEntry(
            {'id': 'e', 'mode': 'xtream', 'm3uUrl': here}),
        isFalse);
    expect(LocalPlaylistFiles.isDeviceOnlyEntry('nonsense'), isFalse);
  });

  test('unused copies older than a day are pruned, nothing else', () async {
    final local = LocalPlaylistFiles(destination: temp);
    final dir = await (await local.directory).create(recursive: true);
    Future<File> copy(String name, {bool old = true}) async {
      final f = await File('${dir.path}/$name').writeAsString(m3u);
      if (old) {
        await f
            .setLastModified(DateTime.now().subtract(const Duration(days: 2)));
      }
      return f;
    }

    final used = await copy('1-used.m3u');
    final orphan = await copy('2-orphan.m3u');
    final fresh = await copy('3-just-picked.m3u', old: false);
    final outside = await File('${temp.path}/keep.m3u').writeAsString(m3u);
    await outside
        .setLastModified(DateTime.now().subtract(const Duration(days: 2)));
    final removed = await local.pruneUnused([
      PlaylistProfile(
          id: 'u',
          name: 'Used',
          mode: 'm3u',
          m3uUrl: used.uri.toString(),
          sortOrder: 0,
          createdAt: DateTime(2026)),
      PlaylistProfile(
          id: 'x',
          name: 'Xtream',
          mode: 'xtream',
          sortOrder: 1,
          createdAt: DateTime(2026)),
    ]);
    expect(removed, 1);
    expect(await used.exists(), isTrue);
    expect(await orphan.exists(), isFalse);
    expect(await fresh.exists(), isTrue);
    expect(await outside.exists(), isTrue);
  });

  test('a backup or transfer restore keeps the picked name', () async {
    final from = LocalPlaylistFiles(destination: Directory('${temp.path}/a'));
    final original =
        await (await from.newCopy('Sports, 4K.m3u')).create(recursive: true);
    await original.writeAsString(m3u);
    final profile = PlaylistProfile(
        id: 'f',
        name: 'Sports',
        mode: 'm3u',
        m3uUrl: original.uri.toString(),
        sortOrder: 0,
        createdAt: DateTime(2026),
        localFile: true);
    final data = await from.export([profile]);
    final to = LocalPlaylistFiles(destination: Directory('${temp.path}/b'));
    final restored = (await to.restore([profile], data)).single;
    expect(restored.m3uUrl, isNot(profile.m3uUrl));
    expect(restored.localFile, isTrue);
    expect(LocalPlaylistFiles.pickedNameOf(restored.m3uUrl), 'Sports, 4K.m3u');
    expect(await File.fromUri(Uri.parse(restored.m3uUrl!)).readAsString(), m3u);
  });

  test('size labels', () {
    expect(PlaylistFileImport.sizeLabel(120), '1 KB');
    expect(PlaylistFileImport.sizeLabel(840 * 1024), '840 KB');
    expect(PlaylistFileImport.sizeLabel(12900000), '12.3 MB');
    expect(PlaylistFileImport.sizeLabel(150 * 1024 * 1024), '150 MB');
  });
}

String p(String path) => path.replaceAll('\\', '/');
