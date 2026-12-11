import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel.dart';
import '../models/playlist_profile.dart';
import '../models/viewer_profile.dart';
import '../models/profile_copy.dart';
import 'profile_photos.dart';
import 'local_playlist_files.dart';
import 'playlist_user_agent.dart';
import 'sync_profile_match.dart' show syncProfileNameKey;
import '../utils/adult_groups.dart';
import '../utils/app_store.dart';
import '../utils/constants.dart';
import 'auto_start.dart';

class StorageService {
  StorageService({ProfilePhotos? photos, LocalPlaylistFiles? localPlaylists})
      : profilePhotos = photos ?? ProfilePhotos(),
        localPlaylists = localPlaylists ?? LocalPlaylistFiles();
  late SharedPreferences _prefs;
  void Function()? onSportsNotificationsChanged;
  Future<void> Function(String viewer, String data)? persistGameReminders;
  Future<void> _sportsChanged(Future<Object?> write) async {
    await write;
    onSportsNotificationsChanged?.call();
  }

  bool getPhoneGameReminders() =>
      _prefs.getBool(_vk('vesper_phone_game_reminders')) ?? true;
  bool getPhoneGoalAlerts() =>
      _prefs.getBool(_vk('vesper_phone_goal_alerts')) ?? true;
  Future<void> setPhoneGameReminders(bool value) =>
      _sportsChanged(_prefs.setBool(_vk('vesper_phone_game_reminders'), value));
  Future<void> setPhoneGoalAlerts(bool value) =>
      _sportsChanged(_prefs.setBool(_vk('vesper_phone_goal_alerts'), value));
  String? getGoalPhoneCheckpoint() =>
      _prefs.getString(_vk(_goalPhoneCheckpoint));
  Future<void> setGoalPhoneCheckpoint(String data) async {
    await _prefs.setString(_vk(_goalPhoneCheckpoint), data);
  }

  String sportsViewerKey(String base, String viewer) =>
      _vk(base, viewerId: viewer);
  Directory? _cacheDir;
  final ProfilePhotos profilePhotos;
  final LocalPlaylistFiles localPlaylists;

  Future<Map<String, Object>> withProfilePhotos(
    Map<String, Object> values,
  ) async {
    final snapshots = await localPlaylists.export(getPlaylists());
    return {
      ...values,
      'vesper_profile_photos': await profilePhotos.export(
        getViewerProfiles().where((p) => p.photoVersion > 0).map((p) => p.id),
      ),
      if (snapshots.isNotEmpty) 'vesper_imported_playlists': snapshots,

      _historyFilesKey: await recentlyPlayedFiles(),
      if (await _recordingSettings() case final Map<String, dynamic> r)
        _recordingSettingsKey: r,
    };
  }

  static const _historyFilesKey = 'vesper_history_files';

  static const _recordingSettingsKey = 'vesper_recording_settings';

  Future<File> _recordingsFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/recordings.json');

  Future<Map<String, dynamic>?> _recordingSettings() async {
    try {
      final f = await _recordingsFile();
      if (!await f.exists()) return null;
      final m = jsonDecode(await f.readAsString());
      final settings = m is Map ? m['settings'] : null;
      if (settings is! Map) return null;
      return Map<String, dynamic>.from(settings);
    } catch (_) {
      return null;
    }
  }

