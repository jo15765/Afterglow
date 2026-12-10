import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_playback.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_left_out.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/usenet_streams.dart';
import 'package:nox_iptv/widgets/archive_stream_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// di5cord20 (Discord, LOG-ZY594F): AIOStreams' usenet ("Stremio NNTP") sent
/// 9 streams with `nzbUrl` + `servers` and no `url`: none was listed. Android
/// plays them through the Nuvio usenet engine (UsenetEngine.kt); elsewhere
/// the picker says "Usenet only".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final usenet = UsenetStreams.instance;

  tearDown(() {
    usenet.debugSupported = null;
    usenet.debugOpen = null;
    usenet.debugClose = null;
  });

  const nzbRow = {
    'name': 'AIOStreams\nUsenet 4K',
    'title': 'The.Odyssey.2026.2160p.mkv',
    'nzbUrl': 'https://aio.example/nzb/abc.nzb',
    'servers': ['nntps://user:pass@news.example:563/20', ''],
    'fileIdx': 1,
    'fileMustInclude': 'Odyssey',
    'behaviorHints': {'videoSize': 1234, 'bingeGroup': 'aio|nzb'},
  };

  test('a usenet stream: no link, the NZB, its servers and file', () {
    final s = ArchiveStream.fromJson(nzbRow)!;
    expect(s.isUsenet, isTrue);
    expect(s.url, isEmpty);
    expect(s.nzbUrl, 'https://aio.example/nzb/abc.nzb');
    expect(s.servers, ['nntps://user:pass@news.example:563/20']);
    expect(s.fileIdx, 1);
    expect(s.fileMustInclude, 'Odyssey');
    expect(s.sizeBytes, 1234);
    // Another file of the same NZB is another stream.
    final other = ArchiveStream.fromJson({...nzbRow, 'fileIdx': 2})!;
    expect(other.identity, isNot(s.identity));
    // Saved and read back (Resume keeps the choice).
    final again = ArchiveStream.fromJson(s.toJson())!;
    expect(again.identity, s.identity);
    expect(again.servers, s.servers);
    // Not a web link: not a stream.
    expect(ArchiveStream.fromJson({'nzbUrl': 'ftp://x/a.nzb'}), isNull);
    // A normal link stays a normal stream.
    final web = ArchiveStream.fromJson(
        {'url': 'https://cdn.example/a.mkv', 'nzbUrl': 'https://x/a.nzb'})!;
    expect(web.isUsenet, isFalse);
    expect(web.url, 'https://cdn.example/a.mkv');
  });

  Future<(List<ArchiveStream>, ArchiveLeftOut?)> fetch() async {
    final api = ArchiveApiService(
        client: MockClient((r) async => http.Response(
            jsonEncode({
              'streams': [
                nzbRow,
                {...nzbRow, 'fileIdx': 2},
                {'infoHash': 'abc'},
              ]
            }),
            200)));
    ArchiveLeftOut? left;
    final streams = await api.fetchStreams(
        'https://aio.example', ArchiveType.movie, 'tt36413910',
        onLeftOut: (l) => left = l);
    return (streams, left);
  }

  test('listed where the engine plays them (Android)', () async {
    usenet.debugSupported = true;
    final (streams, left) = await fetch();
    expect(streams.where((s) => s.isUsenet), hasLength(2));
    // Only the torrent entry was left out.
    expect(left?.chip(), 'Torrents only');
  });

  test('left out and counted elsewhere: "Usenet only"', () async {
    usenet.debugSupported = false;
    final (streams, left) = await fetch();
    expect(streams, isEmpty);
    // Usenet's word wins over the torrent entry beside it.
    expect(left?.chip(), 'Usenet only');
    final session = ArchiveStreamSession(isCurrent: () => true);
    session.statuses['aio'] = ArchiveSourceStatus.loading;
    session.finish('aio', const [], leftOut: left);
    expect(session.leftOut.keys, ['aio']);
    expect(session.onlyLeftOut, isNotNull);
    expect(onlySkippedMessage(session), usenetOnlyMessage());
    session.dispose();
  });

  group('playing', () {
    late ArchiveService service;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      service = ArchiveService(storage);
    });
    tearDown(() => service.dispose());

    const source = ArchiveSource(
        manifestUrl: 'https://aio.example/manifest.json', name: 'AIOStreams');

    test('opens on the engine and plays its local link', () async {
      UsenetRequest? asked;
      usenet.debugOpen = (r) async {
        asked = r;
        return const UsenetSession(
            id: 's1', url: 'http://127.0.0.1:4100/stream/s1/a.mkv', size: 99);
      };
      final link = await resolveArchiveOption(
          service,
          ArchiveStreamOption(
              source: source, stream: ArchiveStream.fromJson(nzbRow)!),
          episode: const ArchiveVideo(
              id: 'tt1:1:3', title: 'Ep 3', season: 1, episode: 3));
      expect(link.url, 'http://127.0.0.1:4100/stream/s1/a.mkv');
      expect(link.totalBytes, 99);
      expect(asked!.nzbUrl, 'https://aio.example/nzb/abc.nzb');
      expect(asked!.servers, ['nntps://user:pass@news.example:563/20']);
      expect(asked!.fileIdx, 1);
      expect(asked!.season, 1);
      expect(asked!.episode, 3);
      expect(asked!.toMap()['fileMustInclude'], 'Odyssey');

      // The player moved on: that session closes, an unknown link doesn't.
      final closed = <String>[];
      usenet.debugClose = closed.add;
      usenet.leave('https://cdn.example/other.mkv');
      expect(closed, isEmpty);
      usenet.leave(link.url);
      usenet.leave(link.url);
      expect(closed, ['s1']);
    });

    test('a release the engine can\'t read fails as UsenetOpenFailed',
        () async {
      usenet.debugOpen =
          (_) async => throw const UsenetOpenFailed('articles missing');
      await expectLater(
          resolveArchiveOption(
              service,
              ArchiveStreamOption(
                  source: source, stream: ArchiveStream.fromJson(nzbRow)!)),
          throwsA(isA<UsenetOpenFailed>()));
    });
  });
}
