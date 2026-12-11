import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'desktop_recorder.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/playlist_profile.dart';
import '../models/sports.dart';
import 'network_files.dart';
import 'network_share.dart';
import 'playback_service.dart';
import 'playlist_user_agent.dart';
import 'sports_channel_matcher.dart';
import 'sports_service.dart';
import 'programme_reminders.dart' show programmeKey;
import '../utils/title_search.dart';

class RecordingService extends ChangeNotifier {
  RecordingService._(
      {bool? platformSupported,
      Future<Directory> Function()? supportDirectory,
      DateTime Function()? now})
      : _platformSupported = platformSupported,
        _desktop = platformSupported == null && Platform.isWindows,
        _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
        _now = now ?? DateTime.now;
  static final instance = RecordingService._();

  @visibleForTesting
  RecordingService.forTesting(Directory directory, {DateTime Function()? now})
      : this._(
            platformSupported: true,
            supportDirectory: () async => directory,
            now: now);
  final bool? _platformSupported;

  final bool _desktop;
  final Future<Directory> Function() _supportDirectory;
  final DateTime Function() _now;

  bool get available => _platformSupported ?? supported;

  bool get _running => _platformSupported ?? downloadsSupported;

  bool get _browse =>
      _platformSupported == null && !_desktop && networkBrowseOnly;

  final networkFolderSet = ValueNotifier<bool>(false);

  static const _channel = MethodChannel('vespertv/recorder');

  static bool get supported => Platform.isAndroid;

  static bool get downloadsSupported =>
      debugDownloadsSupported ?? (Platform.isAndroid || Platform.isWindows);

  static bool get networkBrowseOnly =>
      debugNetworkBrowseOnly ?? Platform.isIOS;

  static bool get networkFolderSupported =>
      downloadsSupported || networkBrowseOnly;

  @visibleForTesting
  static bool? debugNetworkBrowseOnly;

  static bool get serverRecordingsOnly => !downloadsSupported;

  @visibleForTesting
  static bool? debugDownloadsSupported;

  Future<T?> _invoke<T>(String method, [Object? args]) async {
    if (_desktop) {
      return await DesktopRecorder.instance.invoke(method, _args(args)) as T?;
    }
    if (_browse) {
      return await NetworkShare.instance.invoke(method, _args(args)) as T?;
    }
    return _channel.invokeMethod<T>(method, args);
  }

  Future<List<T>?> _invokeList<T>(String method, [Object? args]) async {
    if (_desktop) {
      final r = await DesktopRecorder.instance.invoke(method, _args(args));
      return r is List ? r.cast<T>() : null;
    }
    if (_browse) {
      final r = await NetworkShare.instance.invoke(method, _args(args));
      return r is List ? r.cast<T>() : null;
    }
    return _channel.invokeListMethod<T>(method, args);
  }

  Future<Map<K, V>?> _invokeMap<K, V>(String method, [Object? args]) async {
    if (_desktop) {
      final r = await DesktopRecorder.instance.invoke(method, _args(args));
      return r is Map ? r.cast<K, V>() : null;
    }
    if (_browse) {
      final r = await NetworkShare.instance.invoke(method, _args(args));
      return r is Map ? r.cast<K, V>() : null;
    }
    return _channel.invokeMapMethod<K, V>(method, args);
  }

  static Map<String, Object?> _args(Object? a) =>
      a is Map ? {for (final e in a.entries) '${e.key}': e.value} : const {};

  static const networkScheme = 'smb://';

  final List<RecordingEntry> _items = [];
  AutoTeam? _autoTeam;
  final List<SeriesRule> _series = [];
  RecordingSettings settings = const RecordingSettings();
  bool exactSchedule = true;
  File? _file;
  bool _ready = false;
  Timer? _poll;
  Timer? _programmeTimer;
  bool _disposed = false;
  final Set<String> _preparedProgrammes = {};
  Future<void> Function(RecordingEntry)? _prepareProgramme;
  set prepareProgramme(Future<void> Function(RecordingEntry)? callback) {
    _prepareProgramme = callback;
    _armProgrammeStart();
  }

  Future<void> _saveWrites = Future.value();

  List<RecordingEntry> get items =>
      List.unmodifiable(_items..sort((a, b) => b.startAt.compareTo(a.startAt)));
  AutoTeam? get autoTeam => _autoTeam;

  List<SeriesRule> get series => List.unmodifiable(_series);