  Future<void> _restoreRecordingSettings(Map incoming) async {
    try {
      final f = await _recordingsFile();
      Map<String, dynamic> file = {};
      if (await f.exists()) {
        final m = jsonDecode(await f.readAsString());
        if (m is Map) file = Map<String, dynamic>.from(m);
      }
      final mine = file['settings'] is Map
          ? Map<String, dynamic>.from(file['settings'] as Map)
          : <String, dynamic>{};
      final next = Map<String, dynamic>.from(incoming)..remove('folder');
      final folder = incoming['folder'];
      if (folder is String && folder.startsWith('smb://')) {
        next['folder'] = folder;
      } else if (mine['folder'] is String) {
        next['folder'] = mine['folder'];
      }
      file['settings'] = next;
      file['items'] ??= <Object>[];
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(file));
    } catch (_) {

    }
  }

  Future<void> copyMainToViewer(
    String id,
    Set<ProfileCopy> options, {
    required bool restricted,
  }) async {
    if (id == AppConstants.mainViewerId ||
        !ProfilePhotos.validId(id) ||
        getViewerProfiles().any((p) => p.id == id)) {
      throw ArgumentError('Invalid destination');
    }
    final selected = {...options};
    if (restricted) selected.remove(ProfileCopy.visibility);
    for (final key
        in _prefs.getKeys().where((k) => copyMainKey(k, selected)).toList()) {
      final target = _vk(key, viewerId: id);
      final value = _prefs.get(key);
      switch (value) {
        case String s:
          await _prefs.setString(target, s);
        case bool b:
          await _prefs.setBool(target, b);
        case int n:
          await _prefs.setInt(target, n);
        case double n:
          await _prefs.setDouble(target, n);
        case List<String> l:
          await _prefs.setStringList(target, [...l]);
      }
    }

    final off = {
      for (final p in getViewerProfiles())
        if (!p.isRestricted) ...getPlaylistsOff(viewerId: p.id),
    };
    if (off.isNotEmpty) await setPlaylistsOff(off, viewerId: id);
    if (selected.contains(ProfileCopy.history)) {
      final history = await readCacheFile('recently_played');
      if (history != null) {
        await writeCacheFile('recently_played_vp_$id', history);
      }
    }
  }

  int viewerGroupCount(
    String playlistId,
    String viewerId, {
    bool allowed = false,
  }) =>
      (_prefs.getStringList(
                _vk(
                  '${allowed ? AppConstants.keyShownGroups : AppConstants.keyHiddenGroups}_$playlistId',
                  viewerId: viewerId,
                ),
              ) ??
              [])
          .where((g) => !allowed || !isAdultGroupName(g))
          .length;
  int viewerHiddenChannelCount(String playlistId, String viewerId) =>
      (_prefs.getStringList(
                _vk(
                  '${AppConstants.keyHiddenChannels}_$playlistId',
                  viewerId: viewerId,
                ),
              ) ??
              [])
          .length;

  int viewerGeneration = 0;
  String _activeViewerId = AppConstants.mainViewerId;

  Future<void> init({String? viewerId, bool migrate = true}) async {
    _prefs = await SharedPreferences.getInstance();
    _activeViewerId = viewerId ??
        _prefs.getString(AppConstants.keyActiveViewerId) ??
        AppConstants.mainViewerId;
    if (migrate) {
      await _migrateViewerPalettes();
      await _migrateViewerTabs();
    }
  }

  Future<void> reloadPreferences() => _prefs.reload();

  String episodeAlertsKey(String viewerId) =>
      _vk(AppConstants.keyEpisodeAlerts, viewerId: viewerId);

  String getLanguage() => _prefs.getString(AppConstants.keyLanguage) ?? 'auto';

  Future<void> _migrateViewerPalettes() async {
    if (_prefs.getBool(AppConstants.keyViewerPalettesMigrated) == true) return;
    final legacy = _prefs.getString(AppConstants.keyPaletteId);
    if (legacy != null) {
      for (final viewer in getViewerProfiles()) {
        if (viewer.id == AppConstants.mainViewerId) continue;
        final key = _vk(AppConstants.keyPaletteId, viewerId: viewer.id);
        if (!_prefs.containsKey(key)) await _prefs.setString(key, legacy);
      }
    }
    await _prefs.setBool(AppConstants.keyViewerPalettesMigrated, true);
  }

  static const _viewerTabKeys = [
    AppConstants.keyHideMoviesShows,
    AppConstants.keyHideMovies,
    AppConstants.keyHideShows,
    AppConstants.keyHideLiveTv,
    AppConstants.keyHideSportsTrak,
    AppConstants.keyHideWhatsNew,
    AppConstants.keyHideArchive,
    AppConstants.keyHideRecordings,
    AppConstants.keyHideMultiview,
    AppConstants.keyHideHome,
    AppConstants.keyMinimalist,
    AppConstants.keyMinimalistBefore,
  ];

  Future<void> _migrateViewerTabs() async {
    if (_prefs.getBool(AppConstants.keyViewerTabsMigrated) == true) return;
    for (final viewer in getViewerProfiles()) {
      if (viewer.id == AppConstants.mainViewerId) continue;
      for (final base in _viewerTabKeys) {
        final value = _prefs.get(base);
        final key = _vk(base, viewerId: viewer.id);
        if (value == null || _prefs.containsKey(key)) continue;
        if (value is bool) await _prefs.setBool(key, value);
        if (value is String) await _prefs.setString(key, value);
      }
    }
    await _prefs.setBool(AppConstants.keyViewerTabsMigrated, true);
  }

  Future<Directory> _ensureCacheDir() async {
    final existing = _cacheDir;
    if (existing != null) return existing;
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}/nox_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cacheDir = dir;
    unawaited(_dropLeftoverParts(dir));
    return dir;
  }

  static Future<void> _dropLeftoverParts(Directory dir) async {
    try {
      final before = DateTime.now().subtract(const Duration(minutes: 10));
      await for (final f in dir.list()) {
        if (f is! File || !f.path.endsWith('.part')) continue;
        if ((await f.lastModified()).isBefore(before)) await f.delete();
      }
    } catch (_) {

    }
  }

  Future<void> writeCacheFile(String name, String content) async {
    final dir = await _ensureCacheDir();
    try {
      await _writeWhole(dir, name, content);
    } on PathNotFoundException {

      await dir.create(recursive: true);
      await _writeWhole(dir, name, content);
    }
  }

  static int _cacheWrites = 0;

  Future<void> _writeWhole(Directory dir, String name, String content) async {
    final file = File('${dir.path}/$name.json');
    final part = File('${dir.path}/~${DateTime.now().microsecondsSinceEpoch}'
        '-${_cacheWrites++}.part');
    await part.writeAsString(content, flush: true);
    try {
      await part.rename(file.path);
    } on FileSystemException {

      await file.writeAsString(content);
      await part.delete();
    }
  }

  Future<String?> cacheFilePath(String name) async {
    final dir = await _ensureCacheDir();
    final file = File('${dir.path}/$name.json');
    return await file.exists() ? file.path : null;
  }

  Future<String> rawCachePath(String name, String ext) async =>
      '${(await _ensureCacheDir()).path}/$name.$ext';

  Future<Map<String, String>> recentlyPlayedFiles() async {
    final out = <String, String>{};
    try {
      final dir = await _ensureCacheDir();
      await for (final f in dir.list()) {
        final name = f.uri.pathSegments.last;
        if (f is! File || !isRecentlyPlayedFile(name.replaceAll('.json', ''))) {
          continue;
        }
        try {
          out[name.substring(0, name.length - 5)] = await f.readAsString();
        } catch (_) {}
      }
    } catch (_) {

    }
    return out;
  }

  static bool isRecentlyPlayedFile(String name) =>
      RegExp(r'^recently_played(_vp_[A-Za-z0-9_-]+)?$').hasMatch(name);

  Future<String?> readCacheFile(String name) async {
    final dir = await _ensureCacheDir();
    final file = File('${dir.path}/$name.json');
    if (!await file.exists()) return null;
    try {
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteCacheFile(String name) async {
    final dir = await _ensureCacheDir();
    final file = File('${dir.path}/$name.json');
    if (await file.exists()) {
      await file.delete();
    }
  }

  List<PlaylistProfile> getPlaylists() {
    final raw = _prefs.getString(AppConstants.keyPlaylists);
    if (raw == null || raw.isEmpty) {
      PlaylistUserAgent.instance.notePlaylists(const []);
      return [];
    }
    final decoded = jsonDecode(raw) as List<dynamic>;
    final playlists = decoded
        .map((e) => PlaylistProfile.fromJson(e as Map<String, dynamic>))
        .toList();
    PlaylistUserAgent.instance.notePlaylists(playlists);
    return playlists;
  }

  Future<void> setPlaylists(List<PlaylistProfile> playlists) {
    PlaylistUserAgent.instance.notePlaylists(playlists);
    return _prefs.setString(
      AppConstants.keyPlaylists,
      jsonEncode(playlists.map((p) => p.toJson()).toList()),
    );
  }

  bool _launchWithoutPlaylist = false;
  String? _heldPlaylistForSync;

  Future<void> forgetPlaylistsForLaunch() async {
    _launchWithoutPlaylist = true;
    _heldPlaylistForSync ??= _prefs.getString(AppConstants.keyPlaylists);
    await setPlaylists(<PlaylistProfile>[]);
    await setMigratedToMultiPlaylist(true);
    await clearLastChannelId();
    for (final key in const [
      AppConstants.keyM3uUrl,
      AppConstants.keyEpgUrl,
      AppConstants.keyPlaylistMode,
      AppConstants.keyXtreamServer,
      AppConstants.keyXtreamUsername,
      AppConstants.keyXtreamPassword,
    ]) {
      await _prefs.remove(key);
    }
  }

  bool getMigratedToMultiPlaylist() =>
      _prefs.getBool(AppConstants.keyMigratedToMultiPlaylist) ?? false;
  Future<void> setMigratedToMultiPlaylist(bool value) =>
      _prefs.setBool(AppConstants.keyMigratedToMultiPlaylist, value);

  String? getLegacyM3uUrl() => _prefs.getString(AppConstants.keyM3uUrl);
  String? getLegacyEpgUrl() => _prefs.getString(AppConstants.keyEpgUrl);
  String getLegacyPlaylistMode() =>
      _prefs.getString(AppConstants.keyPlaylistMode) ?? 'm3u';
  String? getLegacyXtreamServer() =>
      _prefs.getString(AppConstants.keyXtreamServer);
  String? getLegacyXtreamUsername() =>
      _prefs.getString(AppConstants.keyXtreamUsername);
  String? getLegacyXtreamPassword() =>
      _prefs.getString(AppConstants.keyXtreamPassword);
  bool getLegacyPlaylistEnabled() =>
      _prefs.getBool(AppConstants.keyPlaylistEnabled) ?? true;
  Set<String> getLegacyHiddenGroups() =>
      (_prefs.getStringList(AppConstants.keyHiddenGroups) ?? []).toSet();
  Set<String> getLegacyFavoritedGroups() =>
      (_prefs.getStringList(AppConstants.keyFavoritedGroups) ?? []).toSet();
  int getLegacySyncFrequencyDays() =>
      _prefs.getInt(AppConstants.keySyncFrequencyDays) ??
      AppConstants.defaultSyncFrequencyDays;
  DateTime? getLegacyLastFullSyncAt() {
    final raw = _prefs.getString(AppConstants.keyLastFullSyncAt);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  int getRefreshInterval() {
    final stored = _prefs.getInt(AppConstants.keyRefreshInterval);

    if (stored == AppConstants.hourlyRefreshMinutes &&
        _prefs.getBool(AppConstants.keyRefreshHourly) != true) {
      return AppConstants.defaultRefreshIntervalMinutes;
    }
    return AppConstants.refreshIntervalOptions.contains(stored)
        ? stored!
        : AppConstants.defaultRefreshIntervalMinutes;
  }

  Future<void> setRefreshInterval(int minutes) async {
    if (minutes == AppConstants.hourlyRefreshMinutes) {
      await _prefs.setBool(AppConstants.keyRefreshHourly, true);
    } else {
      await _prefs.remove(AppConstants.keyRefreshHourly);
    }
    await _prefs.setInt(AppConstants.keyRefreshInterval, minutes);
  }

  String? getTmdbApiKey() => _prefs.getString(AppConstants.keyTmdbApiKey);
  Future<void> setTmdbApiKey(String key) =>
      _prefs.setString(AppConstants.keyTmdbApiKey, key);

  String getJellyseerrUrl() =>
      _prefs.getString(AppConstants.keyJellyseerrUrl) ?? '';
  String getJellyseerrKey() =>
      _prefs.getString(AppConstants.keyJellyseerrKey) ?? '';
  Future<void> setJellyseerr(String url, String key) async {
    if (url.isEmpty || key.isEmpty) {
      await _prefs.remove(AppConstants.keyJellyseerrUrl);
      await _prefs.remove(AppConstants.keyJellyseerrKey);
      return;
    }
    await _prefs.setString(AppConstants.keyJellyseerrUrl, url);
    await _prefs.setString(AppConstants.keyJellyseerrKey, key);
  }

  String getArchivePosterPattern() =>
      _prefs.getString(AppConstants.keyArchivePosterPattern) ?? '';
  Future<void> setArchivePosterPattern(String pattern) =>
      _prefs.setString(AppConstants.keyArchivePosterPattern, pattern);

  String getDispatcharr() =>
      _prefs.getString(AppConstants.keyDispatcharr) ?? '';
  Future<void> setDispatcharr(String json) => json.isEmpty
      ? _prefs.remove(AppConstants.keyDispatcharr)
      : _prefs.setString(AppConstants.keyDispatcharr, json);

  String getDispatcharrSources() =>
      _prefs.getString(AppConstants.keyDispatcharrSources) ?? '';
  Future<void> setDispatcharrSources(String name) =>
      _prefs.setString(AppConstants.keyDispatcharrSources, name);

  String getTuliprox() => _prefs.getString(AppConstants.keyTuliprox) ?? '';
  Future<void> setTuliprox(String json) => json.isEmpty
      ? _prefs.remove(AppConstants.keyTuliprox)
      : _prefs.setString(AppConstants.keyTuliprox, json);

  String getTuliproxFound() =>
      _prefs.getString(AppConstants.keyTuliproxFound) ?? '';

  Future<void> setSyncHome(String note) =>
      _prefs.setString(AppConstants.keySyncHome, note);
  Future<void> setTuliproxFound(String json) => json.isEmpty
      ? _prefs.remove(AppConstants.keyTuliproxFound)
      : _prefs.setString(AppConstants.keyTuliproxFound, json);

  String getProviderExpiryNoticeDay() =>
      _prefs.getString(AppConstants.keyProviderExpiryNoticeDay) ?? '';
  Future<void> setProviderExpiryNoticeDay(String day) =>
      _prefs.setString(AppConstants.keyProviderExpiryNoticeDay, day);

  String getMyLiveStyles() =>
      _prefs.getString(AppConstants.keyMyLiveStyles) ?? '';
  Future<void> setMyLiveStyles(String json) => json.isEmpty
      ? _prefs.remove(AppConstants.keyMyLiveStyles)
      : _prefs.setString(AppConstants.keyMyLiveStyles, json);

  String getStreamBadgesUrl() =>
      _prefs.getString(AppConstants.keyStreamBadgesUrl) ?? '';
  Future<void> setStreamBadgesUrl(String url) =>
      _prefs.setString(AppConstants.keyStreamBadgesUrl, url);
  int getStreamBadgesFetched() =>
      _prefs.getInt(AppConstants.keyStreamBadgesFetched) ?? 0;
  Future<void> setStreamBadgesFetched(int ms) =>
      _prefs.setInt(AppConstants.keyStreamBadgesFetched, ms);
  bool getStreamBadgesOn() =>
      _prefs.getBool(AppConstants.keyStreamBadgesOn) ?? true;
  Future<void> setStreamBadgesOn(bool on) =>
      _prefs.setBool(AppConstants.keyStreamBadgesOn, on);

  String? getRealDebridToken() =>
      _prefs.getString(AppConstants.keyRealDebridToken);
  Future<void> setRealDebridToken(String token) =>
      _prefs.setString(AppConstants.keyRealDebridToken, token);
  String? getTorBoxKey() => _prefs.getString(AppConstants.keyTorBoxKey);
  Future<void> setTorBoxKey(String key) =>
      _prefs.setString(AppConstants.keyTorBoxKey, key);

  String? getAddonsJson() => _prefs.getString(AppConstants.keyAddons);
  Future<void> setAddonsJson(String json) =>
      _prefs.setString(AppConstants.keyAddons, json);

  double getDesktopVolume() =>
      _prefs.getDouble(AppConstants.keyDesktopVolume) ?? 100;
  Future<void> setDesktopVolume(double value) =>
      _prefs.setDouble(AppConstants.keyDesktopVolume, value);

  bool getDesktopSoftwareVideo() =>
      _prefs.getBool('vesper_desktop_software_video') ?? Platform.isLinux;
  Future<void> setDesktopSoftwareVideo(bool value) =>
      _prefs.setBool('vesper_desktop_software_video', value);

  bool getDesktopMuted() =>
      _prefs.getBool(AppConstants.keyDesktopMuted) ?? false;
  Future<void> setDesktopMuted(bool value) =>
      _prefs.setBool(AppConstants.keyDesktopMuted, value);

  String? getArchiveFavoritesJson() =>
      _prefs.getString(_vk(AppConstants.keyArchiveFavorites));
  Future<void> setArchiveFavoritesJson(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyArchiveFavorites))
      : _prefs.setString(_vk(AppConstants.keyArchiveFavorites), json);

  String? getArchiveHistoryJson() =>
      _prefs.getString(_vk(AppConstants.keyArchiveHistory));
  Future<void> setArchiveHistoryJson(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyArchiveHistory))
      : _prefs.setString(_vk(AppConstants.keyArchiveHistory), json);

  String? getArchiveOptionsJson(String section) =>
      _prefs.getString(_vk('vesper_archive_$section'));
  Future<void> setArchiveOptionsJson(String section, String json) =>
      _prefs.setString(_vk('vesper_archive_$section'), json);

  String? getArchiveRecentSearchesJson() =>
      _prefs.getString(_vk(AppConstants.keyArchiveRecentSearches));
  Future<void> setArchiveRecentSearchesJson(String json) =>
      _prefs.setString(_vk(AppConstants.keyArchiveRecentSearches), json);

  String? getArchiveSourcesJson() =>
      _prefs.getString(AppConstants.keyArchiveSources);
  bool getArchiveCinemetaCatalog() =>
      _prefs.getBool(AppConstants.keyArchiveCinemetaCatalog) ?? true;
  Future<void> setArchiveCinemetaCatalog(bool on) =>
      _prefs.setBool(AppConstants.keyArchiveCinemetaCatalog, on);
  Future<void> setArchiveSourcesJson(String json) =>
      _prefs.setString(AppConstants.keyArchiveSources, json);

  String? getArchiveSourcePrefsJson({String? viewerId}) => _prefs.getString(
        _vk(AppConstants.keyArchiveSourcePrefs, viewerId: viewerId),
      );
  Future<void> setArchiveSourcePrefsJson(String json, {String? viewerId}) =>
      _prefs.setString(
        _vk(AppConstants.keyArchiveSourcePrefs, viewerId: viewerId),
        json,
      );

  String? getSeriesSubtitlesJson() =>
      _prefs.getString(_vk(AppConstants.keySeriesSubtitles));
  Future<void> setSeriesSubtitlesJson(String json) =>
      _prefs.setString(_vk(AppConstants.keySeriesSubtitles), json);

  String? getSubtitleDelaysJson({String? viewerId}) =>
      _prefs.getString(_vk(AppConstants.keySubtitleDelays, viewerId: viewerId));
  Future<void> setSubtitleDelaysJson(String json, {String? viewerId}) => _prefs
      .setString(_vk(AppConstants.keySubtitleDelays, viewerId: viewerId), json);

  String getPreferredAudioLanguage() =>
      _prefs.getString(_vk(AppConstants.keyPreferredAudioLanguage)) ?? '';
  Future<void> setPreferredAudioLanguage(String value) =>
      _prefs.setString(_vk(AppConstants.keyPreferredAudioLanguage), value);
  String getPreferredSubtitleLanguage() =>
      _prefs.getString(_vk(AppConstants.keyPreferredSubtitleLanguage)) ?? 'off';
  Future<void> setPreferredSubtitleLanguage(String value) =>
      _prefs.setString(_vk(AppConstants.keyPreferredSubtitleLanguage), value);
  String? getAudioTrackChoicesJson() =>
      _prefs.getString(_vk(AppConstants.keyAudioTrackChoices));
  Future<void> setAudioTrackChoicesJson(String value) =>
      _prefs.setString(_vk(AppConstants.keyAudioTrackChoices), value);

  List<String> getOnlineSubtitleLangs() =>
      _prefs.getStringList(AppConstants.keyOnlineSubtitleLangs) ?? const [];
  Future<void> addOnlineSubtitleLang(String lang) {
    final list = [lang, ...getOnlineSubtitleLangs().where((l) => l != lang)];
    return _prefs.setStringList(
      AppConstants.keyOnlineSubtitleLangs,
      list.take(3).toList(),
    );
  }

  DateTime? getWhatsNewTmdbLastRefreshed() {
    final raw =
        _prefs.getString(_vk(AppConstants.keyWhatsNewTmdbLastRefreshed)) ??
            _prefs.getString(AppConstants.keyWhatsNewTmdbLastRefreshed);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setWhatsNewTmdbLastRefreshed(DateTime time,
          {String? viewerId}) =>
      _prefs.setString(
        _vk(AppConstants.keyWhatsNewTmdbLastRefreshed, viewerId: viewerId),
        time.toIso8601String(),
      );

  List<String> getWhatsNewVodIds() =>
      _prefs.getStringList(_vk(AppConstants.keyWhatsNewVodIds)) ??
      _prefs.getStringList(AppConstants.keyWhatsNewVodIds) ??
      [];
  List<String> getOwnWhatsNewVodIds() =>
      _prefs.getStringList(_vk(AppConstants.keyWhatsNewVodIds)) ?? [];
  Future<void> setWhatsNewVodIds(List<String> ids, {String? viewerId}) =>
      _prefs.setStringList(
          _vk(AppConstants.keyWhatsNewVodIds, viewerId: viewerId), ids);

  List<String> getWhatsNewSeriesIds() =>
      _prefs.getStringList(_vk(AppConstants.keyWhatsNewSeriesIds)) ??
      _prefs.getStringList(AppConstants.keyWhatsNewSeriesIds) ??
      [];
  List<String> getOwnWhatsNewSeriesIds() =>
      _prefs.getStringList(_vk(AppConstants.keyWhatsNewSeriesIds)) ?? [];
  Future<void> setWhatsNewSeriesIds(List<String> ids, {String? viewerId}) =>
      _prefs.setStringList(
          _vk(AppConstants.keyWhatsNewSeriesIds, viewerId: viewerId), ids);

  String? getWhatsNewBuiltFor() =>
      _prefs.getString(_vk(AppConstants.keyWhatsNewBuiltFor));
  Future<void> setWhatsNewBuiltFor(String value, {String? viewerId}) =>
      _prefs.setString(
          _vk(AppConstants.keyWhatsNewBuiltFor, viewerId: viewerId), value);

  bool getTime24h() => _prefs.getBool(AppConstants.keyTime24h) ?? true;
  Future<void> setTime24h(bool value) =>
      _prefs.setBool(AppConstants.keyTime24h, value);

  String? getSkippedUpdateVersion() =>
      _prefs.getString(AppConstants.keySkippedUpdateVersion);
  Future<void> setSkippedUpdateVersion(String version) =>
      _prefs.setString(AppConstants.keySkippedUpdateVersion, version);

  String? getUpdateChannel() => _prefs.getString(AppConstants.keyUpdateChannel);
  Future<void> setUpdateChannel(String channel) =>
      _prefs.setString(AppConstants.keyUpdateChannel, channel);

  String? getAppleTvTouch() => _prefs.getString(AppConstants.keyAppleTvTouch);
  Future<void> setAppleTvTouch(String level) =>
      _prefs.setString(AppConstants.keyAppleTvTouch, level);

  bool getShowClock() => _prefs.getBool(AppConstants.keyShowClock) ?? true;
  Future<void> setShowClock(bool value) =>
      _prefs.setBool(AppConstants.keyShowClock, value);

  bool getPlayerClock() => _prefs.getBool(AppConstants.keyPlayerClock) ?? false;
  Future<void> setPlayerClock(bool value) =>
      _prefs.setBool(AppConstants.keyPlayerClock, value);

  bool getMultiviewHideTips() =>
      _prefs.getBool(AppConstants.keyMultiviewHideTips) ?? false;
  Future<void> setMultiviewHideTips(bool value) =>
      _prefs.setBool(AppConstants.keyMultiviewHideTips, value);

  String getMultiviewFrameSaver() =>
      _prefs.getString(AppConstants.keyMultiviewFrameSaver) ?? 'auto';
  Future<void> setMultiviewFrameSaver(String value) =>
      _prefs.setString(AppConstants.keyMultiviewFrameSaver, value);

  bool getResumeLastChannelAtStartup() =>
      _prefs.getBool(AppConstants.keyResumeLastChannelAtStartup) ?? true;
  Future<void> setResumeLastChannelAtStartup(bool value) =>
      _prefs.setBool(AppConstants.keyResumeLastChannelAtStartup, value);
  bool getResumeLastChannelInGuide() =>
      _prefs.getBool(AppConstants.keyResumeLastChannelInGuide) ?? false;
  Future<void> setResumeLastChannelInGuide(bool value) =>
      _prefs.setBool(AppConstants.keyResumeLastChannelInGuide, value);
  bool getHideMoviesShows() =>
      _prefs.getBool(_vk(AppConstants.keyHideMoviesShows)) ?? false;
  Future<void> setHideMoviesShows(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideMoviesShows), value);

  bool getHideLiveTv() =>
      _prefs.getBool(_vk(AppConstants.keyHideLiveTv)) ?? false;
  Future<void> setHideLiveTv(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideLiveTv), value);
  bool getHideSportsTrak() =>
      _prefs.getBool(_vk(AppConstants.keyHideSportsTrak)) ?? false;
  Future<void> setHideSportsTrak(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideSportsTrak), value);
  bool getSportsOff() => _prefs.getBool(AppConstants.keySportsOff) ?? false;
  Future<void> setSportsOff(bool value) async {
    await _prefs.setBool(AppConstants.keySportsOff, value);
    onSportsNotificationsChanged?.call();
  }

  bool getHideWhatsNew() =>
      _prefs.getBool(_vk(AppConstants.keyHideWhatsNew)) ?? false;
  Future<void> setHideWhatsNew(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideWhatsNew), value);

  bool getHideMovies() =>
      _prefs.getBool(_vk(AppConstants.keyHideMovies)) ?? getHideMoviesShows();
  Future<void> setHideMovies(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideMovies), value);
  bool getHideShows() =>
      _prefs.getBool(_vk(AppConstants.keyHideShows)) ?? getHideMoviesShows();
  Future<void> setHideShows(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideShows), value);
  bool getVideoFill() => _prefs.getBool(AppConstants.keyVideoFill) ?? false;
  Future<void> setVideoFill(bool value) =>
      _prefs.setBool(AppConstants.keyVideoFill, value);

  String getVideoFit() =>
      _prefs.getString(AppConstants.keyVideoFit) ??
      (getVideoFill() ? 'crop' : 'fit');
  Future<void> setVideoFit(String value) async {
    await _prefs.setString(AppConstants.keyVideoFit, value);

    await setVideoFill(value != 'fit');
  }

  bool? getHideVideoOnSports() =>
      _prefs.getBool(AppConstants.keyHideVideoOnSports);
  Future<void> setHideVideoOnSports(bool value) =>
      _prefs.setBool(AppConstants.keyHideVideoOnSports, value);

  Set<String> getReal4kChannels() =>
      (_prefs.getStringList(AppConstants.keyReal4kChannels) ?? const [])
          .toSet();
  Future<void> setReal4kChannels(Set<String> ids) =>
      _prefs.setStringList(AppConstants.keyReal4kChannels, ids.toList());

  String? getCatalogSort(String category) =>
      _prefs.getString('${AppConstants.keyCatalogSortPrefix}$category');
  Future<void> setCatalogSort(String category, String sort) =>
      _prefs.setString('${AppConstants.keyCatalogSortPrefix}$category', sort);

  String? getArchiveReadyWatch() =>
      _prefs.getString(AppConstants.keyArchiveReadyWatch);
  Future<void> setArchiveReadyWatch(String json) =>
      _prefs.setString(AppConstants.keyArchiveReadyWatch, json);

  bool getLaunchWithProfiles() =>
      _prefs.getBool(AppConstants.keyLaunchWithProfiles) ?? false;
  Future<void> setLaunchWithProfiles(bool value) =>
      _prefs.setBool(AppConstants.keyLaunchWithProfiles, value);

  int getProfileRelockMinutes() =>
      _prefs.getInt(AppConstants.keyProfileRelock) ?? 5;
  Future<void> setProfileRelockMinutes(int minutes) =>
      _prefs.setInt(AppConstants.keyProfileRelock, minutes);

  bool getFastStartup() => _prefs.getBool(AppConstants.keyFastStartup) ?? true;
  bool getAskBeforeExit() =>
      _prefs.getBool(AppConstants.keyAskBeforeExit) ?? false;

  bool getLauncherRows() =>
      _prefs.getBool(AppConstants.keyLauncherRows) ?? true;
  Future<void> setLauncherRows(bool value) =>
      _prefs.setBool(AppConstants.keyLauncherRows, value);
  bool getLauncherLive() =>
      _prefs.getBool(AppConstants.keyLauncherLive) ?? true;
  bool getLauncherSearch() =>
      _prefs.getBool(AppConstants.keyLauncherSearch) ?? true;
  Future<void> setLauncherSearch(bool value) =>
      _prefs.setBool(AppConstants.keyLauncherSearch, value);
  Future<void> setLauncherLive(bool value) =>
      _prefs.setBool(AppConstants.keyLauncherLive, value);
  String? getLauncherState() => _prefs.getString(AppConstants.keyLauncherState);
  Future<void> setLauncherState(String json) =>
      _prefs.setString(AppConstants.keyLauncherState, json);

  Map<String, dynamic> getNextEpisodes() {
    final raw = _prefs.getString(_vk(AppConstants.keyNextEpisodes));
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw);
      return map is Map<String, dynamic> ? map : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> setNextEpisodes(Map<String, dynamic> map) =>
      _prefs.setString(_vk(AppConstants.keyNextEpisodes), jsonEncode(map));

  String? getCatchupPlaces() =>
      _prefs.getString(_vk(AppConstants.keyCatchupPlaces));
  Future<void> setCatchupPlaces(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyCatchupPlaces))
      : _prefs.setString(_vk(AppConstants.keyCatchupPlaces), json);

  String catchupPlacesKey() => _vk(AppConstants.keyCatchupPlaces);

  Map<String, int> getGuideShifts() {
    final raw = _prefs.getString(AppConstants.keyGuideShifts);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const {};
      return {
        for (final e in map.entries)
          if (e.key is String && e.value is num && (e.value as num) != 0)
            e.key as String: (e.value as num).toInt(),
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> setGuideShift(String url, int minutes) {
    final all = {...getGuideShifts()};
    if (minutes == 0) {
      all.remove(url);
    } else {
      all[url] = minutes;
    }
    return all.isEmpty
        ? _prefs.remove(AppConstants.keyGuideShifts)
        : _prefs.setString(AppConstants.keyGuideShifts, jsonEncode(all));
  }

  String? getFreeGuideLinks() =>
      _prefs.getString(AppConstants.keyFreeGuideLinks);
  Future<void> setFreeGuideLinks(String json) =>
      _prefs.setString(AppConstants.keyFreeGuideLinks, json);
  Future<void> setFastStartup(bool value) =>
      _prefs.setBool(AppConstants.keyFastStartup, value);
  Future<void> setAskBeforeExit(bool value) =>
      _prefs.setBool(AppConstants.keyAskBeforeExit, value);

  bool getBackgroundSync() =>
      _prefs.getBool(AppConstants.keyBackgroundSync) ?? false;
  Future<void> setBackgroundSync(bool value) =>
      _prefs.setBool(AppConstants.keyBackgroundSync, value);

  bool getContentUpdates() =>
      _prefs.getBool(AppConstants.keyContentUpdates) ?? false;
  Future<void> setContentUpdates(bool value) =>
      _prefs.setBool(AppConstants.keyContentUpdates, value);

  String getAutoStart() =>
      AutoStart.normalize(_prefs.getString(AppConstants.keyAutoStart));
  Future<void> setAutoStart(String value) =>
      _prefs.setString(AppConstants.keyAutoStart, AutoStart.normalize(value));

  Future<void> setContentUpdatesNextDue(DateTime? at) => _prefs.setInt(
        AppConstants.keyContentUpdatesNextDue,
        at?.millisecondsSinceEpoch ?? 0,
      );

  String? getLiveGroupSort() => _prefs.getString(AppConstants.keyLiveGroupSort);
  Future<void> setLiveGroupSort(String value) =>
      _prefs.setString(AppConstants.keyLiveGroupSort, value);

  String? getStartSection() => _prefs.getString(AppConstants.keyStartSection);
  bool getStartSectionPending() =>
      _prefs.getBool(AppConstants.keyStartSectionPending) ?? false;
  Future<void> setStartSectionPending(bool value) =>
      _prefs.setBool(AppConstants.keyStartSectionPending, value);
  Future<void> setStartSection(String value) =>
      _prefs.setString(AppConstants.keyStartSection, value);

  bool getMusicServerBackground() =>
      _prefs.getBool(AppConstants.keyMusicServerBackground) ?? false;
  Future<void> setMusicServerBackground(bool value) =>
      _prefs.setBool(AppConstants.keyMusicServerBackground, value);

  bool getMusicOnly() => _prefs.getBool(AppConstants.keyMusicOnly) ?? false;
  Future<void> setMusicOnly(bool value) =>
      _prefs.setBool(AppConstants.keyMusicOnly, value);

  double getSubtitleScale() =>
      _prefs.getDouble(AppConstants.keySubtitleScale) ?? 1.0;
  Future<void> setSubtitleScale(double value) =>
      _prefs.setDouble(AppConstants.keySubtitleScale, value);

  String getSubtitleBackground() =>
      _prefs.getString(AppConstants.keySubtitleBackground) ?? 'box';
  Future<void> setSubtitleBackground(String value) =>
      _prefs.setString(AppConstants.keySubtitleBackground, value);
  String getSubtitleColour() =>
      _prefs.getString(AppConstants.keySubtitleColour) ?? 'white';
  Future<void> setSubtitleColour(String value) =>
      _prefs.setString(AppConstants.keySubtitleColour, value);
  String getSubtitleFont() =>
      _prefs.getString(AppConstants.keySubtitleFont) ?? '';
  Future<void> setSubtitleFont(String value) =>
      _prefs.setString(AppConstants.keySubtitleFont, value);

  bool getAudioPassthrough() =>
      _prefs.getBool(AppConstants.keyAudioPassthrough) ?? false;
  Future<void> setAudioPassthrough(bool value) =>
      _prefs.setBool(AppConstants.keyAudioPassthrough, value);

  int getAudioDelayMs() => _prefs.getInt(AppConstants.keyAudioDelayMs) ?? 0;
  Future<void> setAudioDelayMs(int value) =>
      _prefs.setInt(AppConstants.keyAudioDelayMs, value);

  String? getAiProvider() => _prefs.getString(AppConstants.keyAiProvider);
  String? getAiModel() => _prefs.getString(AppConstants.keyAiModel);
  String? getAiApiKey() => _prefs.getString(AppConstants.keyAiApiKey);
  String? getAiBaseUrl() => _prefs.getString(AppConstants.keyAiBaseUrl);

  Future<void> setAiConfig({
    required String? provider,
    required String model,
    required String apiKey,
    required String baseUrl,
  }) async {
    Future<void> put(String key, String? v) => v == null || v.trim().isEmpty
        ? _prefs.remove(key)
        : _prefs.setString(key, v.trim());
    await put(AppConstants.keyAiProvider, provider);
    await put(AppConstants.keyAiModel, model);
    await put(AppConstants.keyAiApiKey, apiKey);
    await put(AppConstants.keyAiBaseUrl, baseUrl);
  }

  bool getAiVoiceButton() =>
      _prefs.getBool(AppConstants.keyAiVoiceButton) ?? false;
  Future<void> setAiVoiceButton(bool value) =>
      _prefs.setBool(AppConstants.keyAiVoiceButton, value);

  int? getAiLearnedKey() => _prefs.getInt(AppConstants.keyAiLearnedKey);
  Future<void> setAiLearnedKey(int? keyId) => keyId == null
      ? _prefs.remove(AppConstants.keyAiLearnedKey)
      : _prefs.setInt(AppConstants.keyAiLearnedKey, keyId);

  bool getAiSpeakReplies() =>
      _prefs.getBool(AppConstants.keyAiSpeakReplies) ?? false;
  Future<void> setAiSpeakReplies(bool value) =>
      _prefs.setBool(AppConstants.keyAiSpeakReplies, value);

  String? getAiLinkSecret() => _prefs.getString(AppConstants.keyAiLinkSecret);
  Future<void> setAiLinkSecret(String? secret) => secret == null
      ? _prefs.remove(AppConstants.keyAiLinkSecret)
      : _prefs.setString(AppConstants.keyAiLinkSecret, secret);

  bool getAiLinkEnabled() =>
      _prefs.getBool(AppConstants.keyAiLinkEnabled) ?? false;
  Future<void> setAiLinkEnabled(bool value) =>
      _prefs.setBool(AppConstants.keyAiLinkEnabled, value);

  bool? getPlayOnTvOn() => _prefs.getBool(AppConstants.keyPlayOnTvOn);
  Future<void> setPlayOnTvOn(bool value) =>
      _prefs.setBool(AppConstants.keyPlayOnTvOn, value);

  String? getPlayOnTvIdentity() =>
      _prefs.getString(AppConstants.keyPlayOnTvIdentity);
  Future<void> setPlayOnTvIdentity(String json) =>
      _prefs.setString(AppConstants.keyPlayOnTvIdentity, json);

  String? getPlayOnTvAllowed() =>
      _prefs.getString(AppConstants.keyPlayOnTvAllowed);
  Future<void> setPlayOnTvAllowed(String? json) => json == null
      ? _prefs.remove(AppConstants.keyPlayOnTvAllowed)
      : _prefs.setString(AppConstants.keyPlayOnTvAllowed, json);

  String? getAiEditorUndo() =>
      _prefs.getString(_vk(AppConstants.keyAiEditorUndo));
  Future<void> setAiEditorUndo(String json) =>
      _prefs.setString(_vk(AppConstants.keyAiEditorUndo), json);

  String? getAiGuideUndo() => _prefs.getString(AppConstants.keyAiGuideUndo);
  Future<void> setAiGuideUndo(String json) =>
      _prefs.setString(AppConstants.keyAiGuideUndo, json);

  bool getAiConfirmRemotePlay() =>
      _prefs.getBool(AppConstants.keyAiConfirmRemotePlay) ?? true;
  Future<void> setAiConfirmRemotePlay(bool value) =>
      _prefs.setBool(AppConstants.keyAiConfirmRemotePlay, value);

  bool getAiShortcut() => _prefs.getBool(AppConstants.keyAiShortcut) ?? true;
  Future<void> setAiShortcut(bool value) =>
      _prefs.setBool(AppConstants.keyAiShortcut, value);

  String? getVesperWatchList() =>
      _prefs.getString(_vk(AppConstants.keyVesperWatchList));
  Future<void> setVesperWatchList(String json) =>
      _prefs.setString(_vk(AppConstants.keyVesperWatchList), json);

  String? getAiPhoneToken() => _prefs.getString(AppConstants.keyAiPhoneToken);
  Future<void> setAiPhoneToken(String token) =>
      _prefs.setString(AppConstants.keyAiPhoneToken, token);

  bool getVideoMediaOverlay() =>
      _prefs.getBool(AppConstants.keyVideoMediaOverlay) ?? false;
  Future<void> setVideoMediaOverlay(bool value) =>
      _prefs.setBool(AppConstants.keyVideoMediaOverlay, value);

  bool getNativeVideoSurface({bool onByDefault = true}) =>
      _prefs.getBool(AppConstants.keyNativeVideoSurface) ?? onByDefault;
  Future<void> setNativeVideoSurface(bool value) =>
      _prefs.setBool(AppConstants.keyNativeVideoSurface, value);

  bool getUiTexture() => _prefs.getBool(AppConstants.keyUiTexture) ?? true;
  Future<void> setUiTexture(bool value) =>
      _prefs.setBool(AppConstants.keyUiTexture, value);

  String getPlayerEngine() =>
      _prefs.getString(AppConstants.keyPlayerEngine) ?? 'auto';
  Future<void> setPlayerEngine(String value) =>
      _prefs.setString(AppConstants.keyPlayerEngine, value);

  bool getMatchFrameRate() =>
      _prefs.getBool(AppConstants.keyMatchFrameRate) ?? false;
  Future<void> setMatchFrameRate(bool value) =>
      _prefs.setBool(AppConstants.keyMatchFrameRate, value);
  bool getMatch5060Only() =>
      _prefs.getBool(AppConstants.keyMatch5060Only) ?? false;
  Future<void> setMatch5060Only(bool value) =>
      _prefs.setBool(AppConstants.keyMatch5060Only, value);
  bool getMatchResolution() =>
      _prefs.getBool(AppConstants.keyMatchResolution) ?? false;
  Future<void> setMatchResolution(bool value) =>
      _prefs.setBool(AppConstants.keyMatchResolution, value);

  bool? getCompatVideo() => _prefs.getBool(AppConstants.keyCompatVideo);

  String? getDeviceDefaults() =>
      _prefs.getString(AppConstants.keyDeviceDefaults);
  Future<void> setDeviceDefaults(String json) =>
      _prefs.setString(AppConstants.keyDeviceDefaults, json);
  Future<void> setCompatVideo(bool value) =>
      _prefs.setBool(AppConstants.keyCompatVideo, value);

  bool getDataPool() => _prefs.getBool(AppConstants.keyDataPool) ?? true;
  Future<void> setDataPool(bool value) =>
      _prefs.setBool(AppConstants.keyDataPool, value);

  bool getDataOverlay() => _prefs.getBool(AppConstants.keyDataOverlay) ?? false;
  Future<void> setDataOverlay(bool value) =>
      _prefs.setBool(AppConstants.keyDataOverlay, value);
  String? getDataOverlayItems() =>
      _prefs.getString(AppConstants.keyDataOverlayItems);
  Future<void> setDataOverlayItems(String value) =>
      _prefs.setString(AppConstants.keyDataOverlayItems, value);
  String? getDataOverlayCorner() =>
      _prefs.getString(AppConstants.keyDataOverlayCorner);
  Future<void> setDataOverlayCorner(String value) =>
      _prefs.setString(AppConstants.keyDataOverlayCorner, value);
  int? getDataOverlayTransparency() =>
      _prefs.getInt(AppConstants.keyDataOverlayTransparency);
  Future<void> setDataOverlayTransparency(int value) =>
      _prefs.setInt(AppConstants.keyDataOverlayTransparency, value);
  int? getDataOverlaySize() => _prefs.getInt(AppConstants.keyDataOverlaySize);
  Future<void> setDataOverlaySize(int value) =>
      _prefs.setInt(AppConstants.keyDataOverlaySize, value);
  bool getDataOverlayShown() =>
      _prefs.getBool(AppConstants.keyDataOverlayShown) ?? true;
  Future<void> setDataOverlayShown(bool value) =>
      _prefs.setBool(AppConstants.keyDataOverlayShown, value);

  bool getDataOverlayMultiview() =>
      _prefs.getBool(AppConstants.keyDataOverlayMultiview) ?? false;
  Future<void> setDataOverlayMultiview(bool value) =>
      _prefs.setBool(AppConstants.keyDataOverlayMultiview, value);

  bool getCatchupKeepPlaying() =>
      _prefs.getBool(AppConstants.keyCatchupKeepPlaying) ?? false;
  Future<void> setCatchupKeepPlaying(bool value) =>
      _prefs.setBool(AppConstants.keyCatchupKeepPlaying, value);

  Set<String> getCatchupTsPlaylists() =>
      (_prefs.getStringList(AppConstants.keyCatchupTsPlaylists) ?? const [])
          .toSet();
  Future<void> setCatchupTsPlaylists(Set<String> ids) => _prefs.setStringList(
        AppConstants.keyCatchupTsPlaylists,
        ids.toList()..sort(),
      );

  bool getSkipSegments() =>
      _prefs.getBool(AppConstants.keySkipSegments) ?? true;
  Future<void> setSkipSegments(bool value) =>
      _prefs.setBool(AppConstants.keySkipSegments, value);

  String getUpNextMode() {
    final v = _prefs.getString(AppConstants.keyUpNextMode);
    return v == 'end' || v == 'off' ? v! : 'early';
  }

  Future<void> setUpNextMode(String mode) =>
      _prefs.setString(AppConstants.keyUpNextMode, mode);

  bool getMixFavoritePlaylists() =>
      _prefs.getBool(AppConstants.keyMixFavoritePlaylists) ?? false;
  Future<void> setMixFavoritePlaylists(bool value) =>
      _prefs.setBool(AppConstants.keyMixFavoritePlaylists, value);

  bool getShowGroupCounts() =>
      _prefs.getBool(AppConstants.keyShowGroupCounts) ?? false;
  Future<void> setShowGroupCounts(bool value) =>
      _prefs.setBool(AppConstants.keyShowGroupCounts, value);

  bool getKeepGroupsOpen() =>
      _prefs.getBool(AppConstants.keyKeepGroupsOpen) ?? false;
  Future<void> setKeepGroupsOpen(bool value) =>
      _prefs.setBool(AppConstants.keyKeepGroupsOpen, value);
  bool getGroupsFollowFocus() =>
      _prefs.getBool(AppConstants.keyGroupsFollowFocus) ?? false;
  Future<void> setGroupsFollowFocus(bool value) =>
      _prefs.setBool(AppConstants.keyGroupsFollowFocus, value);
  bool getPreviewBadges() =>
      _prefs.getBool(AppConstants.keyPreviewBadges) ?? true;
  Future<void> setPreviewBadges(bool value) =>
      _prefs.setBool(AppConstants.keyPreviewBadges, value);
  bool getPanelKeepOpen() =>
      _prefs.getBool(AppConstants.keyPanelKeepOpen) ?? false;
  Future<void> setPanelKeepOpen(bool value) =>
      _prefs.setBool(AppConstants.keyPanelKeepOpen, value);
  bool getPanelZapOnMove() =>
      _prefs.getBool(AppConstants.keyPanelZapOnMove) ?? false;
  Future<void> setPanelZapOnMove(bool value) =>
      _prefs.setBool(AppConstants.keyPanelZapOnMove, value);

  bool getHideMusic() =>
      _prefs.getBool(_vk(AppConstants.keyHideMusic)) ??
      getViewerProfiles().any((p) => p.id == _activeViewerId && p.isRestricted);
  Future<void> setHideMusic(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideMusic), value);
  String? getMusicLibrary() =>
      _prefs.getString(_vk(AppConstants.keyMusicLibrary));
  Future<void> setMusicLibrary(String json) =>
      _prefs.setString(_vk(AppConstants.keyMusicLibrary), json);
  String? getMusicHistory() =>
      _prefs.getString(_vk(AppConstants.keyMusicHistory));
  Future<void> setMusicHistory(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyMusicHistory))
      : _prefs.setString(_vk(AppConstants.keyMusicHistory), json);
  String? getMusicQueue() => _prefs.getString(_vk(AppConstants.keyMusicQueue));
  Future<void> setMusicQueue(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyMusicQueue))
      : _prefs.setString(_vk(AppConstants.keyMusicQueue), json);
  String? getMusicSettings() =>
      _prefs.getString(_vk(AppConstants.keyMusicSettings));
  Future<void> setMusicSettings(String json) =>
      _prefs.setString(_vk(AppConstants.keyMusicSettings), json);

  String? getMusicLook() => _prefs.getString(_vk(AppConstants.keyMusicLook));
  Future<void> setMusicLook(String json) =>
      _prefs.setString(_vk(AppConstants.keyMusicLook), json);

  String? getMusicSound() => _prefs.getString(AppConstants.keyMusicSound);
  Future<void> setMusicSound(String json) =>
      _prefs.setString(AppConstants.keyMusicSound, json);

  bool getHideArchive() =>
      _prefs.getBool(_vk(AppConstants.keyHideArchive)) ?? false;
  Future<void> setHideArchive(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideArchive), value);
  bool getHideRecordings() =>
      _prefs.getBool(_vk(AppConstants.keyHideRecordings)) ?? false;
  Future<void> setHideRecordings(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideRecordings), value);
  bool getHideCatchupGroup() =>
      _prefs.getBool(AppConstants.keyHideCatchupGroup) ?? false;
  Future<void> setHideCatchupGroup(bool value) =>
      _prefs.setBool(AppConstants.keyHideCatchupGroup, value);
  bool getHideHistoryGroup() =>
      _prefs.getBool(_vk(AppConstants.keyHideHistoryGroup)) ?? false;
  Future<void> setHideHistoryGroup(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideHistoryGroup), value);
  bool getHideMultiview() =>
      _prefs.getBool(_vk(AppConstants.keyHideMultiview)) ?? false;
  Future<void> setHideMultiview(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideMultiview), value);
  bool getHideHome() => _prefs.getBool(_vk(AppConstants.keyHideHome)) ?? false;
  Future<void> setHideHome(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideHome), value);
  bool getShowFavouritesTab() =>
      _prefs.getBool(_vk(AppConstants.keyShowFavouritesTab)) ?? false;
  Future<void> setShowFavouritesTab(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyShowFavouritesTab), value);

  String? getTabOrder() => _prefs.getString(_vk(AppConstants.keyTabOrder));
  Future<void> setTabOrder(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyTabOrder))
      : _prefs.setString(_vk(AppConstants.keyTabOrder), json);

  String getOnDemandDefault() =>
      _prefs.getString(_vk(AppConstants.keyOnDemandDefault)) ?? 'movies';
  Future<void> setOnDemandDefault(String id) =>
      _prefs.setString(_vk(AppConstants.keyOnDemandDefault), id);
  bool getMinimalist() =>
      _prefs.getBool(_vk(AppConstants.keyMinimalist)) ?? false;
  Future<void> setMinimalist(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyMinimalist), value);
  String? getMinimalistBefore() =>
      _prefs.getString(_vk(AppConstants.keyMinimalistBefore));
  Future<void> setMinimalistBefore(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyMinimalistBefore))
      : _prefs.setString(_vk(AppConstants.keyMinimalistBefore), json);
  Future<void> clearStartSection() =>
      _prefs.remove(AppConstants.keyStartSection);

  bool getShowResumePill() =>
      _prefs.getBool(AppConstants.keyShowResumePill) ?? false;
  Future<void> setShowResumePill(bool value) =>
      _prefs.setBool(AppConstants.keyShowResumePill, value);

  bool getHideProfiles() =>
      _prefs.getBool(_vk(AppConstants.keyHideProfiles)) ?? false;
  Future<void> setHideProfiles(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHideProfiles), value);

  bool getWallpaperOnProfiles({String? viewerId}) =>
      _prefs.getBool(
        _vk(AppConstants.keyWallpaperOnProfiles, viewerId: viewerId),
      ) ??
      false;
  Future<void> setWallpaperOnProfiles(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyWallpaperOnProfiles), value);

  String? getRemoteButtons() =>
      _prefs.getString(_vk(AppConstants.keyRemoteButtons));
  Future<void> setRemoteButtons(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyRemoteButtons))
      : _prefs.setString(_vk(AppConstants.keyRemoteButtons), json);
  String? getPlayerArrows() =>
      _prefs.getString(_vk(AppConstants.keyPlayerArrows));
  Future<void> setPlayerArrows(String? json) => json == null
      ? _prefs.remove(_vk(AppConstants.keyPlayerArrows))
      : _prefs.setString(_vk(AppConstants.keyPlayerArrows), json);

  bool getHomeMiniPlayer() =>
      _prefs.getBool(_vk(AppConstants.keyHomeMiniPlayer)) ?? true;
  Future<void> setHomeMiniPlayer(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHomeMiniPlayer), value);

  bool getHomeWhatsNew() =>
      _prefs.getBool(_vk(AppConstants.keyHomeWhatsNew)) ?? false;
  Future<void> setHomeWhatsNew(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHomeWhatsNew), value);

  bool getHomeContinueApart() =>
      _prefs.getBool(_vk(AppConstants.keyHomeContinueApart)) ?? false;
  Future<void> setHomeContinueApart(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHomeContinueApart), value);

  Map<String, int> getPlayedAt() {
    final raw = _prefs.getString(_vk(AppConstants.keyPlayedAt));
    if (raw != _playedAtRaw) {
      _playedAtRaw = raw;
      _playedAt = Map.unmodifiable(_intMap(AppConstants.keyPlayedAt));
    }
    return _playedAt;
  }

  String? _playedAtRaw;
  Map<String, int> _playedAt = const {};
  Future<void> setPlayedAt(String channelId, int ms) {
    final map = {...getPlayedAt()}..remove(channelId);
    map[channelId] = ms;
    while (map.length > _playedAtMax) {
      map.remove(map.keys.first);
    }
    return _prefs.setString(_vk(AppConstants.keyPlayedAt), jsonEncode(map));
  }

  static const _playedAtMax = 300;

  Map<String, int> getTraktPausedHidden() =>
      _intMap(AppConstants.keyTraktPausedHidden);
  Future<void> setTraktPausedHidden(Map<String, int> map) =>
      _prefs.setString(_vk(AppConstants.keyTraktPausedHidden), jsonEncode(map));

  Map<String, int> _intMap(String key) {
    try {
      final raw = _prefs.getString(_vk(key));
      if (raw == null) return {};
      return {
        for (final e in (jsonDecode(raw) as Map).entries)
          if (e.value is int) '${e.key}': e.value as int
      };
    } catch (_) {
      return {};
    }
  }

  Map<String, String> getSearchSorts() {
    try {
      final raw = _prefs.getString(_vk(AppConstants.keySearchSorts));
      if (raw == null) return {};
      return Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  Future<void> setSearchSort(String view, String sort) {
    final map = getSearchSorts()..[view] = sort;
    return _prefs.setString(_vk(AppConstants.keySearchSorts), jsonEncode(map));
  }

  bool getHubWhatsNew() =>
      _prefs.getBool(_vk(AppConstants.keyHubWhatsNew)) ?? true;
  Future<void> setHubWhatsNew(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyHubWhatsNew), value);

  List<String>? getHomeRows() =>
      _prefs.getStringList(_vk(AppConstants.keyHomeRows));
  Future<void> setHomeRows(List<String> ids) =>
      _prefs.setStringList(_vk(AppConstants.keyHomeRows), ids);

  int _playerMenuPercent(String key) => (_prefs.getInt(_vk(key)) ??
          _prefs.getInt(_vk(AppConstants.keyPlayerMenuTransparency)) ??
          15)
      .clamp(0, 100);
  int getPlayerBarTransparency() =>
      _playerMenuPercent(AppConstants.keyPlayerBarTransparency);
  Future<void> setPlayerBarTransparency(int value) => _prefs.setInt(
        _vk(AppConstants.keyPlayerBarTransparency),
        value.clamp(0, 100).toInt(),
      );
  int getPlayerOptionsTransparency() =>
      _playerMenuPercent(AppConstants.keyPlayerOptionsTransparency);
  Future<void> setPlayerOptionsTransparency(int value) => _prefs.setInt(
        _vk(AppConstants.keyPlayerOptionsTransparency),
        value.clamp(0, 100).toInt(),
      );

  List<String> getPlayerOptionsOrder() =>
      _prefs.getStringList(_vk(AppConstants.keyPlayerOptionsOrder)) ?? const [];
  Future<void> setPlayerOptionsOrder(List<String> ids) =>
      _prefs.setStringList(_vk(AppConstants.keyPlayerOptionsOrder), ids);

  List<String>? getSportsLeagues() =>
      _prefs.getStringList(_vk(AppConstants.keySportsLeagues));
  Future<void> setSportsLeagues(List<String> ids) =>
      _prefs.setStringList(_vk(AppConstants.keySportsLeagues), ids);

  List<String> getSportsAddedLeagues() =>
      _prefs.getStringList(_vk(AppConstants.keySportsAddedLeagues)) ?? const [];
  Future<void> setSportsAddedLeagues(List<String> ids) =>
      _prefs.setStringList(_vk(AppConstants.keySportsAddedLeagues), ids);

  String? getSportsFavoriteLeague() =>
      _prefs.getString(_vk(AppConstants.keySportsFavoriteLeague));
  Future<void> setSportsFavoriteLeague(String? id) => id == null
      ? _prefs.remove(_vk(AppConstants.keySportsFavoriteLeague))
      : _prefs.setString(_vk(AppConstants.keySportsFavoriteLeague), id);

  bool getSportsPreferQuality() =>
      _prefs.getBool(_vk('vesper_sports_prefer_quality')) ?? true;
  Future<void> setSportsPreferQuality(bool value) =>
      _prefs.setBool(_vk('vesper_sports_prefer_quality'), value);

  bool getSportsSearchHiddenGroups() =>
      _prefs.getBool(_vk('vesper_sports_hidden_groups')) ?? false;
  Future<void> setSportsSearchHiddenGroups(bool value) =>
      _prefs.setBool(_vk('vesper_sports_hidden_groups'), value);

  List<String> getSportsPreferredCountries() =>
      _prefs.getStringList(_vk(AppConstants.keySportsPreferredCountries)) ??
      const [];
  Future<void> setSportsPreferredCountries(List<String> countries) => _prefs
      .setStringList(_vk(AppConstants.keySportsPreferredCountries), countries);
  String? getSportsPreferredPlaylist() =>
      _prefs.getString(_vk(AppConstants.keySportsPreferredPlaylist));
  bool getSportsHideEmptyLeagues() =>
      _prefs.getBool(_vk(AppConstants.keySportsHideEmptyLeagues)) ?? false;
  Future<void> setSportsHideEmptyLeagues(bool value) =>
      _prefs.setBool(_vk(AppConstants.keySportsHideEmptyLeagues), value);

  String getSportsCardSize() {
    final v = _prefs.getString(_vk(AppConstants.keySportsCardSize));
    return v == 'medium' || v == 'small' ? v! : 'large';
  }

  Future<void> setSportsCardSize(String value) =>
      _prefs.setString(_vk(AppConstants.keySportsCardSize), value);

  String getSportsLayout() =>
      _prefs.getString(_vk(AppConstants.keySportsLayout)) == 'guide'
          ? 'guide'
          : 'cards';

  Future<void> setSportsLayout(String value) =>
      _prefs.setString(_vk(AppConstants.keySportsLayout), value);

  bool getSportsShowOdds() =>
      !appStoreBuild &&
      (_prefs.getBool(_vk(AppConstants.keySportsShowOdds)) ?? false);
  Future<void> setSportsShowOdds(bool value) =>
      _prefs.setBool(_vk(AppConstants.keySportsShowOdds), value);
  bool getSportsHideRedZone() =>
      _prefs.getBool(_vk(AppConstants.keySportsHideRedZone)) ?? false;
  Future<void> setSportsHideRedZone(bool value) =>
      _prefs.setBool(_vk(AppConstants.keySportsHideRedZone), value);

  bool getSportsAutoPlay() =>
      _prefs.getBool(_vk(AppConstants.keySportsAutoPlay)) ?? false;
  Future<void> setSportsAutoPlay(bool value) =>
      _prefs.setBool(_vk(AppConstants.keySportsAutoPlay), value);
  Future<void> setSportsPreferredPlaylist(String? playlistId) async {
    final key = _vk(AppConstants.keySportsPreferredPlaylist);
    if (playlistId == null) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, playlistId);
    }
  }

  bool getArchiveAutoLargest() =>
      _prefs.getBool(_vk('vesper_archive_auto_largest')) ?? false;
  Future<void> setArchiveAutoLargest(bool value) =>
      _prefs.setBool(_vk('vesper_archive_auto_largest'), value);

  bool getHubIptvSources() =>
      _prefs.getBool(_vk('vesper_hub_iptv_sources')) ?? false;
  Future<void> setHubIptvSources(bool value) =>
      _prefs.setBool(_vk('vesper_hub_iptv_sources'), value);

  bool getHubWhatsNewRow() =>
      _prefs.getBool(_vk('vesper_archive_whats_new')) ?? true;
  Future<void> setHubWhatsNewRow(bool value) =>
      _prefs.setBool(_vk('vesper_archive_whats_new'), value);

  bool getSportsRailExpanded() =>
      _prefs.getBool('vesper_sports_rail_expanded') ?? false;
  Future<void> setSportsRailExpanded(bool value) =>
      _prefs.setBool('vesper_sports_rail_expanded', value);

  bool getSportsHideScores() =>
      _prefs.getBool(_vk(AppConstants.keySportsHideScores)) ?? false;
  bool getSportsMode() =>
      _prefs.getBool(_vk(AppConstants.keySportsMode)) ?? false;
  Future<void> setSportsMode(bool value) =>
      _prefs.setBool(_vk(AppConstants.keySportsMode), value);
  Future<void> setSportsHideScores(bool value) => _sportsChanged(
        _prefs.setBool(_vk(AppConstants.keySportsHideScores), value),
      );

  String? getSportsChannelPicks() =>
      _prefs.getString(_vk(AppConstants.keySportsChannelPicks));
  Future<void> setSportsChannelPicks(String json) =>
      _prefs.setString(_vk(AppConstants.keySportsChannelPicks), json);

  bool getGoalsAlert() =>
      _prefs.getBool(_vk(AppConstants.keyGoalsAlert)) ?? false;
  Future<void> setGoalsAlert(bool value) =>
      _sportsChanged(_prefs.setBool(_vk(AppConstants.keyGoalsAlert), value));

  int getGoalAlertDelay() =>
      _prefs.getInt(_vk(AppConstants.keyGoalAlertDelay)) ?? 0;
  Future<void> setGoalAlertDelay(int seconds) =>
      _prefs.setInt(_vk(AppConstants.keyGoalAlertDelay), seconds);

  bool getTransparentPopups() =>
      _prefs.getBool(AppConstants.keyTransparentPopups) ?? false;
  Future<void> setTransparentPopups(bool value) =>
      _prefs.setBool(AppConstants.keyTransparentPopups, value);

  List<String> getSportsFollowedTeams() =>
      _prefs.getStringList(_vk(AppConstants.keySportsFollowedTeams)) ??
      const [];
  Future<void> setSportsFollowedTeams(List<String> teams) => _sportsChanged(
        _prefs.setStringList(_vk(AppConstants.keySportsFollowedTeams), teams),
      );

  bool getMultiviewQuad() =>
      _prefs.getBool(AppConstants.keyMultiviewQuad) ?? false;
  Future<void> setMultiviewQuad(bool value) =>
      _prefs.setBool(AppConstants.keyMultiviewQuad, value);

  bool getMultiviewMain() =>
      _prefs.getBool(AppConstants.keyMultiviewMain) ?? false;
  Future<void> setMultiviewMain(bool value) =>
      _prefs.setBool(AppConstants.keyMultiviewMain, value);

  bool getMultiviewPip() =>
      _prefs.getBool(AppConstants.keyMultiviewPip) ?? false;
  Future<void> setMultiviewPip(bool value) =>
      _prefs.setBool(AppConstants.keyMultiviewPip, value);

  bool getMultiviewNine() =>
      _prefs.getBool(AppConstants.keyMultiviewNine) ?? false;
  Future<void> setMultiviewNine(bool value) =>
      _prefs.setBool(AppConstants.keyMultiviewNine, value);

  bool getMultiviewNineTipHidden() =>
      _prefs.getBool(AppConstants.keyMultiviewNineTipHidden) ?? false;
  Future<void> setMultiviewNineTipHidden(bool value) =>
      _prefs.setBool(AppConstants.keyMultiviewNineTipHidden, value);

  String? getMultiviewPresets() =>
      _prefs.getString(_vk(AppConstants.keyMultiviewPresets));
  Future<void> setMultiviewPresets(String value) =>
      _prefs.setString(_vk(AppConstants.keyMultiviewPresets), value);

  bool getRefinedFinish() =>
      _prefs.getBool(_vk(AppConstants.keyRefinedFinish)) ?? false;
  Future<void> setRefinedFinish(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyRefinedFinish), value);

  bool getQuietFocus() =>
      _prefs.getString(_vk(AppConstants.keyFocusStyle)) == 'quiet';
  Future<void> setQuietFocus(bool quiet) => _prefs.setString(
      _vk(AppConstants.keyFocusStyle), quiet ? 'quiet' : 'standard');

  String getPaletteId() =>
      _prefs.getString(_vk(AppConstants.keyPaletteId)) ??
      AppConstants.cyberpunkPalettes.first.id;
  Future<void> setPaletteId(String id) =>
      _prefs.setString(_vk(AppConstants.keyPaletteId), id);

  String getLayoutMode() {
    final mode = _prefs.getString(AppConstants.keyLayoutMode) ??
        AppConstants.defaultLayoutMode;
    return mode == 'phone' ? 'auto' : mode;
  }

  Future<void> setLayoutMode(String mode) =>
      _prefs.setString(AppConstants.keyLayoutMode, mode);

  Future<void> setLanguage(String value) =>
      _prefs.setString(AppConstants.keyLanguage, value);

  String? _guideString(String key) =>
      _prefs.getString(_vk(key)) ?? _prefs.getString(key);
  bool? _guideBool(String key) =>
      _prefs.getBool(_vk(key)) ?? _prefs.getBool(key);

  String getGuideViewMode() =>
      _guideString(AppConstants.keyGuideViewMode) ??
      AppConstants.defaultGuideViewMode;
  Future<void> setGuideViewMode(String mode) =>
      _prefs.setString(_vk(AppConstants.keyGuideViewMode), mode);

  bool getGuideFullVideo() =>
      _guideBool(AppConstants.keyGuideFullVideo) ?? false;
  Future<void> setGuideFullVideo(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyGuideFullVideo), value);

  int getGuideTransparency() =>
      (_prefs.getInt(_vk(AppConstants.keyGuideTransparency)) ??
              _prefs.getInt(AppConstants.keyGuideTransparency) ??
              45)
          .clamp(0, 100)
          .toInt();
  Future<void> setGuideTransparency(int value) => _prefs.setInt(
        _vk(AppConstants.keyGuideTransparency),
        value.clamp(0, 100).toInt(),
      );

  bool getAutoTrailers() =>
      _prefs.getBool(AppConstants.keyAutoTrailers) ?? false;
  Future<void> setAutoTrailers(bool value) =>
      _prefs.setBool(AppConstants.keyAutoTrailers, value);

  bool getCardTrailers() =>
      _prefs.getBool(AppConstants.keyCardTrailers) ?? false;
  Future<void> setCardTrailers(bool value) =>
      _prefs.setBool(AppConstants.keyCardTrailers, value);

  bool getGuideExpanded() => _guideBool(AppConstants.keyGuideExpanded) ?? false;
  bool getGuideRowDetails() =>
      _guideBool(AppConstants.keyGuideRowDetails) ?? true;
  Future<void> setGuideRowDetails(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyGuideRowDetails), value);
  bool getGuideChannelNumbers() =>
      _guideBool(AppConstants.keyGuideChannelNumbers) ?? true;
  Future<void> setGuideChannelNumbers(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyGuideChannelNumbers), value);
  bool getProviderChannelNumbers() =>
      _prefs.getBool(_vk(AppConstants.keyProviderChannelNumbers)) ?? false;
  Future<void> setProviderChannelNumbers(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyProviderChannelNumbers), value);
  bool getGuideTwoLineNames() =>
      _guideBool(AppConstants.keyGuideTwoLineNames) ?? false;
  Future<void> setGuideTwoLineNames(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyGuideTwoLineNames), value);
  bool getGuideLogosOnly() =>
      _guideBool(AppConstants.keyGuideLogosOnly) ?? false;
  Future<void> setGuideLogosOnly(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyGuideLogosOnly), value);

  bool getProgrammeArt() =>
      _prefs.getBool(_vk(AppConstants.keyProgrammeArt)) ?? true;
  Future<void> setProgrammeArt(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyProgrammeArt), value);

  String? getProgrammeArtCache() =>
      _prefs.getString(AppConstants.keyProgrammeArtCache);
  Future<void> setProgrammeArtCache(String value) =>
      _prefs.setString(AppConstants.keyProgrammeArtCache, value);

  String getGuideNameWidth() =>
      _guideString(AppConstants.keyGuideNameWidth) ?? 'normal';
  Future<void> setGuideNameWidth(String value) =>
      _prefs.setString(_vk(AppConstants.keyGuideNameWidth), value);
  Future<void> setGuideExpanded(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyGuideExpanded), value);
  bool getExpandedBrowse() =>
      _prefs.getBool(AppConstants.keyExpandedBrowse) ?? false;
  Future<void> setExpandedBrowse(bool value) =>
      _prefs.setBool(AppConstants.keyExpandedBrowse, value);
  bool getWideCards() => _prefs.getBool(AppConstants.keyWideCards) ?? false;
  Future<void> setWideCards(bool value) =>
      _prefs.setBool(AppConstants.keyWideCards, value);
  bool getGuideCompact() => _guideBool(AppConstants.keyGuideCompact) ?? false;
  Future<void> setGuideCompact(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyGuideCompact), value);

  bool getCompactUi() =>
      _prefs.getBool(_vk(AppConstants.keyCompactUi)) ?? false;
  Future<void> setCompactUi(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyCompactUi), value);

  String getUiSize() {
    final v = _prefs.getString(_vk(AppConstants.keyUiSize));
    if (v == 'compact' || v == 'normal' || v == 'large') return v!;
    return getCompactUi() ? 'compact' : 'normal';
  }

  Future<void> setUiSize(String value) => Future.wait([
        _prefs.setString(_vk(AppConstants.keyUiSize), value),

        setCompactUi(value == 'compact'),
      ]);

  String getMainTabs() {
    final v = _prefs.getString(_vk(AppConstants.keyMainTabs));
    return v == 'pill' || v == 'pill_auto' ? v! : 'column';
  }

  Future<void> setMainTabs(String value) =>
      _prefs.setString(_vk(AppConstants.keyMainTabs), value);

  String getColumnLines() =>
      _prefs.getString(_vk(AppConstants.keyColumnLines)) ?? '';
  Future<void> setColumnLines(String value) =>
      _prefs.setString(_vk(AppConstants.keyColumnLines), value);

  bool getFrostedTabBar() =>
      _prefs.getBool(_vk(AppConstants.keyFrostedTabBar)) ?? false;
  Future<void> setFrostedTabBar(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyFrostedTabBar), value);

  Set<String> getHubHiddenRows() =>
      (_prefs.getStringList(_vk(AppConstants.keyHubHiddenRows)) ?? const [])
          .toSet();
  Future<void> setHubHiddenRows(Set<String> keys) =>
      _prefs.setStringList(_vk(AppConstants.keyHubHiddenRows), keys.toList());

  bool getGuideFocusPreview() =>
      _guideBool(AppConstants.keyGuideFocusPreview) ?? false;
  Future<void> setGuideFocusPreview(bool value) =>
      _prefs.setBool(_vk(AppConstants.keyGuideFocusPreview), value);

  Set<String> getFavorites() =>
      (_prefs.getStringList(_vk(AppConstants.keyFavorites)) ?? []).toSet();
  Future<void> setFavorites(Set<String> ids) =>
      _prefs.setStringList(_vk(AppConstants.keyFavorites), ids.toList());

  Set<String> getFavoriteSeries() =>
      (_prefs.getStringList(_vk(AppConstants.keyFavoriteSeries)) ?? []).toSet();
  Future<void> setFavoriteSeries(Set<String> ids) =>
      _prefs.setStringList(_vk(AppConstants.keyFavoriteSeries), ids.toList());

  Set<String> getHiddenGroups(String playlistId) =>
      (_prefs.getStringList(_vkp(AppConstants.keyHiddenGroups, playlistId)) ??
              [])
          .toSet();
  Future<void> setHiddenGroups(String playlistId, Set<String> groups) =>
      _prefs.setStringList(
        _vkp(AppConstants.keyHiddenGroups, playlistId),
        groups.toList(),
      );

  Set<String> getGroupLocks(String playlistId) =>
      (_prefs.getStringList('${AppConstants.keyGroupLocks}_$playlistId') ??
              const [])
          .toSet();
  Future<void> setGroupLocks(String playlistId, Set<String> titles) =>
      _prefs.setStringList(
          '${AppConstants.keyGroupLocks}_$playlistId', titles.toList());

  Map<String, String> getPlaylistDns() {
    final raw = _prefs.getString(AppConstants.keyPlaylistDns);
    if (raw == null) return const {};
    try {
      final json = jsonDecode(raw);
      return json is Map
          ? {
              for (final e in json.entries)
                if (e.value is String) e.key.toString(): e.value as String
            }
          : const {};
    } catch (_) {
      return const {};
    }
  }

  Future<void> setPlaylistDns(Map<String, String> choices) =>
      _prefs.setString(AppConstants.keyPlaylistDns, jsonEncode(choices));

  File? _wireGuardFile;
  Map<String, Object?> _wireGuard = const {};
  Future<void> _wireGuardWrites = Future.value();

  @visibleForTesting
  static Directory? debugNoBackupDir;

  static const _wireGuardFileName = 'wireguard.json';

  Future<void> loadWireGuard({bool migrate = true}) async {
    final dir = await _noBackupDir();
    if (dir == null) return;
    final file = File('${dir.path}/$_wireGuardFileName');
    Map<String, Object?>? saved;
    try {
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is Map) saved = json.cast<String, Object?>();
      }
    } catch (e) {
      debugPrint('WireGuard: the saved tunnels could not be read ($e)');
    }
    final oldTunnels = _prefs.getString(AppConstants.keyWireGuardTunnels);
    final oldPlaylists = _prefs.getString(AppConstants.keyWireGuardPlaylists);
    final inPrefs = oldTunnels != null || oldPlaylists != null;
    _wireGuardFile = file;
    if (saved == null && inPrefs) {
      _wireGuard = {
        'tunnels': _jsonOrNull(oldTunnels),
        'playlists': _jsonOrNull(oldPlaylists),
      };
      if (!migrate) return;
      if (!await _writeWireGuard()) return;
    } else {
      _wireGuard = saved ?? const {};
    }
    if (migrate && inPrefs) {
      await _prefs.remove(AppConstants.keyWireGuardTunnels);
      await _prefs.remove(AppConstants.keyWireGuardPlaylists);
      debugPrint('WireGuard: tunnels moved out of the backed-up settings');
    }
  }

  Future<Directory?> _noBackupDir() async {
    if (debugNoBackupDir case final dir?) return dir;
    if (!Platform.isAndroid) return null;
    try {
      final files = await getApplicationSupportDirectory();
      final dir = Directory('${files.parent.path}/no_backup');
      await dir.create(recursive: true);
      return dir;
    } catch (e) {
      debugPrint('WireGuard: no no_backup folder ($e), tunnels stay in the '
          'settings');
      return null;
    }
  }

  static Object? _jsonOrNull(String? raw) {
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Object? _wireGuardValue(String name, String prefsKey) =>
      _wireGuardFile != null
          ? _wireGuard[name]
          : _jsonOrNull(_prefs.getString(prefsKey));

  Future<void> _setWireGuardValue(
      String name, String prefsKey, Object value) async {
    if (_wireGuardFile == null) {
      await _prefs.setString(prefsKey, jsonEncode(value));
      return;
    }
    _wireGuard = {..._wireGuard, name: value};
    await _writeWireGuard();
  }

  Future<bool> _writeWireGuard() {
    final file = _wireGuardFile!;
    final done = _wireGuardWrites.then((_) async {
      try {
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(jsonEncode(_wireGuard), flush: true);
        await temp.rename(file.path);
        return true;
      } catch (e) {
        debugPrint('WireGuard: the tunnels could not be saved ($e)');
        return false;
      }
    });
    _wireGuardWrites = done;
    return done;
  }

  Map<String, Object?> getMusicServer() {
    try {
      final json =
          jsonDecode(_prefs.getString(AppConstants.keyMusicServer) ?? '');
      return json is Map ? json.cast<String, Object?>() : const {};
    } catch (_) {
      return const {};
    }
  }

  Future<void> setMusicServer(Map<String, Object?> value) =>
      _prefs.setString(AppConstants.keyMusicServer, jsonEncode(value));

  List<Map<String, Object?>> getWireGuardTunnels() {
    final json = _wireGuardValue('tunnels', AppConstants.keyWireGuardTunnels);
    return json is List
        ? [
            for (final t in json)
              if (t is Map) t.cast<String, Object?>()
          ]
        : const [];
  }

  Future<void> setWireGuardTunnels(List<Map<String, Object?>> tunnels) =>
      _setWireGuardValue('tunnels', AppConstants.keyWireGuardTunnels, tunnels);

  Map<String, String> getWireGuardPlaylists() {
    final json =
        _wireGuardValue('playlists', AppConstants.keyWireGuardPlaylists);
    return json is Map
        ? {
            for (final e in json.entries)
              if (e.value is String) e.key.toString(): e.value as String
          }
        : const {};
  }

  Future<void> setWireGuardPlaylists(Map<String, String> playlists) =>
      _setWireGuardValue(
          'playlists', AppConstants.keyWireGuardPlaylists, playlists);

  Set<String> getHiddenChannels(String playlistId) =>
      (_prefs.getStringList(_vkp(AppConstants.keyHiddenChannels, playlistId)) ??
              [])
          .toSet();
  Future<void> setHiddenChannels(String playlistId, Set<String> rawIds) =>
      _prefs.setStringList(
        _vkp(AppConstants.keyHiddenChannels, playlistId),
        rawIds.toList(),
      );

  String? getPlaylistEditsJson(String playlistId) =>
      _prefs.getString(_vkp(AppConstants.keyPlaylistEdits, playlistId));
  Future<void> setPlaylistEditsJson(String playlistId, String json) =>
      _prefs.setString(_vkp(AppConstants.keyPlaylistEdits, playlistId), json);

  bool getConnectionCheck() =>
      _prefs.getBool(AppConstants.keyConnectionCheck) ?? false;
  Future<void> setConnectionCheck(bool value) =>
      _prefs.setBool(AppConstants.keyConnectionCheck, value);

  String getExternalPlayerMode() =>
      _prefs.getString(AppConstants.keyExternalPlayerMode) ?? 'off';
  Future<void> setExternalPlayerMode(String mode) =>
      _prefs.setString(AppConstants.keyExternalPlayerMode, mode);

  String? getExternalPlayerApp() {
    final app = _prefs.getString(AppConstants.keyExternalPlayerApp);
    return app == null || app.isEmpty ? null : app;
  }

  bool externalPlayerAppChosen() =>
      _prefs.containsKey(AppConstants.keyExternalPlayerApp);

  String? getExternalPlayerAppLabel() =>
      _prefs.getString(AppConstants.keyExternalPlayerAppLabel);

  bool getExternalPlayerVlcTold() =>
      _prefs.getBool(AppConstants.keyExternalPlayerVlcTold) ?? false;
  Future<void> setExternalPlayerVlcTold() =>
      _prefs.setBool(AppConstants.keyExternalPlayerVlcTold, true);

  Future<void> setExternalPlayerApp(String? package, {String? label}) async {
    if (package == null || package.isEmpty) {
      if (package == null) {
        await _prefs.remove(AppConstants.keyExternalPlayerApp);
      } else {
        await _prefs.setString(AppConstants.keyExternalPlayerApp, '');
      }
      await _prefs.remove(AppConstants.keyExternalPlayerAppLabel);
      return;
    }
    await _prefs.setString(AppConstants.keyExternalPlayerApp, package);
    await _prefs.setString(
        AppConstants.keyExternalPlayerAppLabel, label ?? package);
  }

  bool getCopyFallback() =>
      _prefs.getBool(AppConstants.keyCopyFallback) ?? true;
  Future<void> setCopyFallback(bool value) =>
      _prefs.setBool(AppConstants.keyCopyFallback, value);

  bool getCrossPlaylistFallback() =>
      _prefs.getBool(AppConstants.keyCrossPlaylistFallback) ?? true;
  Future<void> setCrossPlaylistFallback(bool value) =>
      _prefs.setBool(AppConstants.keyCrossPlaylistFallback, value);

  bool getRecentChannelsGroup() =>
      _prefs.getBool(AppConstants.keyRecentChannelsGroup) ?? false;
  Future<void> setRecentChannelsGroup(bool value) =>
      _prefs.setBool(AppConstants.keyRecentChannelsGroup, value);

  int getLiveBufferMs() => _prefs.getInt(AppConstants.keyLiveBufferMs) ?? 0;
  Future<void> setLiveBufferMs(int ms) =>
      _prefs.setInt(AppConstants.keyLiveBufferMs, ms);

  bool getReadAhead() => _prefs.getBool(AppConstants.keyReadAhead) ?? true;
  Future<void> setReadAhead(bool on) =>
      _prefs.setBool(AppConstants.keyReadAhead, on);

  int getLiveRewindMinutes() =>
      _prefs.getInt(AppConstants.keyLiveRewindMinutes) ?? 30;
  Future<void> setLiveRewindMinutes(int minutes) =>
      _prefs.setInt(AppConstants.keyLiveRewindMinutes, minutes);

  int getSkipSeconds() => _prefs.getInt(AppConstants.keySkipSeconds) ?? 10;
  Future<void> setSkipSeconds(int seconds) =>
      _prefs.setInt(AppConstants.keySkipSeconds, seconds);

  bool getMergePlaylists() =>
      _prefs.getBool(AppConstants.keyMergePlaylists) ?? false;
  Future<void> setMergePlaylists(bool value) =>
      _prefs.setBool(AppConstants.keyMergePlaylists, value);

  Map<String, String> getEpgIdOverrides(String playlistId) {
    final raw = _prefs.getString(
      '${AppConstants.keyEpgIdOverrides}_$playlistId',
    );
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, v as String),
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> setEpgIdOverrides(
    String playlistId,
    Map<String, String> overrides,
  ) =>
      _prefs.setString(
        '${AppConstants.keyEpgIdOverrides}_$playlistId',
        jsonEncode(overrides),
      );

  Map<String, ChannelLink> getChannelLinks(String playlistId) {
    final raw = _prefs.getString('${AppConstants.keyChannelLinks}_$playlistId');
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) {
        final m = v as Map<String, dynamic>;
        return MapEntry(k, (
          playlistId: m['playlistId'] as String,
          rawId: m['rawId'] as String,
        ));
      });
    } catch (_) {
      return {};
    }
  }

  Future<void> setChannelLinks(
    String playlistId,
    Map<String, ChannelLink> links,
  ) =>
      _prefs.setString(
        '${AppConstants.keyChannelLinks}_$playlistId',
        jsonEncode(
          links.map(
            (k, v) =>
                MapEntry(k, {'playlistId': v.playlistId, 'rawId': v.rawId}),
          ),
        ),
      );

  Set<String> getAutoPairedChannelLinks(String playlistId) =>
      (_prefs.getStringList(
                '${AppConstants.keyAutoPairedChannelLinks}_$playlistId',
              ) ??
              [])
          .toSet();
  Future<void> setAutoPairedChannelLinks(
    String playlistId,
    Set<String> rawIds,
  ) =>
      _prefs.setStringList(
        '${AppConstants.keyAutoPairedChannelLinks}_$playlistId',
        rawIds.toList(),
      );

  Set<String> getAutoPairedEpgOverrides(String playlistId) =>
      (_prefs.getStringList(
                '${AppConstants.keyAutoPairedEpgOverrides}_$playlistId',
              ) ??
              [])
          .toSet();
  Future<void> setAutoPairedEpgOverrides(
    String playlistId,
    Set<String> rawIds,
  ) =>
      _prefs.setStringList(
        '${AppConstants.keyAutoPairedEpgOverrides}_$playlistId',
        rawIds.toList(),
      );

  Set<String> getFavoritedGroups(String playlistId) => (_prefs.getStringList(
            _vkp(AppConstants.keyFavoritedGroups, playlistId),
          ) ??
          [])
      .toSet();
  Future<void> setFavoritedGroups(String playlistId, Set<String> groups) =>
      _prefs.setStringList(
        _vkp(AppConstants.keyFavoritedGroups, playlistId),
        groups.toList(),
      );

  Map<String, String> getGroupColors(String scope) {
    final raw = _prefs.getString(_vkp(AppConstants.keyGroupColors, scope));
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return {};
      return {
        for (final e in map.entries)
          if (e.value is String) '${e.key}': e.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> setGroupColors(String scope, Map<String, String> colors) {
    final key = _vkp(AppConstants.keyGroupColors, scope);
    return colors.isEmpty
        ? _prefs.remove(key)
        : _prefs.setString(key, jsonEncode(colors));
  }

  List<String> getGroupOrder(String playlistId, String type) =>
      _prefs.getStringList(
        _vkp('${AppConstants.keyGroupOrder}_$type', playlistId),
      ) ??
      [];
  Future<void> setGroupOrder(
    String playlistId,
    String type,
    List<String> titles,
  ) =>
      _prefs.setStringList(
        _vkp('${AppConstants.keyGroupOrder}_$type', playlistId),
        titles,
      );

  Set<String> getHiddenPlaylistGroups(String category) => (_prefs.getStringList(
            _vk('${AppConstants.keyHiddenPlaylistGroups}_$category'),
          ) ??
          const <String>[])
      .toSet();
  Future<void> setHiddenPlaylistGroups(String category, Set<String> ids) =>
      _prefs.setStringList(
        _vk('${AppConstants.keyHiddenPlaylistGroups}_$category'),
        ids.toList(),
      );

  Set<String> getPlaylistsOff({String? viewerId}) => (_prefs.getStringList(
              _vk(AppConstants.keyPlaylistsOff, viewerId: viewerId)) ??
          const <String>[])
      .toSet();
  Future<void> setPlaylistsOff(Set<String> ids, {String? viewerId}) {
    final key = _vk(AppConstants.keyPlaylistsOff, viewerId: viewerId);
    return ids.isEmpty
        ? _prefs.remove(key)
        : _prefs.setStringList(key, ids.toList()..sort());
  }

  Map<String, List<String>> getChannelOrder(String playlistId) {
    final raw = _prefs.getString(
      _vkp(AppConstants.keyChannelOrder, playlistId),
    );
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in decoded.entries)
          e.key: (e.value as List).map((v) => v as String).toList(),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> setChannelOrder(
    String playlistId,
    Map<String, List<String>> order,
  ) =>
      _prefs.setString(
        _vkp(AppConstants.keyChannelOrder, playlistId),
        jsonEncode(order),
      );

  String? getMyGroups() => _prefs.getString(_vk(AppConstants.keyMyGroups));

  String? getGameReminders({String? viewerId}) =>
      _prefs.getString(_vk(AppConstants.keyGameReminders, viewerId: viewerId));
  Future<void> setGameReminders(String json, {String? viewerId}) async {
    final viewer = viewerId ?? getActiveViewerId();
    if (persistGameReminders case final save?) {
      await save(viewer, json);
    } else {
      await _prefs.setString(
        _vk(AppConstants.keyGameReminders, viewerId: viewer),
        json,
      );
    }
    onSportsNotificationsChanged?.call();
  }

  String? getProgrammeReminders({String? viewerId}) => _prefs.getString(
        _vk(AppConstants.keyProgrammeReminders, viewerId: viewerId),
      );
  Future<void> setProgrammeReminders(String json, {String? viewerId}) =>
      _prefs.setString(
        _vk(AppConstants.keyProgrammeReminders, viewerId: viewerId),
        json,
      );

  String? getEpisodeAlerts({String? viewerId}) =>
      _prefs.getString(_vk(AppConstants.keyEpisodeAlerts, viewerId: viewerId));
  Future<void> setEpisodeAlerts(String json, {String? viewerId}) => _prefs
      .setString(_vk(AppConstants.keyEpisodeAlerts, viewerId: viewerId), json);

  String? getMatchScoreAlerts({String? viewerId}) => _prefs.getString(
        _vk(AppConstants.keyMatchScoreAlerts, viewerId: viewerId),
      );
  Future<void> setMatchScoreAlerts(String json, {String? viewerId}) =>
      _sportsChanged(
        _prefs.setString(
          _vk(AppConstants.keyMatchScoreAlerts, viewerId: viewerId),
          json,
        ),
      );

  List<String> getLeagueGoalAlerts({String? viewerId}) =>
      _prefs.getStringList(
        _vk(AppConstants.keyLeagueGoalAlerts, viewerId: viewerId),
      ) ??
      const [];
  Future<void> setLeagueGoalAlerts(List<String> ids, {String? viewerId}) =>
      _sportsChanged(
        _prefs.setStringList(
          _vk(AppConstants.keyLeagueGoalAlerts, viewerId: viewerId),
          ids,
        ),
      );

  String? getSportsChannelLists({String? viewerId}) => _prefs.getString(
        _vk(AppConstants.keySportsChannelLists, viewerId: viewerId),
      );
  Future<void> setSportsChannelLists(String json, {String? viewerId}) =>
      _prefs.setString(
        _vk(AppConstants.keySportsChannelLists, viewerId: viewerId),
        json,
      );
  Future<void> setMyGroups(String json) =>
      _prefs.setString(_vk(AppConstants.keyMyGroups), json);

  String? getSavedLiveKeys(String viewerId) =>
      _prefs.getString(_vk(AppConstants.keySavedLiveKeys, viewerId: viewerId));
  Future<void> setSavedLiveKeys(String json, String viewerId) => _prefs
      .setString(_vk(AppConstants.keySavedLiveKeys, viewerId: viewerId), json);

  int getLiveListGen(String playlistId) =>
      _prefs.getInt('${AppConstants.keyLiveListGen}_$playlistId') ?? 0;
  Future<void> bumpLiveListGen(String playlistId) => _prefs.setInt(
      '${AppConstants.keyLiveListGen}_$playlistId',
      getLiveListGen(playlistId) + 1);

  int? getSavedLiveGen(String viewerId, String playlistId) => _prefs.getInt(
      _vk('${AppConstants.keySavedLiveGen}_$playlistId', viewerId: viewerId));
  Future<void> setSavedLiveGen(String viewerId, String playlistId, int gen) =>
      _prefs.setInt(
          _vk('${AppConstants.keySavedLiveGen}_$playlistId',
              viewerId: viewerId),
          gen);

  String? getSavedLineKeys(String viewerId) =>
      _prefs.getString(_vk(AppConstants.keySavedLineKeys, viewerId: viewerId));
  Future<void> setSavedLineKeys(String json, String viewerId) => _prefs
      .setString(_vk(AppConstants.keySavedLineKeys, viewerId: viewerId), json);

  List<String> getFavoriteLiveOrder() =>
      _prefs.getStringList(_vk(AppConstants.keyFavoriteLiveOrder)) ?? [];
  Future<void> setFavoriteLiveOrder(
    List<String> ids, {
    String? viewerId,
  }) async =>
      _prefs.setStringList(
        _vk(AppConstants.keyFavoriteLiveOrder, viewerId: viewerId),
        ids,
      );

  String? getFavoriteLiveSort() =>
      _prefs.getString(_vk(AppConstants.keyFavoriteLiveSort));
  Future<void> setFavoriteLiveSort(String value, {String? viewerId}) async =>
      _prefs.setString(
        _vk(AppConstants.keyFavoriteLiveSort, viewerId: viewerId),
        value,
      );

  static const _maxRecentSearches = 10;

  List<String> getRecentSearches() =>
      _prefs.getStringList(_vk(AppConstants.keyRecentSearches)) ?? [];

  Map<String, String> getSearchViews() {
    final raw = _prefs.getString(_vk(AppConstants.keySearchViews));
    if (raw == null || raw.isEmpty) return {};
    final out = <String, String>{};
    for (final part in raw.split(',')) {
      final i = part.indexOf(':');
      if (i > 0) out[part.substring(0, i)] = part.substring(i + 1);
    }
    return out;
  }

  Future<void> setSearchViews(Map<String, String> views) => _prefs.setString(
      _vk(AppConstants.keySearchViews),
      [for (final e in views.entries) '${e.key}:${e.value}'].join(','));

  Future<void> addRecentSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return Future.value();
    final list = getRecentSearches()
        .where((s) => s.toLowerCase() != trimmed.toLowerCase())
        .toList();
    list.insert(0, trimmed);
    if (list.length > _maxRecentSearches) {
      list.removeRange(_maxRecentSearches, list.length);
    }
    return _prefs.setStringList(_vk(AppConstants.keyRecentSearches), list);
  }

  Future<void> clearRecentSearches() =>
      _prefs.remove(_vk(AppConstants.keyRecentSearches));

  DateTime? getEpgLastUpdated() {
    final raw = _prefs.getString(AppConstants.keyEpgLastUpdated);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setEpgLastUpdated(DateTime time) =>
      _prefs.setString(AppConstants.keyEpgLastUpdated, time.toIso8601String());

  DateTime? getLastFullSyncAt(String playlistId) {
    final raw = _prefs.getString(
      '${AppConstants.keyLastFullSyncAt}_$playlistId',
    );
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setLastFullSyncAt(String playlistId, DateTime time) =>
      _prefs.setString(
        '${AppConstants.keyLastFullSyncAt}_$playlistId',
        time.toIso8601String(),
      );

  List<String> channelDataFor(String playlistId) {
    final found = <String>{};
    final named = '$playlistId::';
    const perPlaylist = {
      AppConstants.keyHiddenChannels: 'hidden channels',
      AppConstants.keyPlaylistEdits: 'editor edits',
      AppConstants.keyChannelOrder: 'channel order',
      AppConstants.keyEpgIdOverrides: 'guide links',
      AppConstants.keyChannelLinks: 'channel links',
    };
    const caches = [
      AppConstants.keyWhatsNewVodIds,
      AppConstants.keyWhatsNewSeriesIds,
    ];
    bool ofPlaylist(String key, String base) {
      final own = '${base}_$playlistId';
      return key == own ||
          key.startsWith('$own${AppConstants.viewerKeySuffix}');
    }

    for (final key in _prefs.getKeys()) {
      final value = _prefs.get(key);
      if (!_holdsSomething(value)) continue;
      final store = perPlaylist.entries
          .where((e) => ofPlaylist(key, e.key))
          .map((e) => e.value)
          .firstOrNull;
      if (store != null) {
        found.add(store);
      } else if (!caches.any(key.startsWith) &&
          (key.contains(named) || _names(value, named))) {
        final i = key.indexOf(AppConstants.viewerKeySuffix);
        final base = i < 0 ? key : key.substring(0, i);
        final cut = base.indexOf(named);
        found.add(cut < 0 ? base : base.substring(0, cut));
      }
    }
    return found.toList()..sort();
  }

  static bool _holdsSomething(Object? value) => switch (value) {
        null => false,
        String s => !const {'', '{}', '[]', 'null'}.contains(s.trim()),
        List l => l.isNotEmpty,
        num n => n != 0,
        _ => true,
      };

  static bool _names(Object? value, String named) => switch (value) {
        String s => s.contains(named),
        List l => l.any((e) => '$e'.contains(named)),
        _ => false,
      };

  ({DateTime at, String link})? getXtreamSwitchChecked(String playlistId) {
    final raw = _xtreamSwitchChecked()[playlistId];
    final parts = raw?.split('|');
    final ms = int.tryParse(parts?.first ?? '');
    if (parts == null || parts.length != 2 || ms == null) return null;
    return (at: DateTime.fromMillisecondsSinceEpoch(ms), link: parts[1]);
  }

  Future<void> setXtreamSwitchChecked(String playlistId, String linkHash,
      {DateTime? at}) {
    final all = _xtreamSwitchChecked()
      ..[playlistId] =
          '${(at ?? DateTime.now()).millisecondsSinceEpoch}|$linkHash';
    return _prefs.setString(
        AppConstants.keyXtreamSwitchChecked, jsonEncode(all));
  }

  Map<String, String> _xtreamSwitchChecked() {
    try {
      final json = jsonDecode(
          _prefs.getString(AppConstants.keyXtreamSwitchChecked) ?? '{}');
      return json is Map
          ? {
              for (final e in json.entries)
                if (e.value is String) '${e.key}': e.value as String
            }
          : {};
    } catch (_) {
      return {};
    }
  }

  DateTime? getXtreamListFailedAt(String playlistId) {
    final raw = _prefs.getString(
      '${AppConstants.keyXtreamListFailed}_$playlistId',
    );
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setXtreamListFailedAt(String playlistId, DateTime? time) {
    final key = '${AppConstants.keyXtreamListFailed}_$playlistId';
    return time == null
        ? _prefs.remove(key)
        : _prefs.setString(key, time.toIso8601String());
  }

  String? getLastChannelId() =>
      _prefs.getString(_vk(AppConstants.keyLastChannelId));
  Future<void> setLastChannelId(String id) =>
      _prefs.setString(_vk(AppConstants.keyLastChannelId), id);
  Future<void> clearLastChannelId() =>
      _prefs.remove(_vk(AppConstants.keyLastChannelId));

  final Map<String, Map<String, String>> _archiveAliases = {};

  int archiveIdentityRevision = 0;
  Map<String, String> _aliasesFor(String viewer) =>
      _archiveAliases.putIfAbsent(viewer, () {
        try {
          return Map<String, String>.from(
            jsonDecode(
              _prefs.getString(
                    _vk('vesper_archive_identities', viewerId: viewer),
                  ) ??
                  '{}',
            ) as Map,
          );
        } catch (_) {
          return <String, String>{};
        }
      });
  String _progressId(String id, {String? viewer}) {
    if (!id.startsWith('archive::')) return id;
    final aliases = _aliasesFor(viewer ?? _activeViewerId);
    final seen = <String>{};
    var current = id;
    while (
        aliases.containsKey(current) && seen.add(current) && seen.length < 8) {
      current = aliases[current]!;
    }
    return current;
  }

  String archiveMappedIdentity(String id) => _progressId(id);

  Future<void> registerArchiveIdentity(String legacy, String canonical) =>
      registerArchiveIdentities({legacy: canonical});

  Future<void> registerArchiveIdentities(Map<String, String> identities) async {
    final viewer = _activeViewerId;
    final aliases = _aliasesFor(viewer);
    final writes = <Future<bool>>[];
    var changed = false;
    String key(String prefix, String id) => _vk('$prefix$id', viewerId: viewer);
    for (final entry in identities.entries) {
      final legacy = entry.key, canonical = entry.value;
      if (aliases[legacy] == canonical || legacy == canonical) continue;
      final previous = _progressId(legacy, viewer: viewer);
      final position = _prefs.getInt(
        key(AppConstants.keyLastPositionPrefix, previous),
      );
      final duration = _prefs.getInt(
        key(AppConstants.keyLastDurationPrefix, previous),
      );
      final fraction = _prefs.getBool(
        key(AppConstants.keyLastPositionPrefix, 'frac:$previous'),
      );
      aliases[legacy] = canonical;
      archiveIdentityRevision++;
      changed = true;
      if (position != null &&
          !_prefs.containsKey(
            key(AppConstants.keyLastPositionPrefix, canonical),
          )) {
        writes.add(
          _prefs.setInt(
            key(AppConstants.keyLastPositionPrefix, canonical),
            position,
          ),
        );
        if (duration != null) {
          writes.add(
            _prefs.setInt(
              key(AppConstants.keyLastDurationPrefix, canonical),
              duration,
            ),
          );
        }
        if (fraction == true) {
          writes.add(
            _prefs.setBool(
              key(AppConstants.keyLastPositionPrefix, 'frac:$canonical'),
              true,
            ),
          );
        }
      }
      final resumeKey = _vk(
        'vesper_archive_resume_source_$canonical',
        viewerId: viewer,
      );
      final choice = _prefs.getString(
        _vk('vesper_archive_resume_source_$previous', viewerId: viewer),
      );
      if (choice != null && !_prefs.containsKey(resumeKey)) {
        writes.add(_prefs.setString(resumeKey, choice));
      }
    }
    if (changed) {
      writes.add(
        _prefs.setString(
          _vk('vesper_archive_identities', viewerId: viewer),
          jsonEncode(aliases),
        ),
      );
    }
    await Future.wait(writes);
  }

  String _positionKey(String channelId) =>
      _vk('${AppConstants.keyLastPositionPrefix}${_progressId(channelId)}');
  String _durationKey(String channelId) =>
      _vk('${AppConstants.keyLastDurationPrefix}${_progressId(channelId)}');

  String? getArchiveResumeSource(
    String channelId, {
    String? viewerId,
  }) =>
      _prefs.getString(
        _vk(
          'vesper_archive_resume_source_${_progressId(channelId, viewer: viewerId)}',
          viewerId: viewerId,
        ),
      );
  Future<void> setArchiveResumeSource(
    String channelId,
    String json, {
    String? viewerId,
  }) =>
      _prefs.setString(
        _vk(
          'vesper_archive_resume_source_${_progressId(channelId, viewer: viewerId)}',
          viewerId: viewerId,
        ),
        json,
      );

  int getLastPosition(String channelId) =>
      _prefs.getInt(_positionKey(channelId)) ?? 0;
  Future<void> setLastPosition(String channelId, int milliseconds) =>
      _prefs.setInt(_positionKey(channelId), milliseconds);

  int getLastDuration(String channelId) =>
      _prefs.getInt(_durationKey(channelId)) ?? 0;

  static const resumeFractionScale = 1000000;
  String _fractionKey(String channelId) => _vk(
        '${AppConstants.keyLastPositionPrefix}frac:${_progressId(channelId)}',
      );

  Future<void> setResumeFraction(String channelId, double fraction) async {
    await _prefs.setBool(_fractionKey(channelId), true);
    await setLastDuration(channelId, resumeFractionScale);
    await setLastPosition(
      channelId,
      (fraction.clamp(0.0, 1.0) * resumeFractionScale).round(),
    );
  }

  bool isResumeFraction(String channelId) =>
      _prefs.getBool(_fractionKey(channelId)) ?? false;

  Future<void> clearResumeFraction(String channelId) =>
      _prefs.remove(_fractionKey(channelId));
  Future<void> setLastDuration(String channelId, int milliseconds) =>
      _prefs.setInt(_durationKey(channelId), milliseconds);

  double? getWatchedFraction(String channelId) {
    final duration = getLastDuration(channelId);
    final position = getLastPosition(channelId);
    if (duration <= 0 || position <= 0) return null;
    return (position / duration).clamp(0.0, 1.0);
  }

  bool isFullyWatched(String channelId) {
    final fraction = getWatchedFraction(channelId);
    return fraction != null && fraction >= 0.95;
  }

  Future<void> clearPlaybackPositions() async {
    final ownSuffix = '${AppConstants.viewerKeySuffix}$_activeViewerId';
    final isMain = _activeViewerId == AppConstants.mainViewerId;
    final keys = _prefs
        .getKeys()
        .where(
          (k) =>
              (k.startsWith(AppConstants.keyLastPositionPrefix) ||
                  k.startsWith(AppConstants.keyLastDurationPrefix)) &&
              (isMain
                  ? !k.contains(AppConstants.viewerKeySuffix)
                  : k.endsWith(ownSuffix)),
        )
        .toList();
    for (final key in keys) {
      await _prefs.remove(key);
    }
  }

  String? getCloudTransfer() => _prefs.getString(AppConstants.keyCloudTransfer);
  Future<void> setCloudTransfer(String? json) => json == null
      ? _prefs.remove(AppConstants.keyCloudTransfer)
      : _prefs.setString(AppConstants.keyCloudTransfer, json);

  static const _transferSkipExact = {
    AppConstants.keyEpgCache,
    AppConstants.keyEpgLastUpdated,
    AppConstants.keyLayoutMode,
    AppConstants.keyWindowsWindowed,
    AppConstants.keyWindowsBounds,
    AppConstants.keyMusicServerBackground,
    AppConstants.keyDesktopVolume,
    AppConstants.keyDesktopMuted,
    AppConstants.keyHideVideoOnSports,
    AppConstants.keyCompatVideo,
    AppConstants.keyDeviceDefaults,
    AppConstants.keyAudioPassthrough,
    AppConstants.keyAudioDelayMs,
    AppConstants.keyVideoMediaOverlay,
    AppConstants.keyNativeVideoSurface,
    AppConstants.keyUiTexture,
    AppConstants.keyMatchFrameRate,
    AppConstants.keyMatch5060Only,
    AppConstants.keyMatchResolution,
    AppConstants.keyStartSectionPending,
    AppConstants.keyFastStartup,
    AppConstants.keyLauncherState,
    AppConstants.keyPlaylistEnabled,
    AppConstants.keyPinFailCount,
    AppConstants.keyPinLockedUntil,
    AppConstants.keyFavoritesDbReconciled,
    AppConstants.keyCloudTransfer,
    AppConstants.keySplashGreeting,
    AppConstants.keySkippedUpdateVersion,
    AppConstants.keyUpdateChannel,
    AppConstants.keyAppleTvTouch,
    AppConstants.keyArchiveReadyWatch,
    AppConstants.keyContentUpdates,
    AppConstants.keyContentUpdatesNextDue,

    AppConstants.keyAutoStart,

    AppConstants.keyFreeGuideLinks,

  };

  static const _transferSkipPrefixes = [

    AppConstants.keyWhatsNewTmdbLastRefreshed,
    AppConstants.keyWhatsNewVodIds,
    AppConstants.keyWhatsNewSeriesIds,
    AppConstants.keyWhatsNewBuiltFor,

    AppConstants.keyPlayedAt,
    AppConstants.keyTraktPausedHidden,
    AppConstants.keyLastFullSyncAt,

    AppConstants.keyProgrammeArtCache,
    AppConstants.keyXtreamListFailed,
    AppConstants.keyGameReminders,
    AppConstants.keyProgrammeReminders,
    AppConstants.keyMatchScoreAlerts,
    _goalPhoneCheckpoint,
    AppConstants.keyAiDevicePrefix,

    AppConstants.keyPlayOnTvPrefix,
    AppConstants.keySportsDbRounds,
    AppConstants.keyNextEpisodes,

    AppConstants.keyCatchupPlaces,

    AppConstants.keyWallpaperOnProfiles,

    AppConstants.keySyncHome,

    AppConstants.keyWireGuardTunnels,
    AppConstants.keyWireGuardPlaylists,

    AppConstants.keyMusicServer,

    AppConstants.keyLiveListGen,
    AppConstants.keySavedLiveGen,
  ];

  static const _goalPhoneCheckpoint = 'vesper_goal_phone_checkpoint';

  static const _transferOnlySkipPrefixes = [
    AppConstants.keyRemoteButtons,
    AppConstants.keyPlayerArrows,
    AppConstants.keyReadAhead,

    AppConstants.keyLiveRewindMinutes,

    AppConstants.keyAppleTvRender1080,

    AppConstants.keyExternalPlayer,

    AppConstants.keyPlayerEngine,

    AppConstants.keyMusicHistory,
    AppConstants.keyMusicQueue,

    AppConstants.keyPlaylistDns,

    AppConstants.keyXtreamSwitchChecked,

    AppConstants.keySubtitleDelays,

    AppConstants.keyMusicSound,
  ];

  static bool _transferable(String key) =>
      !_transferSkipExact.contains(key) &&
      !_transferSkipPrefixes.any(key.startsWith) &&
      !_transferOnlySkipPrefixes.any(key.startsWith);

  static const _backupSkipExact = {
    AppConstants.keyEpgCache,
    AppConstants.keyEpgLastUpdated,
    AppConstants.keyPinFailCount,
    AppConstants.keyPinLockedUntil,
    AppConstants.keyCloudTransfer,
    AppConstants.keyLastAutoBackup,
    AppConstants.keyContentUpdatesNextDue,

  };

  static bool _backupable(String key) =>
      !_backupSkipExact.contains(key) &&
      !_transferSkipPrefixes.any(key.startsWith);

  static const _signInKeys = {
    AppConstants.keyDispatcharr,
    AppConstants.keyTuliprox,
  };

  static bool Function(String key) _keepSignInsUnless(
    Map<String, Object?> values,
  ) =>
      (key) => _signInKeys.contains(key) && !values.containsKey(key);

  Map<String, Object> exportForBackup() => _exportWhere(_backupable);

  Future<void> importForBackup(Map<String, Object?> values) =>
      _importWhere(values, _backupable, keep: _keepSignInsUnless(values));

  Map<String, Object> _exportWhere(
    bool Function(String key) include, {
    bool Function(String key)? skip,
  }) {
    final out = <String, Object>{};
    for (final key in _prefs.getKeys()) {
      if (!include(key) || (skip?.call(key) ?? false)) continue;
      final v = _prefs.get(key);
      final tagged = switch (v) {
        String s => {'t': 's', 'v': s},
        bool b => {'t': 'b', 'v': b},
        int i => {'t': 'i', 'v': i},
        double x => {'t': 'd', 'v': x},

        List l => {
            't': 'l',
            'v': [for (final x in l) '$x'],
          },
        _ => null,
      };
      if (tagged != null) out[key] = tagged;
    }
    return out;
  }

  Future<void> _importWhere(
    Map<String, Object?> values,
    bool Function(String key) include, {
    bool Function(String key)? keep,
  }) async {
    final previous = getViewerProfiles();
    for (final key in _prefs.getKeys().toList()) {
      if (keep?.call(key) ?? false) continue;
      if (include(key)) await _prefs.remove(key);
    }
    for (final entry in values.entries) {
      if (entry.key == 'vesper_profile_photos' ||
          entry.key == 'vesper_imported_playlists' ||
          entry.key == _historyFilesKey ||
          entry.key == _recordingSettingsKey) {
        continue;
      }
      if (!include(entry.key)) continue;
      if (entry.key == _transferArchiveExcluded) continue;
      if (keep?.call(entry.key) ?? false) continue;
      final tagged = entry.value;
      if (tagged is! Map) continue;
      final v = tagged['v'];
      switch (tagged['t']) {
        case 's' when v is String:
          await _prefs.setString(entry.key, v);
        case 'b' when v is bool:
          await _prefs.setBool(entry.key, v);
        case 'i' when v is int:
          await _prefs.setInt(entry.key, v);
        case 'd' when v is num:
          await _prefs.setDouble(entry.key, v.toDouble());
        case 'l' when v is List:
          await _prefs.setStringList(entry.key, [
            for (final s in v)
              if (s is String) s,
          ]);
      }
    }
    final history = values[_historyFilesKey];
    if (history is Map) {
      for (final e in history.entries) {
        final name = e.key, text = e.value;
        if (name is String && text is String && isRecentlyPlayedFile(name)) {
          await writeCacheFile(name, text);
        }
      }
    }
    if (values[_recordingSettingsKey] case final Map r) {
      await _restoreRecordingSettings(r);
    }
    final snapshots = values['vesper_imported_playlists'];
    if (snapshots is Map && snapshots.isNotEmpty) {
      await setPlaylists(
        await localPlaylists.restore(getPlaylists(), snapshots),
      );
    }
    final photoIds = {
      ...previous.where((p) => p.photoVersion > 0).map((p) => p.id),
      ...getViewerProfiles().where((p) => p.photoVersion > 0).map((p) => p.id),
    };
    if (photoIds.isNotEmpty) {
      final photos = values['vesper_profile_photos'];
      await profilePhotos.restore(
        photos is Map ? photos : {},
        photoIds.where(ProfilePhotos.validId),
      );
    }
  }

  bool getAutoBackup() => _prefs.getBool(AppConstants.keyAutoBackup) ?? false;
  Future<void> setAutoBackup(bool value) =>
      _prefs.setBool(AppConstants.keyAutoBackup, value);
  int getAutoBackupDays() {
    final d = _prefs.getInt(AppConstants.keyAutoBackupDays);
    return d == null || d < 1 || d > 90 ? 7 : d;
  }

  Future<void> setAutoBackupDays(int days) =>
      _prefs.setInt(AppConstants.keyAutoBackupDays, days);

  bool getBackupToICloud() =>
      _prefs.getBool(AppConstants.keyBackupICloud) ?? false;
  Future<void> setBackupToICloud(bool value) =>
      _prefs.setBool(AppConstants.keyBackupICloud, value);
  DateTime? getLastAutoBackup() {
    final ms = _prefs.getInt(AppConstants.keyLastAutoBackup);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setLastAutoBackup(DateTime when) => _prefs.setInt(
        AppConstants.keyLastAutoBackup,
        when.millisecondsSinceEpoch,
      );

  static bool _isArchiveKey(String key) =>
      key == AppConstants.keyArchiveSources ||
      key.startsWith('vesper_archive_') ||
      key.startsWith(AppConstants.keyArchiveHistory) ||
      key.startsWith(AppConstants.keyArchiveFavorites) ||
      key.startsWith(AppConstants.keyArchiveRecentSearches) ||
      key.contains('archive::arc_');

  static const _transferArchiveExcluded = 'vesper_transfer_archive_excluded';

  Map<String, Object> exportForTransfer({bool includeArchive = true}) => {
        if (!includeArchive) _transferArchiveExcluded: {'t': 'b', 'v': true},
        ..._exportWhere(_transferable,
            skip: includeArchive ? null : _isArchiveKey),
      };

  Future<void> importForTransfer(Map<String, Object?> values) {
    final keepSignIns = _keepSignInsUnless(values);
    final archive = values.containsKey(_transferArchiveExcluded);
    return _importWhere(
      values,
      _transferable,
      keep: (key) => keepSignIns(key) || (archive && _isArchiveKey(key)),
    );
  }

  static const _syncSkipExact = {
    AppConstants.keyActiveViewerId,
    AppConstants.keyAutoBackup,
    AppConstants.keyAutoBackupDays,
    AppConstants.keyLastAutoBackup,
    AppConstants.keyBackupICloud,
    AppConstants.keyVideoFill,
    AppConstants.keyVideoFit,
    AppConstants.keyAutoTrailers,
    AppConstants.keyCardTrailers,
    AppConstants.keySubtitleScale,
    AppConstants.keySubtitleBackground,
    AppConstants.keySubtitleColour,
    AppConstants.keySubtitleFont,
    AppConstants.keyLiveGroupSort,
    AppConstants.keyStartSection,
    AppConstants.keyMusicOnly,
    AppConstants.keyLauncherRows,
    AppConstants.keyLauncherLive,
    AppConstants.keyLauncherSearch,
    AppConstants.keyBackgroundSync,
    AppConstants.keyLaunchWithProfiles,
    AppConstants.keyProfileRelock,

    AppConstants.keyDataOverlay,
    AppConstants.keyDataOverlayItems,
    AppConstants.keyDataOverlayCorner,
    AppConstants.keyDataOverlayTransparency,
    AppConstants.keyDataOverlaySize,
    AppConstants.keyDataOverlayShown,
    AppConstants.keyDataOverlayMultiview,

    AppConstants.keyConnectionCheck,
  };

  static bool _syncable(String key) =>
      key == AppConstants.keySyncHome ||
      (_transferable(key) && !_syncSkipExact.contains(key));

  static bool isLiveSyncKey(String key) =>
      _liveSyncPrefixes.any(key.startsWith);

  static const _liveSyncPrefixes = [
    AppConstants.keyFavorites,
    AppConstants.keyFavoriteSeries,
    AppConstants.keyFavoritedGroups,
    AppConstants.keyGroupColors,
    AppConstants.keyFavoriteLiveOrder,
    AppConstants.keyFavoriteLiveSort,
    AppConstants.keyMyGroups,

    AppConstants.keySavedLiveKeys,
    AppConstants.keySavedLineKeys,
    AppConstants.keyHiddenGroups,
    AppConstants.keyShownGroups,
    AppConstants.keyHiddenChannels,
    AppConstants.keyHiddenPlaylistGroups,

    AppConstants.keyGroupLocks,
    AppConstants.keyPlaylistsOff,
    AppConstants.keyLastPositionPrefix,
    AppConstants.keyLastDurationPrefix,
    AppConstants.keyPaletteId,

    AppConstants.keyArchiveHistory,

    AppConstants.keyMultiviewPresets,

    AppConstants.keySyncHome,
  ];

  Map<String, Object?> exportForSync() {
    final out = _exportWhere(_syncable);
    if (_launchWithoutPlaylist) {
      final current = _prefs.getString(AppConstants.keyPlaylists);
      final empty = current == null || current.isEmpty || current == '[]';
      final held = _heldPlaylistForSync;
      if (empty && held != null && held.isNotEmpty && held != '[]') {
        out[AppConstants.keyPlaylists] = {'t': 's', 'v': held};
      }
    }
    final playlists = out[AppConstants.keyPlaylists];
    if (playlists is Map && playlists['v'] is String) {
      try {
        final list = jsonDecode(playlists['v'] as String);
        if (list is List && list.any(LocalPlaylistFiles.isDeviceOnlyEntry)) {
          out[AppConstants.keyPlaylists] = {
            't': 's',
            'v': jsonEncode([
              for (final e in list)
                if (!LocalPlaylistFiles.isDeviceOnlyEntry(e)) e,
            ]),
          };
        }
      } on FormatException {

      }
    }
    return out;
  }

  (Map<String, Object?>, Set<String>) _keepDeviceOnlyPlaylists(
    Map<String, Object?> changed,
    Set<String> removed,
  ) {
    const key = AppConstants.keyPlaylists;
    if (!changed.containsKey(key) && !removed.contains(key)) {
      return (changed, removed);
    }
    final mine = <Map>[];
    try {
      final saved = jsonDecode(_prefs.getString(key) ?? '[]');
      if (saved is List) {
        mine.addAll(saved.whereType<Map>().where(
              LocalPlaylistFiles.isDeviceOnlyEntry,
            ));
      }
    } on FormatException {
      return (changed, removed);
    }
    if (mine.isEmpty) return (changed, removed);
    var incoming = const <Object?>[];
    final tagged = changed[key];
    if (tagged is Map && tagged['t'] == 's' && tagged['v'] is String) {
      try {
        final list = jsonDecode(tagged['v'] as String);
        if (list is! List) return (changed, removed);
        incoming = list;
      } on FormatException {
        return (changed, removed);
      }
    } else if (!removed.contains(key)) {
      return (changed, removed);
    }

    final ids = {for (final e in mine) e['id']};
    final merged = [
      for (final e in incoming)
        if (!(e is Map && ids.contains(e['id']))) e,
      ...mine,
    ];
    return (
      {
        ...changed,
        key: {'t': 's', 'v': jsonEncode(merged)},
      },
      {...removed}..remove(key),
    );
  }

  Future<void> applySyncChanges(
    Map<String, Object?> changed,
    Set<String> removed,
  ) async {
    if (_launchWithoutPlaylist) {
      changed = Map<String, Object?>.of(changed)
        ..remove(AppConstants.keyPlaylists);
      removed = {...removed}..remove(AppConstants.keyPlaylists);
    }
    (changed, removed) = _keepDeviceOnlyPlaylists(changed, removed);
    final before = getViewerProfiles();

    final writes = <Future<bool>>[
      for (final key in removed)
        if (_syncable(key)) _prefs.remove(key),
    ];
    for (final entry in changed.entries) {
      if (!_syncable(entry.key)) continue;
      final tagged = entry.value;
      if (tagged is! Map) continue;
      final v = tagged['v'];
      final write = switch (tagged['t']) {
        's' when v is String => _prefs.setString(entry.key, v),
        'b' when v is bool => _prefs.setBool(entry.key, v),
        'i' when v is int => _prefs.setInt(entry.key, v),
        'd' when v is num => _prefs.setDouble(entry.key, v.toDouble()),
        'l' when v is List => _prefs.setStringList(entry.key, [
            for (final s in v)
              if (s is String) s,
          ]),
        _ => null,
      };
      if (write != null) writes.add(write);
    }
    await Future.wait(writes);
    await _followActiveViewer(before);
  }

  Future<void> _followActiveViewer(List<ViewerProfile> before) async {
    final now = getViewerProfiles();
    if (now.any((p) => p.id == _activeViewerId)) return;
    final old = before.where((p) => p.id == _activeViewerId).firstOrNull;
    if (old == null) return;
    final known = {for (final p in before) p.id};
    final name = syncProfileNameKey(old.name);
    final target = now
        .where(
          (p) => !known.contains(p.id) && syncProfileNameKey(p.name) == name,
        )
        .toList();
    if (target.length == 1) await setActiveViewerId(target.single.id);
  }

  Future<void> clearCache() async {
    await _prefs.remove(AppConstants.keyEpgCache);
    await _prefs.remove(AppConstants.keyEpgLastUpdated);
    await _prefs.remove(AppConstants.keyLastFullSyncAt);
    final positionKeys = _prefs
        .getKeys()
        .where(
          (k) =>
              k.startsWith(AppConstants.keyLastPositionPrefix) ||
              k.startsWith(AppConstants.keyLastDurationPrefix) ||
              k.startsWith('${AppConstants.keyLastFullSyncAt}_'),
        )
        .toList();
    for (final key in positionKeys) {
      await _prefs.remove(key);
    }

    final dir = await _ensureCacheDir();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);
  }

  String _vk(String base, {String? viewerId}) {
    final id = viewerId ?? _activeViewerId;
    return id == AppConstants.mainViewerId
        ? base
        : '$base${AppConstants.viewerKeySuffix}$id';
  }

  String _vkp(String base, String playlistId) => _vk('${base}_$playlistId');

  String getActiveViewerId() => _activeViewerId;

  Future<void> setActiveViewerId(String id) async {
    viewerGeneration++;
    _activeViewerId = id;
    await _prefs.setString(AppConstants.keyActiveViewerId, id);
  }

  List<ViewerProfile> getViewerProfiles() {
    final raw = _prefs.getString(AppConstants.keyViewerProfiles);
    if (raw == null || raw.isEmpty) return [ViewerProfile.main()];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final profiles = decoded
          .map((e) => ViewerProfile.fromJson(e as Map<String, dynamic>))
          .toList();
      return profiles.isEmpty ? [ViewerProfile.main()] : profiles;
    } catch (_) {
      return [ViewerProfile.main()];
    }
  }

  Future<void> setViewerProfiles(List<ViewerProfile> profiles) =>
      _prefs.setString(
        AppConstants.keyViewerProfiles,
        jsonEncode(profiles.map((p) => p.toJson()).toList()),
      );

  Map<String, dynamic>? getParentalPin() {
    final raw = _prefs.getString(AppConstants.keyParentalPin);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> setParentalPin(Map<String, dynamic> record) =>
      _prefs.setString(AppConstants.keyParentalPin, jsonEncode(record));

  Future<void> clearParentalPin() => _prefs.remove(AppConstants.keyParentalPin);

  int getPinFailCount() => _prefs.getInt(AppConstants.keyPinFailCount) ?? 0;
  Future<void> setPinFailCount(int count) =>
      _prefs.setInt(AppConstants.keyPinFailCount, count);

  DateTime? getPinLockedUntil() {
    final raw = _prefs.getString(AppConstants.keyPinLockedUntil);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setPinLockedUntil(DateTime? time) => time == null
      ? _prefs.remove(AppConstants.keyPinLockedUntil)
      : _prefs.setString(
          AppConstants.keyPinLockedUntil,
          time.toIso8601String(),
        );

  bool getFavoritesDbReconciled() =>
      _prefs.getBool(AppConstants.keyFavoritesDbReconciled) ?? false;
  Future<void> setFavoritesDbReconciled(bool value) =>
      _prefs.setBool(AppConstants.keyFavoritesDbReconciled, value);

  Set<String> getShownGroups(String playlistId) =>
      (_prefs.getStringList(_vkp(AppConstants.keyShownGroups, playlistId)) ??
              [])
          .toSet();
  Future<void> setShownGroups(String playlistId, Set<String> groups) =>
      _prefs.setStringList(
        _vkp(AppConstants.keyShownGroups, playlistId),
        groups.toList(),
      );

  Set<String> getShownGroupsFor(String viewerId, String playlistId) =>
      (_prefs.getStringList(
                _vk(
                  '${AppConstants.keyShownGroups}_$playlistId',
                  viewerId: viewerId,
                ),
              ) ??
              [])
          .toSet();
  Future<void> setShownGroupsFor(
    String viewerId,
    String playlistId,
    Set<String> groups,
  ) =>
      _prefs.setStringList(
        _vk('${AppConstants.keyShownGroups}_$playlistId', viewerId: viewerId),
        groups.toList(),
      );

  Future<void> deleteViewerData(String viewerId) async {
    if (viewerId == AppConstants.mainViewerId) return;
    final suffix = '${AppConstants.viewerKeySuffix}$viewerId';
    final keys = _prefs.getKeys().where((k) => k.endsWith(suffix)).toList();
    for (final key in keys) {
      await _prefs.remove(key);
    }
  }
}
