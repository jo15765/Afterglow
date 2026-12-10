import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/media_server_api.dart';
import 'package:nox_iptv/services/music/music_catalog.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_server_catalog.dart';
import 'package:nox_iptv/services/music_server/music_server.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/youtube_streams.dart' show MusicAudioStream;
import 'package:nox_iptv/utils/app_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Apple's side of the V-Musik server (owner, 2026-12-06: "They log that
/// login into media hub jellyfin server and media hub shows a new media tab
/// for music"): Media Hub adds the box, keeps it out of its own rows, and
/// V-Musik plays from it; dev-notes/vmusik-server.md.
class _Catalog implements MusicCatalog {
  @override
  bool get signedIn => false;
  @override
  Future<List<MusicShelf>> home() async => const [
        MusicShelf('From the box',
            [MusicTrack(videoId: 'abcdefghijk', title: 'Song')]),
      ];
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late MusicServer box;

  setUp(() async {
    HttpOverrides.global = null; // the test binding fakes HTTP otherwise
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    box = MusicServer(
      storage: storage,
      profiles: () => [
        ViewerProfile(
            id: 'main',
            name: 'Main',
            colorIndex: 0,
            isRestricted: false,
            createdAt: DateTime(2026)),
      ],
      catalogFor: (_) => _Catalog(),
      audio: (id) async => MusicAudioStream(
          playlist: Uri.parse('http://127.0.0.1:1/$id.m3u8'),
          until: DateTime.now().add(const Duration(hours: 1)),
          gainDb: -2),
      deviceName: () async => 'Living room',
      defaultPort: 0,
    );
    await box.load();
    await box.setOn(true);
  });

  tearDown(() async {
    await box.setOn(false);
    ServerMusicCatalog.use(null);
    debugAppStoreBuild = null;
  });

  String base() => 'http://127.0.0.1:${box.port}';

  test('Media Hub signs in to the box as a music server', () async {
    debugAppStoreBuild = true; // an iPhone / Apple TV
    final source =
        await MediaServerApi().connect(base(), 'main', box.passwordFor('main'));
    expect(source.name, 'V-Musik (Living room)');
    expect(source.description, 'V-Musik · Main');
    expect(source.catalogs, isEmpty);
    expect(source.server!.kind, MediaServerKind.jellyfin);
    expect(source.server!.music, isTrue);
    expect(source.manifestUrl, startsWith(base()));
    // Saved and read back, it stays a music server.
    final again = ArchiveSource.fromJson(
        jsonDecode(jsonEncode(source.toJson())) as Map<String, dynamic>);
    expect(again.server!.music, isTrue);
  });

  test('a wrong password is a wrong password', () async {
    await expectLater(
        MediaServerApi().connect(base(), 'Main', 'nope'), throwsA(anything));
  });

  test('a plain Jellyfin server is not taken for a music server', () async {
    final jellyfin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    jellyfin.listen((r) async {
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode({
        'ServerName': 'Basement',
        'Version': '10.10.7',
        'ProductName': 'Jellyfin Server',
        'Id': 'x',
      }));
      await r.response.close();
    });
    final found =
        await MediaServerApi().discover('http://127.0.0.1:${jellyfin.port}');
    expect(found.kind, MediaServerKind.jellyfin);
    expect(found.music, isFalse);
    await jellyfin.close(force: true);
  });

  test('Media Hub keeps it out of its rows and hands it to V-Musik', () async {
    debugAppStoreBuild = true;
    final music =
        await MediaServerApi().connect(base(), 'Main', box.passwordFor('main'));
    const movies = ArchiveSource(
      manifestUrl: 'http://films.example#u1',
      name: 'Films',
      server: MediaServerLogin(
          kind: MediaServerKind.jellyfin,
          userId: 'u1',
          token: 't',
          deviceId: 'd'),
    );
    await storage
        .setArchiveSourcesJson(jsonEncode([movies.toJson(), music.toJson()]));
    final hub = ArchiveService(storage);
    expect(hub.sources, hasLength(2));
    expect(hub.enabledSources.map((s) => s.name), ['Films']);
    expect(hub.musicServer!.manifestUrl, music.manifestUrl);
  });

  test('Second address: kept with the music server, never a plain one',
      () async {
    debugAppStoreBuild = true;
    final music =
        await MediaServerApi().connect(base(), 'Main', box.passwordFor('main'));
    const movies = ArchiveSource(
      manifestUrl: 'http://films.example#u1',
      name: 'Films',
      server: MediaServerLogin(
          kind: MediaServerKind.jellyfin,
          userId: 'u1',
          token: 't',
          deviceId: 'd'),
    );
    await storage
        .setArchiveSourcesJson(jsonEncode([movies.toJson(), music.toJson()]));
    final hub = ArchiveService(storage);
    await hub.setMusicServerAddresses(
        music.manifestUrl, ['http://100.101.1.2:8097']);
    await hub.setMusicServerAddresses(
        movies.manifestUrl, ['http://100.101.1.2:8097']);
    final again = ArchiveService(storage);
    expect(again.musicServer!.server!.addresses, ['http://100.101.1.2:8097']);
    expect(again.sources.firstWhere((s) => s.name == 'Films').server!.addresses,
        isEmpty);
    // The box's own info names where it answers: the catalog learns them.
    final catalog = ServerMusicCatalog(
        base: base(),
        token: (await MediaServerApi()
                .connect(base(), 'Main', box.passwordFor('main')))
            .server!
            .token);
    await catalog.info();
    expect(catalog.addresses.first, base());
  });

  test('Apple: V-Musik asks the box, and has no music without one', () async {
    debugAppStoreBuild = true;
    ServerMusicCatalog.use(null);
    expect(MusicCatalog.current, same(MusicCatalog.none));
    expect(MusicCatalog.available, isFalse);
    await expectLater(
        MusicCatalog.current.home(), throwsA(isA<MusicUnavailable>()));
    expect(await resolveMusicAudio('abcdefghijk'), isNull);

    final music =
        await MediaServerApi().connect(base(), 'Main', box.passwordFor('main'));
    final catalog = ServerMusicCatalog(
        base: music.manifestUrl.split('#').first,
        token: music.server!.token,
        name: music.name);
    ServerMusicCatalog.use(catalog);
    expect(MusicCatalog.available, isTrue);
    expect(MusicCatalog.current, same(catalog));
    expect((await MusicCatalog.current.home()).single.title, 'From the box');
    final audio = await resolveMusicAudio('abcdefghijk');
    expect(audio!.playlist.path, '/Audio/abcdefghijk/main.m3u8');
    expect(audio.gainDb, -2);
    // The same server and token keep the catalog already in use.
    ServerMusicCatalog.use(ServerMusicCatalog(
        base: catalog.base, token: catalog.token, name: 'again'));
    expect(MusicCatalog.current, same(catalog));
  });

  test('Android and computers: adding the box says why it does nothing',
      () async {
    debugAppStoreBuild = false;
    await expectLater(
        MediaServerApi().connect(base(), 'Main', box.passwordFor('main')),
        throwsA(predicate((e) => '$e'.contains('V-Musik server'))));
  });

  test('a V-Musik server is still one after an older build dropped the flag',
      () {
    const synced = ArchiveSource(
      manifestUrl: 'http://box.example:8097#u1',
      name: 'V-Musik (Living room)',
      description: 'V-Musik · Main',
      server: MediaServerLogin(
          kind: MediaServerKind.jellyfin,
          userId: 'u1',
          token: 't',
          deviceId: 'd'),
    );
    expect(synced.isMusicServer, isTrue);
    const films = ArchiveSource(
      manifestUrl: 'http://films.example#u1',
      name: 'Films',
      description: 'Jellyfin · Main',
      server: MediaServerLogin(
          kind: MediaServerKind.jellyfin,
          userId: 'u1',
          token: 't',
          deviceId: 'd'),
    );
    expect(films.isMusicServer, isFalse);
  });

  test('a box added again at a new address takes over', () async {
    ArchiveSource box(String address) => ArchiveSource(
          manifestUrl: '$address#u1',
          name: 'V-Musik',
          description: 'V-Musik · Main',
          server: const MediaServerLogin(
              kind: MediaServerKind.jellyfin,
              userId: 'u1',
              token: 't',
              deviceId: 'd',
              music: true),
        );
    await storage.setArchiveSourcesJson(jsonEncode([
      box('http://192.168.1.20:8097').toJson(),
      box('http://100.101.102.103:8097').toJson(),
    ]));
    expect(ArchiveService(storage).musicServer!.manifestUrl,
        startsWith('http://100.101.102.103:8097'));
  });

  test('Android and computers keep asking YouTube Music themselves', () {
    debugAppStoreBuild = false;
    final mine = _Catalog();
    MusicCatalog.debugOverride = mine;
    addTearDown(() => MusicCatalog.debugOverride = null);
    ServerMusicCatalog.use(
        ServerMusicCatalog(base: 'http://box.example:8097', token: 't'));
    expect(MusicCatalog.current, same(mine));
  });
}