  Future<void> init() async {
    if (_ready || !(_running || _browse)) return;
    _ready = true;
    try {
      final dir = await _supportDirectory();
      _file = File('${dir.path}/recordings.json');
      if (await _file!.exists()) {
        final m =
            jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        _items.addAll([
          for (final r in (m['items'] as List? ?? const []))
            RecordingEntry.fromJson(Map<String, dynamic>.from(r as Map)),
        ]);
        if (m['autoTeam'] case final Map a) {
          _autoTeam = AutoTeam.fromJson(Map<String, dynamic>.from(a));
        }
        for (final r in (m['series'] as List? ?? const [])) {
          if (r is Map) {
            _series.add(SeriesRule.fromJson(Map<String, dynamic>.from(r)));
          }
        }
        if (m['settings'] case final Map s) {
          settings = RecordingSettings.fromJson(Map<String, dynamic>.from(s));
        }
      }
    } catch (e) {
      debugPrint('RecordingService: load failed: $e');
    }
    networkFolderSet.value = settings.network != null;

    if (!_running) {
      debugPrint('RecordingService: network folder '
          '${settings.network == null ? 'not set' : 'set'} (browse only)');
      await _sendNetworkFolder();
      notifyListeners();
      return;
    }

    await _sendNetworkFolder();
    await _sendPolicy(force: true);
    await refreshStatus();

    if (_items.any((r) => r.isDownload && r.state == RecState.interrupted)) {
      await _push();
    }
    _armProgrammeStart();

    var ticks = 0;
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {

      if (++ticks % 12 == 0 &&
          _items.any((r) =>
              r.isDownload &&
              (r.state == RecState.recording || r.state == RecState.queued))) {
        unawaited(_sendPolicy(force: true));
      }
      if (_items.any((r) =>
          r.state == RecState.recording ||
          r.state == RecState.queued ||
          (r.state == RecState.scheduled && !r.startAt.isAfter(_now())))) {
        unawaited(refreshStatus());
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _programmeTimer?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  void _armProgrammeStart() {
    _programmeTimer?.cancel();
    final prepare = _prepareProgramme;
    if (_disposed || prepare == null) return;
    final upcoming = _items
        .where((r) =>
            r.programmeKey.isNotEmpty &&
            r.state == RecState.scheduled &&
            !_preparedProgrammes.contains(r.id) &&
            r.startAt.isAfter(_now().subtract(const Duration(seconds: 2))))
        .toList()
      ..sort((a, b) => a.startAt.compareTo(b.startAt));
    if (upcoming.isEmpty) return;
    final entry = upcoming.first;
    final delay =
        entry.startAt.subtract(const Duration(seconds: 2)).difference(_now());
    _programmeTimer = Timer(delay.isNegative ? Duration.zero : delay, () async {
      if (_disposed ||
          !_items.contains(entry) ||
          entry.state != RecState.scheduled) {
        return;
      }
      _preparedProgrammes.add(entry.id);
      try {
        await prepare(entry);
      } catch (e) {
        debugPrint(
            'RecordingService: programme handoff failed: ${e.runtimeType}');
      } finally {
        _armProgrammeStart();
      }
    });
  }

  Future<void> _save() async {
    if (_file == null) return;
    try {
      await _saveChecked();
    } catch (e) {
      debugPrint('RecordingService: save failed: ${e.runtimeType}');
    }
  }

  Future<void> _saveChecked() {
    final f = _file;
    if (f == null) throw StateError('Recording storage unavailable');
    final data = jsonEncode({
      'items': [for (final r in _items) r.toJson()],
      if (_autoTeam != null) 'autoTeam': _autoTeam!.toJson(),
      if (_series.isNotEmpty) 'series': [for (final r in _series) r.toJson()],
      'settings': settings.toJson(),
    });
    _saveWrites = _saveWrites.catchError((Object _) {}).then((_) async {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(data);
      await tmp.rename(f.path);
    });
    return _saveWrites;
  }

  Future<List<RecordingVolume>> volumes() async {
    final network = settings.network;
    final vols = <RecordingVolume>[];
    try {
      final list = await _invokeList<Map>('storage') ?? const [];
      vols.addAll([
        for (final m in list)
          RecordingVolume(
            path: m['path'] as String,
            free: (m['free'] as num).toInt(),
            total: (m['total'] as num).toInt(),
            removable: m['removable'] == true,
          ),
      ]);
    } catch (e) {
      debugPrint('RecordingService: storage failed: $e');
    }
    if (vols.isNotEmpty) _devicePath = vols.first.path;
    if (network != null) {
      vols.add(RecordingVolume(
          path: network.base,
          free: -1,
          total: -1,
          removable: false,
          network: true));
    }
    return vols;
  }

  String? _devicePath;

  Future<RecordingVolume?> _deviceVolume() async {
    final vols = (await volumes()).where((v) => !v.network);
    return vols.where((v) => v.path == settings.folder).firstOrNull ??
        vols.firstOrNull;
  }

  Future<RecordingVolume?> currentVolume() async {
    final vols = await volumes();
    return vols.where((v) => v.path == settings.folder).firstOrNull ??
        vols.where((v) => !v.network).firstOrNull;
  }

  int get usedBytes => _items.fold(0, (s, r) => r.onNetwork ? s : s + r.bytes);

  Future<void> updateSettings(RecordingSettings s) async {

    if (_browse && !_ready) await init();
    final before = settings;
    settings = s;
    networkFolderSet.value = s.network != null;
    await _save();
    if (before.network?.toJson().toString() != s.network?.toJson().toString()) {
      await _sendNetworkFolder();
    }
    if (before.downloadSpeed != s.downloadSpeed) await _sendPolicy(force: true);
    await _push();
    notifyListeners();
  }

  Future<void> _sendNetworkFolder() async {
    if (!_running && !_browse) return;
    try {
      await _invoke('networkFolder', {
        'config': settings.network == null
            ? null
            : jsonEncode(settings.network!.toJson()),
      });
    } catch (e) {
      debugPrint('RecordingService: network folder send failed: '
          '${e.runtimeType}');
    }
  }

  Future<({int? free, int? total, String? error})> testNetworkFolder(
      NetworkFolderConfig config) async {
    try {
      final r = await _invokeMap<String, dynamic>(
          'testNetworkFolder', {'config': jsonEncode(config.toJson())});
      if (r?['ok'] == true) {
        return (
          free: (r!['free'] as num?)?.toInt(),
          total: (r['total'] as num?)?.toInt(),
          error: null
        );
      }
      return (free: null, total: null, error: '${r?['error'] ?? 'failed'}');
    } catch (e) {
      return (free: null, total: null, error: '${e.runtimeType}');
    }
  }

  String statusPathOf(RecordingEntry r) {

    if (!r.onNetwork && !_desktop) return '${r.path}.status';
    final dir = _file?.parent.path ?? '';
    return '$dir/recording_status/${r.id}.status';
  }

  Future<String?> playbackUrl(Channel channel) async {
    if (Channel.isRecordingId(channel.rawId)) {
      if (!channel.url.startsWith(networkScheme)) return null;
      try {
        return await _invoke<String>('playUrl', {'path': channel.url});
      } catch (_) {
        return null;
      }
    }
    final rec = recordingOf(channel);
    return rec == null ? null : teeUrl(rec);
  }

  static String _key(SportsGame g) => SportsChannelPicks.eventKey(g);

  RecordingEntry? entryFor(SportsGame g) {
    final key = _key(g);
    return _items
        .where((r) => r.gameKey == key && r.state != RecState.cancelled)
        .firstOrNull;
  }

  bool isAutoTeam(SportsGame g, SportsTeam t) =>
      _autoTeam != null &&
      _autoTeam!.teamId == t.id &&
      sportsLeagueById(_autoTeam!.leagueId)?.isCfl == g.league.isCfl &&
      _sport(sportsLeagueById(_autoTeam!.leagueId)) == _sport(g.league);

  static String _sport(SportsLeague? l) => l?.espnPath.split('/').first ?? '';

  static String _gameTitle(SportsGame g) =>
      '${g.first.shortName} ${g.joiner} ${g.second.shortName}';

  Future<RecordingEntry> recordGame(SportsGame game, Channel channel,
      {bool auto = false}) async {
    await init();
    final existing = entryFor(game);
    if (existing != null) return existing;
    final vol = await currentVolume();
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final start = game.start.toLocal();
    final title = game.isEventOnly ? game.title : _gameTitle(game);
    final entry = RecordingEntry(
      id: id,
      title: title,
      league: game.league.name,
      gameKey: _key(game),
      leagueId: game.league.id,
      gameStart: start,
      startAt: start.subtract(Duration(minutes: settings.minutesBefore)),
      endAt: _endFor(game),
      channelId: channel.id,
      channelName: channel.name,
      playlistId: channel.playlistId,
      url: channel.url,

      headers: PlaylistUserAgent.ownAgentHeaders(channel),
      path: '${vol?.path ?? ''}/${_fileName(title, start, id)}',
      auto: auto,
      logo: game.first.logoUrl,
      logo2: game.isEventOnly ? null : game.second.logoUrl,
      team1: game.isEventOnly ? game.title : game.first.shortName,
      team2: game.isEventOnly ? '' : game.second.shortName,
      abbr1: game.first.abbreviation,
      abbr2: game.isEventOnly ? '' : game.second.abbreviation,
      color1: game.first.color,
      color2: game.isEventOnly ? null : game.second.color,
      channelLogo: channel.logoUrl,
    );
    _items.add(entry);
    await _save();
    await _push();
    notifyListeners();
    return entry;
  }

  DateTime _endFor(SportsGame g) {
    final end =
        g.end?.toLocal() ?? g.start.toLocal().add(_typicalLength(g.league));
    return end.add(Duration(minutes: settings.minutesAfter));
  }

  static Duration _typicalLength(SportsLeague l) {
    final sport = _sport(l);
    return switch (sport) {
      'soccer' => const Duration(minutes: 115),
      'football' => const Duration(hours: 3, minutes: 15),
      'baseball' => const Duration(hours: 3),
      'basketball' => const Duration(hours: 2, minutes: 30),
      'hockey' => const Duration(hours: 2, minutes: 40),
      'tennis' => const Duration(hours: 3),
      'mma' || 'boxing' || 'wrestling' => const Duration(hours: 4),
      'golf' => const Duration(hours: 5),
      'racing' => const Duration(hours: 2, minutes: 30),
      _ => const Duration(hours: 3),
    };
  }

  static String _fileName(String title, DateTime start, String id,
      {String ext = 'ts'}) {
    final safe = title
        .replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    final d = '${start.year}-${_two(start.month)}-${_two(start.day)}';
    return '${d}_${safe.isEmpty ? 'Recording' : safe}_$id.$ext';
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  RecordingEntry? entryForProgramme(Channel channel, EpgProgram programme) {
    if (_items.isEmpty) return null;
    final key = programmeKey(channel, programme);
    return _items
        .where((r) =>
            r.programmeKey == key &&
            (r.state == RecState.scheduled ||
                r.state == RecState.recording ||
                r.state == RecState.waiting))
        .firstOrNull;
  }

  Future<RecordingEntry> recordProgramme(Channel channel, EpgProgram programme,
      {int maxConnections = 1}) async {
    if (!available) throw UnsupportedError('Recording requires Android');
    await init();
    final existing = entryForProgramme(channel, programme);
    if (existing != null) return existing;
    if (!channel.isLive ||
        channel.transientPlayback ||
        !programme.start.isAfter(_now()) ||
        !programme.stop.isAfter(programme.start) ||
        !['http', 'https'].contains(Uri.tryParse(channel.url)?.scheme)) {
      throw StateError('Invalid upcoming programme');
    }
    final vol = await currentVolume();
    final duplicate = entryForProgramme(channel, programme);
    if (duplicate != null) return duplicate;
    if (programmeConflict(channel, programme, maxConnections) != null) {
      throw StateError('Recording connection conflict');
    }
    if (!_roomOn(vol) || _file == null) {
      throw StateError('Recording storage unavailable');
    }
    final entry = _programmeEntry(channel, programme, vol!);
    _items.add(entry);
    try {

      await _saveChecked();
      await _push(strict: true);
    } catch (_) {
      _items.remove(entry);
      await _save();
      await _push();
      rethrow;
    }
    notifyListeners();
    return entry;
  }

  bool _roomOn(RecordingVolume? vol) =>
      vol != null &&
      !(vol.free >= 0 && vol.free < settings.minFreeBytes + (256 << 20)) &&
      !(!vol.network && usedBytes >= settings.capGb * 1024 * 1024 * 1024);

  RecordingEntry _programmeEntry(
      Channel channel, EpgProgram programme, RecordingVolume vol,
      {String seriesId = '', String episode = ''}) {
    final id =
        '${_now().microsecondsSinceEpoch.toRadixString(36)}_${_items.length}';
    return RecordingEntry(
        id: id,
        title: programme.title,
        league: channel.name,
        gameKey: '',
        leagueId: '',
        gameStart: programme.start.toLocal(),
        startAt: programme.start.toLocal(),
        endAt: programme.stop.toLocal(),
        channelId: channel.id,
        channelName: channel.name,
        playlistId: channel.playlistId,
        url: channel.url,

        headers: PlaylistUserAgent.ownAgentHeaders(channel),
        path:
            '${vol.path}/${_fileName(programme.title, programme.start.toLocal(), id)}',
        program: programme.title,
        channelLogo: channel.logoUrl,
        programmeKey: programmeKey(channel, programme),
        seriesId: seriesId,
        episode: episode);
  }

  RecordingEntry? programmeConflict(
      Channel channel, EpgProgram programme, int maxConnections) {
    final overlaps = _items
        .where((r) =>
            r.playlistId == channel.playlistId &&
            (r.state == RecState.scheduled ||
                r.state == RecState.recording ||
                r.state == RecState.waiting) &&
            r.startAt.isBefore(programme.stop) &&
            r.endAt.isAfter(programme.start))
        .toList();
    final points = [
      programme.start,
      ...overlaps.map((r) => r.startAt).where((t) => t.isAfter(programme.start))
    ];
    for (final at in points) {
      final active =
          overlaps.where((r) => !r.startAt.isAfter(at) && r.endAt.isAfter(at));
      if (active.length >= (maxConnections < 1 ? 1 : maxConnections)) {
        return active.first;
      }
    }
    return null;
  }

  Future<void> cancelProgramme(RecordingEntry entry) async {
    if (entry.programmeKey.isEmpty) {
      throw StateError('Not a programme recording');
    }
    await refreshStatus();
    if (entry.state == RecState.recording) {
      await stop(entry);
      return;
    }
    _items.remove(entry);
    final skipped = _skipInSeries(entry);
    try {
      await _saveChecked();
      await _push(strict: true);
    } catch (_) {
      _items.add(entry);
      skipped?.skipped.remove(entry.programmeKey);
      await _save();
      await _push();
      rethrow;
    }

    await _invoke<void>('stop', {'id': entry.id});
    notifyListeners();
  }

  Future<RecordingEntry> recordChannel(Channel channel,
      {String program = '', DateTime? until, bool untilStopped = false}) async {
    await init();
    final running = recordingOf(channel);
    if (running != null) return running;
    final vol = await currentVolume();
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final now = DateTime.now();
    final end = untilStopped
        ? now.add(const Duration(hours: 4))
        : (until != null && until.isAfter(now))
            ? until.add(const Duration(minutes: 5))
            : now.add(const Duration(hours: 2));
    final title = program.isEmpty ? channel.name : program;
    final entry = RecordingEntry(
      id: id,
      title: title,
      league: channel.name,
      gameKey: '',
      leagueId: '',
      gameStart: now,
      startAt: now,
      endAt: end,
      channelId: channel.id,
      channelName: channel.name,
      playlistId: channel.playlistId,
      url: channel.url,

      headers: PlaylistUserAgent.ownAgentHeaders(channel),
      path: '${vol?.path ?? ''}/${_fileName(title, now, id)}',
      program: program,
      channelLogo: channel.logoUrl,
    );
    _items.add(entry);
    await _save();
    await _push();
    notifyListeners();
    return entry;
  }

  Future<RecordingEntry> handOver(Channel channel, PlaybackService playback,
      Future<RecordingEntry> Function() start) async {
    final playing = playback.currentChannel?.id == channel.id;
    if (playing) await playback.stop();
    final entry = await start();
    if (playing) {
      await waitStarted(entry);
      await refreshStatus();
      await playback.play(channel);
    }
    return entry;
  }

  Future<bool> waitStarted(RecordingEntry r,
      {Duration timeout = const Duration(seconds: 12)}) async {
    final until = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(until)) {
      try {
        final list = await _invokeList<Map>('active') ?? const [];
        final mine = list.where((m) => m['id'] == r.id).firstOrNull;
        if (mine != null && ((mine['bytes'] as num?) ?? 0) > 0) return true;
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    return false;
  }

  Future<bool> hasRoom() async {
    await init();
    final vol = await currentVolume();
    if (vol?.network == true) return true;
    if (usedBytes >= settings.capGb * 1024 * 1024 * 1024) return false;
    return vol == null || vol.free >= settings.minFreeBytes + (256 << 20);
  }

  Future<void> stop(RecordingEntry r) async {
    if (r.state == RecState.recording ||
        r.state == RecState.queued ||
        (r.isDownload && r.state == RecState.interrupted)) {
      try {
        await _invoke('stop', {'id': r.id});
      } catch (_) {}
      r.state = RecState.stopped;
    } else if (r.state == RecState.scheduled || r.state == RecState.waiting) {

      if (r.auto) {
        r.state = RecState.cancelled;
      } else {
        _items.remove(r);
        _skipInSeries(r);
      }
    }
    await _save();
    await _push();
    notifyListeners();
  }

  Future<void> delete(RecordingEntry r) async {
    if (r.state == RecState.recording || r.state == RecState.queued) {
      await stop(r);
    }
    if (r.onNetwork) {
      for (final p in [r.path, networkDetailsPath(r.path)]) {
        try {
          await _invoke<bool>('deleteFile', {'path': p});
        } catch (_) {}
      }
    }
    for (final p in [if (!r.onNetwork) r.path, statusPathOf(r)]) {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    if (r.auto) {

      r.state = RecState.cancelled;
      r.bytes = 0;
    } else {
      _items.remove(r);
    }
    await _save();
    await _push();
    notifyListeners();
  }

  static String? _userAgentOf(RecordingEntry r) {
    final own = PlaylistUserAgent.agentIn(r.headers);
    if (own != null && own.isNotEmpty) return own;
    return PlaylistUserAgent.instance.forPlaylist(r.playlistId);
  }

  Future<bool> _push({bool strict = false}) async {
    if (!_running) return true;
    final now = _now();
    final cap = settings.capGb * 1024 * 1024 * 1024;
    final room = cap - usedBytes;
    if (_devicePath == null && _items.any((r) => r.onNetwork)) {
      await volumes();
    }
    final device = _devicePath;
    final due = [
      for (final r in _items)
        if (r.isDownload

            ? const {
                  RecState.scheduled,
                  RecState.queued,
                  RecState.recording,
                  RecState.interrupted
                }.contains(r.state) &&
                r.url.isNotEmpty
            : r.state == RecState.scheduled &&
                r.endAt.isAfter(now) &&
                r.url.isNotEmpty)
          {
            'id': r.id,
            'url': r.url,
            'path': r.path,
            'statusPath': statusPathOf(r),
            'title': r.isDownload && r.league.isNotEmpty
                ? '${r.league} · ${r.title}'
                : r.title,
            'startAt': r.startAt.millisecondsSinceEpoch,

            'endAt': r.isDownload ? 0 : r.endAt.millisecondsSinceEpoch,
            'account': r.playlistId,

            if (_userAgentOf(r) case final agent?) 'userAgent': agent,
            'minFreeBytes': settings.minFreeBytes,

            if (!r.onNetwork)
              'maxBytes': room + r.bytes > 0 ? room + r.bytes : 1,
            if (r.onNetwork && !r.isDownload && device != null)
              'fallbackPath': '$device/${r.path.split('/').last}',
            if (r.isDownload) ...{
              'kind': 'download',
              'headers': PlaylistUserAgent.withAgent(r.headers,
                  PlaylistUserAgent.instance.forPlaylist(r.playlistId)),
              'maxConnections': r.maxConnections,
              'durationSec': r.durationSec,
            },
            if (r.onNetwork) 'details': jsonEncode(detailsOf(r)),
          },
    ];
    debugPrint('RecordingService: ${due.length} recording(s) sent to the '
        'scheduler');
    try {
      exactSchedule = await _invoke<bool>('schedule', {'items': jsonEncode(due)}) ??
          true;
      _armProgrammeStart();
      return exactSchedule;
    } catch (e) {
      debugPrint('RecordingService: schedule failed: $e');
      if (strict) rethrow;
      return true;
    }
  }

  Future<void> refreshStatus() async {
    if (!_running) return;
    Set<String> running = const {};
    try {
      final list = await _invokeList<Map>('active') ?? const [];
      running = {for (final m in list) m['id'] as String};
    } catch (_) {}
    var changed = false;
    final now = _now();
    for (final r in _items) {
      if (r.state == RecState.cancelled) continue;
      final before = (r.state, r.bytes, r.note, r.path);
      try {
        final f = File(statusPathOf(r));
        final m = await f.exists()
            ? jsonDecode(await f.readAsString()) as Map<String, dynamic>
            : null;

        final stale = m != null &&
            r.state == RecState.scheduled &&
            ((m['updatedAt'] as num?)?.toInt() ?? 0) <
                r.startAt.millisecondsSinceEpoch;
        if (m != null && !stale) {
          r.bytes = (m['bytes'] as num?)?.toInt() ?? r.bytes;
          r.totalBytes = (m['total'] as num?)?.toInt() ?? r.totalBytes;
          r.note = m['note'] as String? ?? '';
          r.error = m['error'] as String? ?? '';
          if (m['path'] case final String p when p.isNotEmpty) r.path = p;
          final s = RecState.fromNative(m['state'] as String? ?? '');

          r.state = (s == RecState.recording || s == RecState.queued) &&
                  !running.contains(r.id)
              ? RecState.interrupted
              : s;
        } else if (stale) {

        } else if (running.contains(r.id)) {
          r.state = RecState.recording;
        } else if (r.state == RecState.scheduled && r.endAt.isBefore(now)) {

          r.state = RecState.missed;
        }
      } catch (_) {}
      if (before != (r.state, r.bytes, r.note, r.path)) changed = true;
    }
    if (changed) {
      await _save();
      notifyListeners();
    }
    unawaited(_saveMissingDetails());
  }

  static Map<String, dynamic> detailsOf(RecordingEntry r) => {
        'v': 1,
        'kind': r.isDownload
            ? 'download'
            : r.isChannel
                ? 'channel'
                : 'game',
        'title': r.isChannel && r.program.isNotEmpty ? r.program : r.title,
        if (r.league.isNotEmpty) 'group': r.league,
        if (r.isChannel && r.channelName.isNotEmpty) 'group': r.channelName,
        if (r.poster != null) 'poster': r.poster,
        if (!r.isDownload && (r.logo ?? r.channelLogo) != null)
          'logo': r.logo ?? r.channelLogo,
        if (r.durationSec > 0) 'durationSec': r.durationSec,
        'date': r.gameStart.millisecondsSinceEpoch,
      };

  bool _savingDetails = false;

  Future<void> _saveMissingDetails() async {
    if (_savingDetails || !_running) return;
    _savingDetails = true;
    var changed = false;
    try {
      for (final r in [..._items]) {
        final finished = r.isDownload
            ? r.complete
            : (r.state == RecState.done || r.state == RecState.stopped) &&
                r.bytes > 0;
        if (!r.onNetwork || r.detailsSaved || !finished) continue;
        final ok = await _invoke<bool>('networkWriteText', {
              'path': networkDetailsPath(r.path),
              'text': jsonEncode(detailsOf(r)),
            }) ??
            false;

        if (!ok) break;
        r.detailsSaved = true;
        changed = true;
      }
    } catch (e) {
      debugPrint('RecordingService: details not saved: ${e.runtimeType}');
    } finally {
      _savingDetails = false;
    }
    if (changed) await _save();
  }

  Future<({List<NetworkFile> files, String? error})> networkFiles() async {
    if (!(_running || _browse) || settings.network == null) {
      return (files: const <NetworkFile>[], error: null);
    }
    try {
      final r = await _invokeMap<String, dynamic>('networkList')
          .timeout(const Duration(seconds: 60));
      if (r?['error'] case final String e) {
        return (files: const <NetworkFile>[], error: e);
      }
      final list = jsonDecode('${r?['files'] ?? '[]'}') as List;
      return (
        files: [
          for (final m in list)
            if (m is Map) NetworkFile.fromJson(m),
        ].whereType<NetworkFile>().toList(),
        error: null
      );
    } catch (e) {
      return (files: const <NetworkFile>[], error: '${e.runtimeType}');
    }
  }

  Future<bool> deleteNetworkFile(NetworkFile file) async {
    var ok = false;
    try {
      ok = await _invoke<bool>('deleteFile', {'path': file.path}) ?? false;
    } catch (_) {}
    if (ok) {
      try {
        await _invoke<bool>(
            'deleteFile', {'path': networkDetailsPath(file.path)});
      } catch (_) {}
    }
    debugPrint('RecordingService: network file '
        '${ok ? 'deleted' : 'not deleted'}');
    return ok;
  }

  List<NetworkFile> networkFilesToOffer(List<NetworkFile> all) =>
      networkFilesToShow(all, ownPaths: {
        for (final r in _items)
          if (r.onNetwork && r.state != RecState.cancelled) r.path
      }, copiedFrom: {
        for (final r in _items)
          if (r.isDownload &&
              r.url.startsWith(networkScheme) &&
              r.state != RecState.cancelled)
            r.url
      });

  Future<RecordingEntry?> copyToDevice(NetworkFile file) async {
    final added = await download([
      DownloadItem(
        sourceId: 'net:${file.path}',
        title: file.title,
        group: file.group,
        url: file.path,
        poster: file.poster,
        durationSec: file.durationSec,
        totalBytes: file.size,
        fileExtension: file.extension,
      ),
    ], toDevice: true);
    return added.firstOrNull;
  }

  RecordingEntry? conflictFor(Channel channel, List<PlaylistProfile> profiles) {
    if (!supported) return null;
    final profile =
        profiles.where((p) => p.id == channel.playlistId).firstOrNull;
    final limit = profile?.maxConnections ?? 1;

    final mine = _items.where((r) =>
        !r.isDownload &&
        r.state == RecState.recording &&
        r.playlistId == channel.playlistId);
    if (mine.any((r) => r.channelId == channel.id)) return null;
    final others = mine.toList();
    return others.length >= limit ? others.firstOrNull : null;
  }

  RecordingEntry? recordingOf(Channel channel) => _items
      .where((r) =>
          !r.isDownload &&
          r.state == RecState.recording &&
          r.channelId == channel.id)
      .firstOrNull;

  Future<String?> teeUrl(RecordingEntry r) async {
    try {
      final port = await _invoke<int>('teePort');
      return port == null ? null : 'http://127.0.0.1:$port/rec/${r.id}.ts';
    } catch (_) {
      return null;
    }
  }

  Channel channelFor(RecordingEntry r) => Channel(
        id: '${Channel.recordingPrefix}${r.id}',
        rawId: '${Channel.recordingPrefix}${r.id}',
        playlistId: '',
        name: r.isDownload && r.league.isNotEmpty
            ? '${r.league} · ${r.title}'
            : r.title,
        group: r.league,
        url: r.path,
        logoUrl: r.isDownload ? r.poster : r.logo,
      );

  RecordingEntry? downloadFor(String sourceId) => _items
      .where((r) =>
          r.isDownload &&
          r.channelId == sourceId &&
          r.state != RecState.cancelled)
      .firstOrNull;

  static DateTime nextStart(int at, DateTime now) {
    final today = DateTime(now.year, now.month, now.day, at ~/ 60, at % 60);
    return today.isAfter(now) ? today : today.add(const Duration(days: 1));
  }

  Future<List<RecordingEntry>> download(List<DownloadItem> items,
      {DateTime? at, bool toDevice = false}) async {
    if (!_running) throw UnsupportedError('Downloads require Android');
    await init();
    final vol = toDevice ? await _deviceVolume() : await currentVolume();
    final start = at ?? _now();
    final added = <RecordingEntry>[];
    var n = 0;
    for (final item in items) {
      final existing = downloadFor(item.sourceId);
      if (existing != null) {
        added.add(existing);
        continue;
      }

      final when = start.add(Duration(milliseconds: n++));
      final id =
          'dl${_now().microsecondsSinceEpoch.toRadixString(36)}_${_items.length}';
      final name =
          item.group.isEmpty ? item.title : '${item.group} ${item.title}';
      final entry = RecordingEntry(
        id: id,
        title: item.title,
        league: item.group,
        gameKey: '',
        leagueId: '',
        gameStart: when,
        startAt: when,

        endAt: when.add(const Duration(days: 14)),
        channelId: item.sourceId,
        channelName: '',
        playlistId: item.playlistId,
        url: item.url,
        path:
            '${vol?.path ?? ''}/${_fileName(name, when, id, ext: item.extension)}',
        kind: 'download',
        poster: item.poster,
        durationSec: item.durationSec,
        totalBytes: item.totalBytes,
        headers: item.headers,
        maxConnections: item.maxConnections,
      );
      _items.add(entry);
      added.add(entry);
    }
    await _save();
    await _push();
    notifyListeners();
    return added;
  }

  Future<void> resumeDownload(RecordingEntry r, {DateTime? at}) async {
    if (!r.isDownload) return;
    r
      ..state = RecState.scheduled
      ..note = ''
      ..error = ''
      ..startAt = at ?? _now()
      ..endAt = (at ?? _now()).add(const Duration(days: 14));
    await _save();
    await _push();
    notifyListeners();
  }

  String? _mainAccount;
  bool _mainPlaying = false;
  List<String> _multiview = const [];
  String _sentPolicy = '';

  void playerChanged({required bool playing, String? account}) {
    _mainPlaying = playing;
    _mainAccount = playing ? account : null;
    unawaited(_sendPolicy());
  }

  void multiviewChanged(List<String> accounts) {
    _multiview = accounts;
    unawaited(_sendPolicy());
  }

  Map<String, int> get streamsInUse => _streams;

  Map<String, int> get _streams {
    final m = <String, int>{};
    if (_mainPlaying) {
      m.update(_mainAccount ?? '', (v) => v + 1, ifAbsent: () => 1);
    }
    for (final a in _multiview) {
      m.update(a, (v) => v + 1, ifAbsent: () => 1);
    }
    return m;
  }

  Future<void> _sendPolicy({bool force = false}) async {
    if (!_running) return;
    final streams = _streams;
    final key = '${settings.downloadSpeed}|$streams';
    if (!force && key == _sentPolicy) return;
    _sentPolicy = key;
    try {
      await _invoke(
          'policy', {'speed': settings.downloadSpeed, 'streams': streams});
    } catch (_) {}
  }

  Future<void> yieldConnection(Channel channel) async {
    if (!_running || channel.playlistId.isEmpty) return;
    final download = _items
        .where((r) =>
            r.isDownload &&
            r.state == RecState.recording &&
            r.playlistId == channel.playlistId)
        .firstOrNull;
    if (download == null) return;
    final limit = download.maxConnections > 0 ? download.maxConnections : 1;
    final used = 1 +
        _multiview.where((a) => a == channel.playlistId).length +
        _items
            .where((r) =>
                !r.isDownload &&
                r.state == RecState.recording &&
                r.playlistId == channel.playlistId)
            .length;
    if (used < limit) return;
    _mainPlaying = true;
    _mainAccount = channel.playlistId;
    await _sendPolicy();
    try {
      await _invoke('yield',
          {'account': channel.playlistId}).timeout(const Duration(seconds: 6));
    } catch (_) {}

    await Future<void>.delayed(const Duration(milliseconds: 800));
  }

  static const seriesHorizon = Duration(days: 8);
  static const seriesMaxScheduled = 20;

  SeriesRule? seriesFor(Channel channel, String title) {
    final key = seriesTitleKey(title);
    if (key.isEmpty) return null;
    return _series
        .where((r) => r.channelId == channel.id && r.match == key)
        .firstOrNull;
  }

  int scheduledCount(SeriesRule rule) => _items
      .where((r) =>
          r.seriesId == rule.id &&
          (r.state == RecState.scheduled || r.state == RecState.waiting))
      .length;

  RecordingEntry? nextOf(SeriesRule rule) => (_items
          .where((r) =>
              r.seriesId == rule.id &&
              (r.state == RecState.scheduled || r.state == RecState.waiting))
          .toList()
        ..sort((a, b) => a.startAt.compareTo(b.startAt)))
      .firstOrNull;

  SeriesRule? _skipInSeries(RecordingEntry r) {
    if (r.seriesId.isEmpty || r.programmeKey.isEmpty) return null;
    final rule = _series.where((s) => s.id == r.seriesId).firstOrNull;
    rule?.skipped.add(r.programmeKey);
    return rule;
  }

  Future<({SeriesRule rule, int added, int conflicts})> addSeries(
      Channel channel, EpgProgram programme, List<EpgProgram> upcoming,
      {bool skipRepeats = false, int maxConnections = 1}) async {
    if (!available) throw UnsupportedError('Recording requires Android');
    await init();
    final existing = seriesFor(channel, programme.title);
    if (existing != null) return (rule: existing, added: 0, conflicts: 0);
    if (!channel.isLive ||
        channel.transientPlayback ||
        seriesTitleKey(programme.title).isEmpty ||
        !['http', 'https'].contains(Uri.tryParse(channel.url)?.scheme)) {
      throw StateError('Not a live channel programme');
    }
    final vol = await currentVolume();
    if (!_roomOn(vol) || _file == null) {
      throw StateError('Recording storage unavailable');
    }
    final rule = SeriesRule(
        id: 's${_now().microsecondsSinceEpoch.toRadixString(36)}',
        title: programme.title.trim(),
        channelId: channel.id,
        channelName: channel.name,
        playlistId: channel.playlistId,
        channelLogo: channel.logoUrl,
        skipRepeats: skipRepeats,
        created: _now());
    _series.add(rule);
    final before = List.of(_items);
    final plan = _planSeries(
        rule, channel, [programme, ...upcoming], maxConnections, vol);
    try {
      await _saveChecked();
      await _push(strict: true);
    } catch (_) {
      _series.remove(rule);
      _items
        ..clear()
        ..addAll(before);
      await _save();
      await _push();
      rethrow;
    }
    debugPrint('SeriesRec: "${rule.title}" on ${channel.name}: '
        '${plan.added} scheduled, ${plan.conflicts} without a free connection');
    notifyListeners();
    return (rule: rule, added: plan.added, conflicts: plan.conflicts);
  }

  Future<void> stopSeries(SeriesRule rule) async {
    await init();
    _series.remove(rule);
    _items.removeWhere((r) =>
        r.seriesId == rule.id &&
        (r.state == RecState.scheduled || r.state == RecState.waiting));
    await _save();
    await _push();
    notifyListeners();
  }

  bool _seriesRefreshing = false;

  Future<void> refreshSeries({
    required Map<String, Channel> channels,
    required Future<List<EpgProgram>> Function(Channel channel) programmes,
    int Function(String playlistId)? maxConnections,
  }) async {
    if (!available || _seriesRefreshing) return;
    await init();
    if (_series.isEmpty) return;
    _seriesRefreshing = true;
    try {
      final vol = await currentVolume();
      var changed = false, added = 0, conflicts = 0, waiting = 0;
      for (final rule in List.of(_series)) {
        final channel = channels[rule.channelId];
        if (channel == null) {
          waiting++;
          continue;
        }
        final list = await programmes(channel);
        if (!_series.contains(rule)) continue;
        final plan = _planSeries(rule, channel, list,
            maxConnections?.call(channel.playlistId) ?? 1, vol);
        changed |= plan.changed;
        added += plan.added;
        conflicts += plan.conflicts;
      }
      if (changed) {
        await _save();
        await _push();
        notifyListeners();
      }
      debugPrint('SeriesRec: ${_series.length} series, $added added, '
          '$conflicts without a free connection, '
          '$waiting channel(s) not loaded');
    } catch (e) {
      debugPrint('SeriesRec: refresh failed: $e');
    } finally {
      _seriesRefreshing = false;
    }
  }

  ({bool changed, int added, int conflicts}) _planSeries(
      SeriesRule rule,
      Channel channel,
      List<EpgProgram> programmes,
      int maxConnections,
      RecordingVolume? vol) {
    final now = _now();
    var changed = false;

    final list = {
      for (final p in programmes) p.start.millisecondsSinceEpoch: p
    }.values.toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    final before = rule.skipped.length;
    rule.skipped.removeWhere((k) {
      final at = int.tryParse(k.substring(k.lastIndexOf('|') + 1));
      return at == null ||
          at < now.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
    });
    changed |= rule.skipped.length != before;
    final mine = _items.where((r) => r.seriesId == rule.id).toList();
    for (final r in mine) {

      if ((r.state == RecState.failed || r.state == RecState.missed) &&
          r.episode.isNotEmpty &&
          rule.episodes.remove(r.episode)) {
        changed = true;
      }
      if (r.state != RecState.scheduled ||
          !r.startAt.isAfter(now.add(const Duration(minutes: 2)))) {
        continue;
      }
      if (channel.url.isNotEmpty && r.url != channel.url) {
        r.url = channel.url;
        changed = true;
      }
      final same = list
          .where((p) => programmeKey(channel, p) == r.programmeKey)
          .firstOrNull;
      if (same != null && rule.matches(same.title)) {
        final stop = same.stop.toLocal();
        if (stop != r.endAt && stop.isAfter(r.startAt)) {
          r.endAt = stop;
          changed = true;
        }
      } else if (list.any(
          (p) => p.start.isBefore(r.endAt) && p.stop.isAfter(r.startAt))) {

        _items.remove(r);
        if (r.episode.isNotEmpty) rule.episodes.remove(r.episode);
        changed = true;
      }
    }
    if (!_roomOn(vol)) {
      return (changed: changed, added: 0, conflicts: 0);
    }
    var scheduled = scheduledCount(rule);
    var added = 0, conflicts = 0;
    final horizon = now.add(seriesHorizon);
    for (final p in list) {
      if (scheduled >= seriesMaxScheduled || p.start.isAfter(horizon)) break;
      if (!p.start.isAfter(now.add(const Duration(seconds: 30))) ||
          !p.stop.isAfter(p.start) ||
          !rule.matches(p.title)) {
        continue;
      }
      final key = programmeKey(channel, p);
      if (rule.skipped.contains(key) ||
          entryForProgramme(channel, p) != null) {
        continue;
      }
      final episode = seriesEpisodeKey(p.description);
      if (rule.skipRepeats &&
          episode.isNotEmpty &&
          rule.episodes.contains(episode)) {
        continue;
      }
      if (programmeConflict(channel, p, maxConnections) != null) {
        conflicts++;
        continue;
      }
      _items.add(_programmeEntry(channel, p, vol!,
          seriesId: rule.id, episode: episode));
      if (episode.isNotEmpty) rule.episodes.add(episode);
      scheduled++;
      added++;
      changed = true;
    }
    return (changed: changed, added: added, conflicts: conflicts);
  }

  Future<void> setAutoTeam(SportsLeague league, SportsTeam team) async {
    await init();
    _autoTeam = AutoTeam(
        leagueId: league.id, teamId: team.id, teamName: team.shortName);
    await _save();
    notifyListeners();
  }

  Future<void> clearAutoTeam() async {
    _autoTeam = null;

    _items.removeWhere((r) =>
        r.auto &&
        (r.state == RecState.scheduled ||
            r.state == RecState.waiting ||
            r.state == RecState.cancelled));
    await _save();
    await _push();
    notifyListeners();
  }

  bool _refreshing = false;

  Future<void> refreshAutoTeam({
    required List<SportsLeague> viewerLeagues,
    required SportsChannelMatcher matcher,
    required SportsChannelPicks picks,
    required List<Channel> channels,
    List<Channel> hiddenChannels = const [],
  }) async {
    final team = _autoTeam;
    if (team == null || _refreshing || !supported) return;
    _refreshing = true;
    try {
      await init();
      final home = sportsLeagueById(team.leagueId);
      if (home == null) return;
      final leagues = <SportsLeague>{
        home,
        for (final l in viewerLeagues)
          if (_sport(l) == _sport(home) &&
              l.isCfl == home.isCfl &&
              l.sportsDbId == null &&
              home.sportsDbId == null)
            l,
      };
      final games = <String, SportsGame>{};
      for (final l in leagues) {
        final s = await SportsService.instance.teamSchedule(l, team.teamId);
        for (final g in s?.upcoming() ?? const <SportsGame>[]) {
          games[_key(g)] = g;
        }
      }
      if (games.isEmpty) return;

      await matcher.prepare(channels, hidden: hiddenChannels);
      final matches = await matcher.matchDay(games.values.toList(), picks);
      var changed = false;
      for (final g in games.values) {
        final best = matches[_key(g)]?.firstOrNull?.channel;
        final existing = _items.where((r) => r.gameKey == _key(g)).firstOrNull;
        if (existing == null) {
          if (best != null) {
            await recordGame(g, best, auto: true);
          } else {
            final start = g.start.toLocal();
            final title = _gameTitle(g);
            final vol = await currentVolume();
            final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
            _items.add(RecordingEntry(
              id: id,
              title: title,
              league: g.league.name,
              gameKey: _key(g),
              leagueId: g.league.id,
              gameStart: start,
              startAt:
                  start.subtract(Duration(minutes: settings.minutesBefore)),
              endAt: _endFor(g),
              channelId: '',
              channelName: '',
              playlistId: '',
              url: '',
              path: '${vol?.path ?? ''}/${_fileName(title, start, id)}',
              auto: true,
              state: RecState.waiting,
              logo: g.first.logoUrl,
              logo2: g.second.logoUrl,
              team1: g.first.shortName,
              team2: g.second.shortName,
              abbr1: g.first.abbreviation,
              abbr2: g.second.abbreviation,
              color1: g.first.color,
              color2: g.second.color,
            ));
            changed = true;
          }
        } else if (existing.state == RecState.waiting && best != null) {
          existing
            ..channelId = best.id
            ..channelName = best.name
            ..playlistId = best.playlistId
            ..url = best.url
            ..state = RecState.scheduled;
          changed = true;
        } else if ((existing.state == RecState.scheduled ||
                existing.state == RecState.waiting) &&
            existing.gameStart != g.start.toLocal()) {

          existing
            ..gameStart = g.start.toLocal()
            ..startAt = g.start
                .toLocal()
                .subtract(Duration(minutes: settings.minutesBefore))
            ..endAt = _endFor(g);
          changed = true;
        }
      }
      if (changed) {
        await _save();
        await _push();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('RecordingService: auto team refresh failed: $e');
    } finally {
      _refreshing = false;
    }
  }

  Future<void> askNotifications() async {
    try {
      await _invoke('askNotifications');
    } catch (_) {}
  }
}

enum RecState {

  waiting,
  scheduled,

  recording,

  queued,
  done,
  stopped,
  failed,
  interrupted,
  missed,

  cancelled;

  static RecState fromNative(String s) => switch (s) {
        'recording' || 'downloading' => recording,
        'queued' || 'paused' => queued,
        'done' => done,
        'stopped' => stopped,
        'interrupted' => interrupted,
        _ => failed,
      };

  static RecState parse(String? s) =>
      RecState.values.where((v) => v.name == s).firstOrNull ?? scheduled;

  bool get finished =>
      this == done || this == stopped || this == failed || this == interrupted;
}

class RecordingEntry {
  RecordingEntry({
    required this.id,
    required this.title,
    required this.league,
    required this.gameKey,
    required this.leagueId,
    required this.gameStart,
    required this.startAt,
    required this.endAt,
    required this.channelId,
    required this.channelName,
    required this.playlistId,
    required this.url,
    required this.path,
    this.auto = false,
    this.state = RecState.scheduled,
    this.bytes = 0,
    this.error = '',
    this.logo,
    this.logo2,
    this.team1 = '',
    this.team2 = '',
    this.abbr1 = '',
    this.abbr2 = '',
    this.color1,
    this.color2,
    this.program = '',
    this.channelLogo,
    this.programmeKey = '',
    this.kind = '',
    this.poster,
    this.durationSec = 0,
    this.totalBytes = 0,
    this.headers = const {},
    this.maxConnections = 0,
    this.note = '',
    this.detailsSaved = false,
    this.seriesId = '',
    this.episode = '',
  });

  final String id;
  final String title;
  final String league;
  final String gameKey;
  final String leagueId;
  DateTime gameStart;
  DateTime startAt;
  DateTime endAt;
  String channelId;
  String channelName;
  String playlistId;

  String url;

  String path;
  final bool auto;
  RecState state;
  int bytes;
  String error;
  final String? logo;
  final String? logo2;

  final String team1;
  final String team2;
  final String abbr1;
  final String abbr2;
  final String? color1;
  final String? color2;

  final String program;
  final String? channelLogo;
  final String programmeKey;

  final String seriesId;
  final String episode;

  final String kind;

  final String? poster;
  final int durationSec;
  int totalBytes;
  final Map<String, String> headers;
  final int maxConnections;

  String note;

  bool detailsSaved;

  bool get isDownload => kind == 'download';

  bool get isChannel => gameKey.isEmpty && !isDownload;

  bool get onNetwork => path.startsWith(RecordingService.networkScheme);

  bool get playable => bytes > 0 && state != RecState.cancelled;

  bool get complete =>
      state == RecState.done && (totalBytes == 0 || bytes >= totalBytes);

  double? get progress =>
      totalBytes > 0 ? (bytes / totalBytes).clamp(0.0, 1.0) : null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'league': league,
        'gameKey': gameKey,
        'leagueId': leagueId,
        'gameStart': gameStart.millisecondsSinceEpoch,
        'startAt': startAt.millisecondsSinceEpoch,
        'endAt': endAt.millisecondsSinceEpoch,
        'channelId': channelId,
        'channelName': channelName,
        'playlistId': playlistId,
        'url': url,
        'path': path,
        'auto': auto,
        'state': state.name,
        'bytes': bytes,
        'error': error,
        if (logo != null) 'logo': logo,
        if (logo2 != null) 'logo2': logo2,
        'team1': team1,
        'team2': team2,
        'abbr1': abbr1,
        'abbr2': abbr2,
        if (color1 != null) 'color1': color1,
        if (color2 != null) 'color2': color2,
        'program': program,
        if (channelLogo != null) 'channelLogo': channelLogo,
        if (programmeKey.isNotEmpty) 'programmeKey': programmeKey,
        if (kind.isNotEmpty) 'kind': kind,
        if (poster != null) 'poster': poster,
        if (durationSec > 0) 'durationSec': durationSec,
        if (totalBytes > 0) 'totalBytes': totalBytes,
        if (headers.isNotEmpty) 'headers': headers,
        if (maxConnections > 0) 'maxConnections': maxConnections,
        if (note.isNotEmpty) 'note': note,
        if (detailsSaved) 'detailsSaved': true,
        if (seriesId.isNotEmpty) 'seriesId': seriesId,
        if (episode.isNotEmpty) 'episode': episode,
      };

  factory RecordingEntry.fromJson(Map<String, dynamic> m) {
    DateTime t(String k) =>
        DateTime.fromMillisecondsSinceEpoch((m[k] as num?)?.toInt() ?? 0);
    return RecordingEntry(
      id: m['id'] as String,
      title: m['title'] as String? ?? '',
      league: m['league'] as String? ?? '',
      gameKey: m['gameKey'] as String? ?? '',
      leagueId: m['leagueId'] as String? ?? '',
      gameStart: t('gameStart'),
      startAt: t('startAt'),
      endAt: t('endAt'),
      channelId: m['channelId'] as String? ?? '',
      channelName: m['channelName'] as String? ?? '',
      playlistId: m['playlistId'] as String? ?? '',
      url: m['url'] as String? ?? '',
      path: m['path'] as String? ?? '',
      auto: m['auto'] == true,
      state: RecState.parse(m['state'] as String?),
      bytes: (m['bytes'] as num?)?.toInt() ?? 0,
      error: m['error'] as String? ?? '',
      logo: m['logo'] as String?,
      logo2: m['logo2'] as String?,
      team1: m['team1'] as String? ?? '',
      team2: m['team2'] as String? ?? '',
      abbr1: m['abbr1'] as String? ?? '',
      abbr2: m['abbr2'] as String? ?? '',
      color1: m['color1'] as String?,
      color2: m['color2'] as String?,
      program: m['program'] as String? ?? '',
      channelLogo: m['channelLogo'] as String?,
      programmeKey: m['programmeKey'] as String? ?? '',
      kind: m['kind'] as String? ?? '',
      poster: m['poster'] as String?,
      durationSec: (m['durationSec'] as num?)?.toInt() ?? 0,
      totalBytes: (m['totalBytes'] as num?)?.toInt() ?? 0,
      headers: {
        if (m['headers'] case final Map h)
          for (final e in h.entries) '${e.key}': '${e.value}',
      },
      maxConnections: (m['maxConnections'] as num?)?.toInt() ?? 0,
      note: m['note'] as String? ?? '',
      detailsSaved: m['detailsSaved'] == true,
      seriesId: m['seriesId'] as String? ?? '',
      episode: m['episode'] as String? ?? '',
    );
  }
}

class DownloadItem {
  const DownloadItem({
    required this.sourceId,
    required this.title,
    required this.url,
    this.group = '',
    this.headers = const {},
    this.playlistId = '',
    this.maxConnections = 0,
    this.poster,
    this.durationSec = 0,
    this.totalBytes = 0,
    this.fileExtension,
  });

  final String sourceId;
  final String title;

  final String group;
  final String url;
  final Map<String, String> headers;

  final String playlistId;
  final int maxConnections;
  final String? poster;
  final int durationSec;
  final int totalBytes;

  final String? fileExtension;

  String get extension {
    if (fileExtension case final String e when e.isNotEmpty) return e;
    final path = Uri.tryParse(url)?.path ?? '';
    final m = RegExp(r'\.([A-Za-z0-9]{2,4})$').firstMatch(path);
    final ext = m?.group(1)?.toLowerCase();
    return const {'mkv', 'mp4', 'm4v', 'avi', 'ts', 'webm', 'mov'}.contains(ext)
        ? ext!
        : 'mkv';
  }
}

class NetworkFolderConfig {
  const NetworkFolderConfig({
    required this.host,
    required this.share,
    this.folder = 'Afterglow TV',
    this.user = '',
    this.password = '',
    this.domain = '',
  });

  final String host;
  final String share;
  final String folder;
  final String user;
  final String password;
  final String domain;

  String get base => '${RecordingService.networkScheme}$host/$share'
      '${folder.isEmpty ? '' : '/$folder'}';

  String get display =>
      '\\\\$host\\$share${folder.isEmpty ? '' : '\\${folder.replaceAll('/', '\\')}'}';

  static ({String host, String share, String folder})? parseAddress(
      String text) {
    var t = text.trim().replaceAll('\\', '/');
    t = t.replaceFirst(RegExp(r'^smb:', caseSensitive: false), '');
    final parts = t.split('/').where((p) => p.trim().isNotEmpty).toList();
    if (parts.isEmpty) return null;
    return (
      host: parts.first.trim(),
      share: parts.length > 1 ? parts[1].trim() : '',
      folder: parts.length > 2 ? parts.skip(2).join('/').trim() : '',
    );
  }

  Map<String, dynamic> toJson() => {
        'host': host,
        'share': share,
        'folder': folder,
        'user': user,
        'password': password,
        if (domain.isNotEmpty) 'domain': domain,
      };

  factory NetworkFolderConfig.fromJson(Map<String, dynamic> m) =>
      NetworkFolderConfig(
        host: m['host'] as String? ?? '',
        share: m['share'] as String? ?? '',
        folder: m['folder'] as String? ?? '',
        user: m['user'] as String? ?? '',
        password: m['password'] as String? ?? '',
        domain: m['domain'] as String? ?? '',
      );
}

String seriesTitleKey(String title) {
  var t = title
      .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
      .replaceFirst(
          RegExp(r'^\s*(new|live|premiere|repeat|rerun)\s*[:\-]\s*',
              caseSensitive: false),
          '')
      .replaceAll(
          RegExp(r'\bs\d{1,3}\s*[,.]?\s*ep?\d{1,4}\b', caseSensitive: false),
          ' ');
  t = TitleSearch.fold(t).trim();
  return t.isEmpty ? TitleSearch.fold(title).trim() : t;
}

String seriesEpisodeKey(String? description) {
  final d = TitleSearch.fold(description ?? '').trim();
  if (d.length < 16) return '';
  return d.length > 120 ? d.substring(0, 120) : d;
}

class SeriesRule {
  SeriesRule({
    required this.id,
    required this.title,
    required this.channelId,
    required this.channelName,
    required this.playlistId,
    this.channelLogo,
    this.skipRepeats = false,
    required this.created,
    Set<String>? skipped,
    Set<String>? episodes,
  })  : skipped = skipped ?? {},
        episodes = episodes ?? {};

  final String id;

  final String title;
  final String channelId;
  final String channelName;
  final String playlistId;
  final String? channelLogo;
  final bool skipRepeats;
  final DateTime created;

  final Set<String> skipped;

  final Set<String> episodes;

  String get match => seriesTitleKey(title);
  bool matches(String programmeTitle) =>
      seriesTitleKey(programmeTitle) == match;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'channelId': channelId,
        'channelName': channelName,
        'playlistId': playlistId,
        if (channelLogo != null) 'channelLogo': channelLogo,
        'skipRepeats': skipRepeats,
        'created': created.millisecondsSinceEpoch,
        if (skipped.isNotEmpty) 'skipped': skipped.toList(),

        if (episodes.isNotEmpty)
          'episodes': episodes
              .skip(episodes.length > 300 ? episodes.length - 300 : 0)
              .toList(),
      };

  factory SeriesRule.fromJson(Map<String, dynamic> m) => SeriesRule(
        id: m['id'] as String? ?? '',
        title: m['title'] as String? ?? '',
        channelId: m['channelId'] as String? ?? '',
        channelName: m['channelName'] as String? ?? '',
        playlistId: m['playlistId'] as String? ?? '',
        channelLogo: m['channelLogo'] as String?,
        skipRepeats: m['skipRepeats'] == true,
        created: DateTime.fromMillisecondsSinceEpoch(
            (m['created'] as num?)?.toInt() ?? 0),
        skipped: {for (final k in (m['skipped'] as List? ?? const [])) '$k'},
        episodes: {
          for (final k in (m['episodes'] as List? ?? const [])) '$k'
        },
      );
}

class AutoTeam {
  const AutoTeam(
      {required this.leagueId, required this.teamId, required this.teamName});
  final String leagueId;
  final String teamId;
  final String teamName;

  Map<String, dynamic> toJson() =>
      {'leagueId': leagueId, 'teamId': teamId, 'teamName': teamName};

  factory AutoTeam.fromJson(Map<String, dynamic> m) => AutoTeam(
        leagueId: m['leagueId'] as String? ?? '',
        teamId: m['teamId'] as String? ?? '',
        teamName: m['teamName'] as String? ?? '',
      );
}

class RecordingSettings {
  const RecordingSettings({
    this.minutesBefore = 5,
    this.minutesAfter = 30,
    this.capGb = 20,
    this.folder,
    this.downloadSpeed = 'watch',
    this.downloadAt = 120,
    this.network,
  });

  final int minutesBefore;
  final int minutesAfter;
  final int capGb;

  final String? folder;

  final String downloadSpeed;

  final int downloadAt;

  final NetworkFolderConfig? network;

  static const downloadSpeeds = ['watch', '10', '25', '50', 'none'];

  int get minFreeBytes => 1024 * 1024 * 1024;

  RecordingSettings copyWith({
    int? minutesBefore,
    int? minutesAfter,
    int? capGb,
    String? folder,
    String? downloadSpeed,
    int? downloadAt,
    NetworkFolderConfig? network,
    bool clearNetwork = false,
    bool clearFolder = false,
  }) =>
      RecordingSettings(
        minutesBefore: minutesBefore ?? this.minutesBefore,
        minutesAfter: minutesAfter ?? this.minutesAfter,
        capGb: capGb ?? this.capGb,
        folder: clearFolder ? null : folder ?? this.folder,
        downloadSpeed: downloadSpeed ?? this.downloadSpeed,
        downloadAt: downloadAt ?? this.downloadAt,
        network: clearNetwork ? null : network ?? this.network,
      );

  Map<String, dynamic> toJson() => {
        'minutesBefore': minutesBefore,
        'minutesAfter': minutesAfter,
        'capGb': capGb,
        if (folder != null) 'folder': folder,
        'downloadSpeed': downloadSpeed,
        'downloadAt': downloadAt,
        if (network != null) 'network': network!.toJson(),
      };

  factory RecordingSettings.fromJson(Map<String, dynamic> m) =>
      RecordingSettings(
        minutesBefore: (m['minutesBefore'] as num?)?.toInt() ?? 5,
        minutesAfter: (m['minutesAfter'] as num?)?.toInt() ?? 30,
        capGb: (m['capGb'] as num?)?.toInt() ?? 20,
        folder: m['folder'] as String?,
        downloadSpeed: downloadSpeeds.contains(m['downloadSpeed'])
            ? m['downloadSpeed'] as String
            : 'watch',
        downloadAt: (m['downloadAt'] as num?)?.toInt() ?? 120,
        network: m['network'] is Map
            ? NetworkFolderConfig.fromJson(
                Map<String, dynamic>.from(m['network'] as Map))
            : null,
      );
}

class RecordingVolume {
  const RecordingVolume(
      {required this.path,
      required this.free,
      required this.total,
      required this.removable,
      this.network = false});
  final String path;

  final int free;
  final int total;
  final bool removable;
  final bool network;
}
