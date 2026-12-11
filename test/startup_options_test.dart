import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/music/music_server_catalog.dart';
import 'package:nox_iptv/utils/app_store.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  PlaylistProfile profile({bool? autoSync}) => PlaylistProfile(
        id: 'p1',
        name: 'Main',
        mode: 'xtream',
        sortOrder: 0,
        createdAt: DateTime(2026),
        autoSync: autoSync ?? false,
      );

  test('Update automatically is saved with the playlist, off by default', () {
    expect(profile().autoSync, isFalse);
    final on = PlaylistProfile.fromJson(profile(autoSync: true).toJson());
    expect(on.autoSync, isTrue);
    expect(profile().copyWith(autoSync: true).autoSync, isTrue);

    final old = profile().toJson()..remove('autoSync');
    expect(PlaylistProfile.fromJson(old).autoSync, isFalse);
  });

  test('Open on: saved choice, hidden section falls back to TV', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    expect(prefs.startSection, 'tv');

    prefs.setStartSection('sports');
    expect(prefs.effectiveStartSection, 'sports');

    prefs.setStartSection('movies');
    expect(prefs.effectiveStartSection, 'movies');
    prefs.setHideMovies(true);
    expect(prefs.effectiveStartSection, 'tv');

    prefs.setStartSection('hub');
    prefs.setHideArchive(true);
    expect(prefs.effectiveStartSection, 'tv');
  });

  test('Open on V-Musik: only where V-Musik exists and shows, never synced',
      () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    addTearDown(() => AppPreferences.musicSupported = false);

    AppPreferences.musicSupported = false;
    expect(prefs.availableStartSections.map((s) => s.$1),
        isNot(contains('music')));
    prefs.setStartSection('music');
    expect(prefs.effectiveStartSection, 'tv');

    AppPreferences.musicSupported = true;
    expect(prefs.availableStartSections.map((s) => s.$1), contains('music'));
    expect(prefs.effectiveStartSection, 'music');

    prefs.setHideMusic(true);
    expect(prefs.effectiveStartSection, 'tv');
    expect(prefs.availableStartSections.map((s) => s.$1),
        isNot(contains('music')));
    prefs.setHideMusic(false);

    debugAppStoreBuild = true;
    AppPreferences.musicSupported = false;
    AppPreferences.musicFromServer = true;
    addTearDown(() {
      debugAppStoreBuild = null;
      AppPreferences.musicFromServer = false;
      ServerMusicCatalog.use(null);
    });
    ServerMusicCatalog.use(null);
    expect(prefs.availableStartSections.map((s) => s.$1),
        isNot(contains('music')));
    expect(prefs.effectiveStartSection, 'tv');
    ServerMusicCatalog.use(
        ServerMusicCatalog(base: 'http://box.example:8097', token: 't'));
    expect(prefs.availableStartSections.map((s) => s.$1), contains('music'));
    expect(prefs.effectiveStartSection, 'music');
    ServerMusicCatalog.use(null);
    debugAppStoreBuild = null;
    AppPreferences.musicFromServer = false;
    AppPreferences.musicSupported = true;

    final synced = storage.exportForSync();
    expect(synced.keys, isNot(contains('vesper_start_section')));
  });
}
