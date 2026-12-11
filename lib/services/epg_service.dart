import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart'
    show InputFileStream, OutputFileStream, XZDecoder;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/epg_program.dart';
import 'channel_name_events.dart';
import 'perf_diagnostics.dart';
import 'startup_jobs.dart';
import 'user_activity.dart';
import '../utils/channel_name_matching.dart';
import '../utils/constants.dart';
import 'cloud_catalog.dart';
import 'epg_database.dart';
import 'xtream_api_service.dart';
import 'epg_channel_info.dart';
import 'playlist_user_agent.dart';
import 'programme_search.dart';
import 'xmltv_parser.dart';
import 'storage_service.dart';
import '../l10n/l10n.dart';
import '../utils/title_search.dart';

typedef EpgSource = ({String url, Set<String> knownChannelIds});

typedef ShowGuideChannel = ({
  String server,
  String playlistId,
  String rawId,
  String epgId,
  String name,
});

typedef GuideUpdateProgress = ({int guide, int guides});

String normalizeEpgId(String id) => id.trim().toLowerCase();

EpgProgram _toProgram(EpgRow r) => EpgProgram(
      channelId: r.channelId,
      title: r.title,
      description: r.description,
      start: DateTime.fromMillisecondsSinceEpoch(r.startMs),
      stop: DateTime.fromMillisecondsSinceEpoch(r.stopMs),
    );

List<EpgProgram> _untangle(List<EpgRow> rows) {
  final sorted = [...rows]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final out = <EpgProgram>[];
  var lastStop = -1;
  for (final r in sorted) {
    if (r.stopMs <= lastStop) continue;
    final p = _toProgram(r);
    out.add(r.startMs < lastStop
        ? EpgProgram(
            channelId: p.channelId,
            title: p.title,
            description: p.description,
            start: DateTime.fromMillisecondsSinceEpoch(lastStop),
            stop: p.stop,
          )
        : p);
    lastStop = r.stopMs;
  }
  return out;
}

class EpgService extends ChangeNotifier {
  EpgService(this._storage, {@visibleForTesting EpgDatabase? database})
      : _db = database ?? EpgDatabase() {
    updating.addListener(_syncLoadingGuide);
  }

  final StorageService _storage;
  final EpgDatabase _db;

  Future<void> pingDatabase() => _db.ping();

  static const _soonAhead = Duration(hours: 4);
  static const _soonReloadEvery = Duration(minutes: 15);

  static const _fullCacheLimit = 400;

  static const _minFirstRefreshDelay = Duration(seconds: 30);

  Map<String, int> Function()? catchupDaysProvider;
  Map<String, int> _catchupDays = const {};
  DateTime? _catchupDaysReadAt;

  Future<void> Function()? beforeRefresh;

  Map<String, Set<String>?> Function()? guideFilters;

  Future<void> Function(
          Future<void> Function(List<XtreamGuideListing> listings) onChunk)?
      streamGuideListings;

  List<ShowGuideChannel> Function()? showGuideChannels;
  Future<void> Function(Map<String, Map<String, String>> links)?
      applyShowGuideLinks;

  @visibleForTesting
  static Duration stallLimit = const Duration(minutes: 2);

  @visibleForTesting
  static bool readOffMainThread = true;

  @visibleForTesting
  static Duration downloadLimit = const Duration(minutes: 60);

  @visibleForTesting
  static Duration stallCheckEvery = const Duration(seconds: 5);

  @visibleForTesting
  static Stream<List<int>> stallGuard(Stream<List<int>> input,
      {required void Function() onProgress,
      required DateTime Function() lastProgress,
      DateTime Function() now = DateTime.now}) {
    final started = now();
    StreamSubscription<List<int>>? upstream;
    Timer? check;
    late final StreamController<List<int>> out;
    void stopChecking() {
      check?.cancel();
      check = null;
    }

    out = StreamController<List<int>>(
      onListen: () {
        upstream = input.listen(
          (chunk) {
            onProgress();
            out.add(chunk);
          },
          onError: out.addError,
          onDone: () {
            stopChecking();
            unawaited(out.close());
          },
        );
        check = Timer.periodic(stallCheckEvery, (_) {
          final t = now();
          final String why;
          if (t.difference(lastProgress()) >= stallLimit) {
            why = 'nothing for ${stallLimit.inSeconds} s';
          } else if (t.difference(started) >= downloadLimit) {
            why = 'still downloading after ${downloadLimit.inMinutes} min';
          } else {
            return;
          }
          stopChecking();
          _cancelQuietly(upstream);
          out.addError(TimeoutException('EPG download stopped: $why'));
          unawaited(out.close());
        });
      },
      onPause: () => upstream?.pause(),
      onResume: () => upstream?.resume(),

      onCancel: () {
        stopChecking();
        _cancelQuietly(upstream);
      },
    );
    return out.stream;
  }

  static void _cancelQuietly(StreamSubscription<List<int>>? subscription) {
    if (subscription == null) return;
    unawaited(subscription.cancel().catchError((Object _) {}));
  }

  static String _hostOf(String url) => Uri.tryParse(url)?.host ?? '?';

  static String _secondsSince(DateTime t) =>
      (DateTime.now().difference(t).inMilliseconds / 1000).toStringAsFixed(1);

  Map<String, Set<String>?>? _currentFilters() {
    final read = guideFilters;
    if (read == null) return null;
    try {
      return read();
    } catch (e) {
      debugPrint('EpgService: guide filters unavailable: $e');
      return null;
    }
  }

  bool Function()? shouldStop;

  bool _readCatchupDays() {
    try {
      final next = catchupDaysProvider?.call() ?? const <String, int>{};
      _catchupDaysReadAt = DateTime.now();
      if (mapEquals(next, _catchupDays)) return false;
      _catchupDays = next;
      return true;
    } catch (e) {
      debugPrint('EpgService: catch-up channels unavailable: $e');
      return false;
    }
  }

  @visibleForTesting
  static Duration catchupRecheckEvery = const Duration(seconds: 20);

  bool _readCatchupDaysIfStale() {
    final at = _catchupDaysReadAt;
    if (at != null && DateTime.now().difference(at) < catchupRecheckEvery) {
      return false;
    }
    return _readCatchupDays();
  }

  Map<String, ChannelNameEvent> Function()? nameEventsProvider;
  Map<String, ChannelNameEvent> _nameEvents = const {};
  DateTime? _nameEventsReadAt;

  Set<String> Function()? idleEventIdsProvider;
  Set<String> _idleEventIds = const {};

  final Map<String, (List<EpgProgram>, List<EpgProgram>)> _merged = {};

  void _readNameEventsIfStale() {
    final provider = nameEventsProvider;
    if (provider == null && idleEventIdsProvider == null) return;
    final now = DateTime.now();
    final at = _nameEventsReadAt;
    if (at != null && now.difference(at) < catchupRecheckEvery) return;
    _nameEventsReadAt = now;
    try {
      final next = provider?.call() ?? const <String, ChannelNameEvent>{};
      final idle = idleEventIdsProvider?.call() ?? const <String>{};
      if (!identical(next, _nameEvents) || !identical(idle, _idleEventIds)) {
        _nameEvents = next;
        _idleEventIds = idle;
        _merged.clear();
      }
    } catch (e) {
      debugPrint('EpgService: channel name events unavailable: $e');
    }
  }

  List<EpgProgram> _withNameEvent(String id, List<EpgProgram> programs) {
    _readNameEventsIfStale();
    final event = _nameEvents[id];
    if (event == null && (programs.isNotEmpty || !_idleEventIds.contains(id))) {
      return programs;
    }
    final memo = _merged[id];
    if (memo != null && identical(memo.$1, programs)) return memo.$2;

    final merged = event == null
        ? noGameRow(id, DateTime.now())
        : mergeChannelNameEvent(programs, event, id,
            fillAround: DateTime.now());
    if (_merged.length >= _fullCacheLimit) _merged.clear();
    _merged[id] = (programs, merged);
    return merged;
  }

  int _minStopMsFor(String normalizedId, DateTime now) {
    final days = _catchupDays[normalizedId];
    return now
        .subtract(
            days == null ? AppConstants.epgPastRetention : Duration(days: days))
        .millisecondsSinceEpoch;
  }

  Map<String, List<EpgRow>> _soonRows = {};
  final Map<String, List<EpgProgram>> _soonDone = {};

  bool _sliceReady = false;

  List<EpgProgram>? _soonOf(String id) {
    final done = _soonDone[id];
    if (done != null) return done;
    final rows = _soonRows[id];
    if (rows == null) return null;
    return _soonDone[id] = _untangle(rows);
  }

  final Map<String, List<EpgProgram>> _full = {};
  Set<String> _withData = {};

  @visibleForTesting
  void debugSetChannelsWithData(Set<String> ids) =>
      _withData = {for (final id in ids) normalizeEpgId(id)};

  @visibleForTesting
  void debugSetSourceChannels(String url, List<EpgChannelInfo> channels,
      {Map<String, EpgProgram> now = const {}}) {
    _sourceChannels[url] = List.unmodifiable(channels);
    for (final e in now.entries) {
      _nowPlayingCatalog[normalizeEpgId(e.key)] = e.value;
    }
  }

  final Set<String> _pendingLoads = {};
  final Set<String> _inFlightLoads = {};
  bool _loadScheduled = false;

  int _cacheEpoch = 0;

  Timer? _soonTimer;
  Future<void>? _initFuture;

  final ValueNotifier<int> guideRowsLoaded = ValueNotifier(0);

  final Map<String, String> _channelCatalog = {};
  Map<String, List<String>>? _guidesByShow;
  final Map<String, String?> _altGuide = {};
  Map<String, String> get channelCatalog => Map.unmodifiable(_channelCatalog);

  final Map<String, List<EpgChannelInfo>> _sourceChannels = {};
  List<EpgChannelInfo> channelsFromSource(String url) =>
      _sourceChannels[url] ?? const [];

  final Map<String, EpgProgram> _nowPlayingCatalog = {};
  EpgProgram? currentProgramInCatalog(String id) =>
      _nowPlayingCatalog[normalizeEpgId(id)];

  DateTime? lastUpdated;
  bool isLoading = false;
  String? error;

  final ValueNotifier<GuideUpdateProgress?> updating = ValueNotifier(null);

  bool _firstLoadPending = false;

  final ValueNotifier<bool> loadingGuide = ValueNotifier(false);
  bool get guideLoading => loadingGuide.value;

  void _syncLoadingGuide() =>
      loadingGuide.value = updating.value != null || _firstLoadPending;

  void _setFirstLoadPending(bool on) {
    if (_firstLoadPending == on) return;
    _firstLoadPending = on;
    _syncLoadingGuide();
    notifyListeners();
  }

  DateTime? _lastUpdateStart;

  Future<void>? _running;

  Timer? _refreshTimer;

  Set<String> _cloudGuideChannels = {};
  Timer? _cloudGuideTimer;
  Future<void>? _cloudGuideRun;

  static const _streamGuideSource = 'xtream://short-epg';
  DateTime? _streamGuideAt;
  Future<void>? _streamGuideRun;
  static const _showGuideSource = 'output://epg';
  DateTime? _showGuideAt;

  Duration _autoInterval =
      const Duration(minutes: AppConstants.defaultRefreshIntervalMinutes);

  List<EpgSource> Function()? _sourcesProvider;

  Future<void> init() => _initFuture ??= _init();

  Future<void> _init() async {
    lastUpdated = _storage.getEpgLastUpdated();

    unawaited(_storage
        .deleteCacheFile(AppConstants.cacheFileEpgPrograms)
        .catchError((_) {}));
    try {
      await _db.open();
      if (await _restoreOnNow()) notifyListeners();
      unawaited(_reloadCaches(launch: true).then((_) {
        notifyListeners();
        unawaited(_writeOnNow());
      }));
      unawaited(
          Future<void>.delayed(const Duration(seconds: 25), _db.logStats));

      unawaited(Future<void>.delayed(
          const Duration(minutes: 3), buildSearchIndexWhenIdle));
    } catch (e) {
      debugPrint('EpgService.init: $e');
    }
    _soonTimer = Timer.periodic(_soonReloadEvery, (_) async {
      await _reloadCaches();
      notifyListeners();
    });
    notifyListeners();
  }

  Future<bool> _restoreOnNow() async {
    final raw =
        await _storage.readCacheFile(AppConstants.cacheFileEpgOnNow);
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = await compute(_decodeOnNow, raw);
      if (decoded.isEmpty) return false;
      _soonRows = decoded;
      _soonDone.clear();
      _sliceReady = true;
      _withData = {..._withData, ...decoded.keys};
      debugPrint('EpgService: restored ${decoded.length} channels on now');
      return true;
    } catch (e) {
      debugPrint('EpgService: on-now guide not restored: $e');
      return false;
    }
  }

  Future<void> _writeOnNow() async {
    if (_soonRows.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final until = now + const Duration(hours: 4).inMilliseconds;
    final slim = <String, List<EpgRow>>{};
    for (final entry in _soonRows.entries) {
      final keep = [
        for (final row in entry.value)
          if (row.stopMs > now && row.startMs < until) row
      ];
      if (keep.isEmpty) continue;
      slim[entry.key] = keep.length <= 4 ? keep : keep.sublist(0, 4);
    }
    if (slim.isEmpty) return;
    final flat = <Map<String, Object?>>[
      for (final rows in slim.values)
        for (final row in rows)
          {
            'c': row.channelId,
            's': row.startMs,
            'e': row.stopMs,
            't': row.title,
            if (row.description != null && row.description!.isNotEmpty)
              'd': row.description,
          },
    ];
    try {
      final encoded = await compute(_encodeOnNowList, flat);
      await _storage.writeCacheFile(AppConstants.cacheFileEpgOnNow, encoded);
    } catch (e) {
      debugPrint('EpgService: on-now guide not saved: $e');
    }
  }

  Future<void> _reloadCaches({bool launch = false}) async {
    _readCatchupDays();
    final now = DateTime.now();
    if (launch && _soonRows.isEmpty) {
      final airing = await PerfDiagnostics.timed(
          'epg airing', () => _db.airingNow(now.millisecondsSinceEpoch));
      if (airing.isNotEmpty) {
        _soonRows = airing;
        _soonDone.clear();
        _sliceReady = true;
        _withData = {..._withData, ...airing.keys};
        notifyListeners();
      }
    }
    final soon = await PerfDiagnostics.timed(
        'epg soon',
        () => _db.programmesBetween(now.millisecondsSinceEpoch,
            now.add(_soonAhead).millisecondsSinceEpoch));
    _soonRows = soon;
    _soonDone.clear();

    if (!launch) {
      _full.clear();
      _cacheEpoch++;
    }
    _sliceReady = true;
    if (launch) {
      debugPrint('EpgService: ${soon.length} channels on in the next hours '
          '(${DateTime.now().difference(now).inMilliseconds} ms)');
      _withData = {..._withData, ...soon.keys};
      unawaited(Future<void>.delayed(const Duration(seconds: 15), () async {
        final epoch = _cacheEpoch;
        final withData = await PerfDiagnostics.timed(
            'epg withData',
            () =>
                _db.channelIdsWithData(DateTime.now().millisecondsSinceEpoch));
        if (epoch != _cacheEpoch) return;
        _withData = withData;
        notifyListeners();
      }).catchError((Object e) => debugPrint('EpgService: withData: $e')));
      return;
    }
    _withData = await _db.channelIdsWithData(now.millisecondsSinceEpoch);
  }

  void startAutoRefresh(
      int minutes, List<EpgSource> Function() sourcesProvider) {
    _refreshTimer?.cancel();
    _sourcesProvider = sourcesProvider;
    final interval = Duration(minutes: minutes);
    _autoInterval = interval;
    final age = lastUpdated == null
        ? interval
        : DateTime.now().difference(lastUpdated!);
    var firstDelay = _withData.isEmpty ? Duration.zero : interval - age;
    if (firstDelay < _minFirstRefreshDelay) {
      firstDelay = _minFirstRefreshDelay;
    }
    if (lastUpdated == null && !isLoading) _setFirstLoadPending(true);
    _refreshTimer = Timer(firstDelay, () {
      unawaited(autoRefreshTick());
      _refreshTimer =
          Timer.periodic(interval, (_) => unawaited(autoRefreshTick()));
    });

    if (CloudCatalog.instance.isConfigured) {
      _cloudGuideTimer ??= Timer.periodic(const Duration(minutes: 15),
          (_) => unawaited(_pullCloudThenStreams()));
      unawaited(_pullCloudThenStreams());
    }
  }

  Future<void> _pullCloudThenStreams() async {
    await Future.wait(
        [pullCloudGuide(), _applyStreamGuide(), _pullShowGuide()]);
  }

  static Duration minAutoGap(Duration interval) => interval * 3 ~/ 4;

  Future<bool> autoRefreshTick({DateTime? now}) async {
    final at = now ?? DateTime.now();
    if (isLoading) {
      debugPrint('EpgService: auto-update skipped: an update is running');
      return false;
    }
    final started = _lastUpdateStart;
    final loaded = lastUpdated;
    if (started != null &&
        loaded != null &&
        !loaded.isBefore(started) &&
        at.difference(started) < minAutoGap(_autoInterval)) {
      debugPrint('EpgService: auto-update skipped: the guide updated '
          '${at.difference(started).inMinutes} min ago');
      return false;
    }
    await refreshAll();
    return true;
  }

  void stopAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _cloudGuideTimer?.cancel();
    _cloudGuideTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  Timer? _retryTimer;
  int _failedRefreshes = 0;

  int _notReadyTries = 0;

  Set<String> _retryUrls = const {};

  void _scheduleRetry(Set<String> failedUrls, {required int of}) {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryUrls = const {};
    if (failedUrls.isEmpty) {
      _failedRefreshes = 0;
      return;
    }
    if (_sourcesProvider == null) return;
    final minutes = 15 << _failedRefreshes.clamp(0, 3);
    _failedRefreshes++;
    _retryUrls = failedUrls;

    final hosts = {for (final u in failedUrls) Uri.tryParse(u)?.host ?? '?'};
    debugPrint('EpgService: ${failedUrls.length} of $of guide(s) failed '
        '(${hosts.join(', ')}), retry in $minutes min');
    _retryTimer =
        Timer(Duration(minutes: minutes), () => unawaited(_retryFailed()));
  }

  Future<void> _retryFailed() async {
    final urls = _retryUrls;
    final provider = _sourcesProvider;

    if (isLoading || urls.isEmpty || provider == null) return;
    final sources = provider();
    if (!sources.any((s) => urls.contains(s.url))) {
      _scheduleRetry(const {}, of: 0);
      return;
    }

    await _runRefresh(sources, only: urls, cue: false);
  }

  @visibleForTesting
  Set<String> get debugRetryUrls => _retryUrls;

  @visibleForTesting
  Future<void> debugRunRetry() {
    _retryTimer?.cancel();
    return _retryFailed();
  }

  Future<void> refreshAll() async {
    if (isLoading) return;

    if (_sourcesProvider == null) return;
    final sources = _sourcesProvider?.call() ?? const [];
    _sourceChannels.removeWhere((url, _) => !sources.any((s) => s.url == url));
    if (sources.isEmpty) {

      _setFirstLoadPending(false);
      return;
    }
    await _runRefresh(sources);
  }

  Future<void> refresh(String url,
      {required Set<String> knownChannelIds}) async {
    await _runRefresh([(url: url, knownChannelIds: knownChannelIds)]);
  }

  Future<bool> refreshOnce(List<EpgSource> sources) async {
    final before = lastUpdated;
    while (_running != null) {
      try {
        await _running;
      } catch (_) {}
    }
    if (lastUpdated != before) return true;
    if (sources.isEmpty) return false;
    await _runRefresh(sources);
    return lastUpdated != before;
  }

  Future<void> loadAdded(List<EpgSource> sources) async {
    while (isLoading) {
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    await _runRefresh(sources, countsAsUpdate: false);
  }

  Future<void> loadGuides(List<EpgSource> sources, Set<String> urls) async {
    while (isLoading) {
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    await _runRefresh(sources, countsAsUpdate: false, only: urls);
  }

  Future<Set<String>> _filledBy(String url) async {
    final known = _filledBySource[url];
    if (known != null) return known;
    try {
      return await _db.channelIdsFromSource(url);
    } catch (e) {
      debugPrint('EpgService: filled channels of ${_hostOf(url)} unknown: $e');
      return const {};
    }
  }

  Future<void> _runRefresh(List<EpgSource> sources,
      {bool countsAsUpdate = true, Set<String>? only, bool cue = true}) {
    final run = _refreshSources(sources,
        countsAsUpdate: countsAsUpdate, only: only, cue: cue);
    _running = run;
    return run.whenComplete(() {
      if (identical(_running, run)) _running = null;
    });
  }

  Future<void> _refreshSources(List<EpgSource> sources,
      {required bool countsAsUpdate,
      Set<String>? only,
      required bool cue}) async {
    isLoading = true;
    if (countsAsUpdate && only == null) _lastUpdateStart = DateTime.now();
    if (cue) updating.value = (guide: 0, guides: 0);
    notifyListeners();
    try {
      await init();
      var anySucceeded = false;
      try {
        await beforeRefresh?.call();
      } catch (e) {
        debugPrint('EpgService: channels not ready for refresh: $e');
      }
      _readCatchupDays();

      final merged = <String, Set<String>?>{};
      for (final source in sources) {
        if (source.url.isEmpty) continue;
        final unfiltered = source.knownChannelIds.isEmpty;
        if (!merged.containsKey(source.url)) {
          merged[source.url] = unfiltered ? null : {...source.knownChannelIds};
        } else if (unfiltered) {
          merged[source.url] = null;
        } else {
          merged[source.url]?.addAll(source.knownChannelIds);
        }
      }

      final fresh = _currentFilters();
      await pullCloudGuide();
      final covered = <String>{..._cloudGuideChannels};
      final failed = <String>{};
      final notReady = <String>{};
      final started = DateTime.now();
      var loaded = 0;

      final guides =
          merged.keys.where((u) => only == null || only.contains(u)).length;
      var guide = 0;
      for (final entry in merged.entries) {
        final url = entry.key;
        if (only != null && !only.contains(url)) {
          covered.addAll(await _filledBy(url));
          continue;
        }
        guide++;
        if (cue) updating.value = (guide: guide, guides: guides);
        var filter = entry.value ?? const <String>{};
        if (fresh != null && fresh.containsKey(url)) {
          final shown = fresh[url];
          if (shown == null) {

            debugPrint('EpgService: guide ${_hostOf(url)} waiting: its '
                "playlist's channels are not loaded yet");
            notReady.add(url);
            continue;
          }
          if (shown.isEmpty) {
            debugPrint('EpgService: guide ${_hostOf(url)} skipped: every '
                'channel of its playlist is hidden');
            continue;
          }
          filter = shown;
        }
        final count =
            await _refreshOne(url, knownChannelIds: filter, covered: covered);
        if (count != null) {
          anySucceeded = true;
          loaded++;
        } else {
          failed.add(url);
        }
      }
      debugPrint('EpgService: update took ${_secondsSince(started)} s: '
          '$loaded guide(s) loaded, ${failed.length} failed');
      if (notReady.isNotEmpty && _notReadyTries < 8) {
        _notReadyTries++;
        _retryTimer?.cancel();
        _retryTimer = Timer(const Duration(seconds: 8), () {
          if (!isLoading) unawaited(refreshAll());
        });
      } else {
        if (notReady.isEmpty) _notReadyTries = 0;
        if (countsAsUpdate) {
          _scheduleRetry({...failed, ...notReady}, of: merged.length);
        }
      }
      if (anySucceeded) {
        final now = DateTime.now();
        await _db.deleteEndedBefore(
            now.subtract(AppConstants.epgPastRetention).millisecondsSinceEpoch,
            keep: {
              for (final id in _catchupDays.keys) id: _minStopMsFor(id, now)
            });
        if (countsAsUpdate && only == null) {
          lastUpdated = DateTime.now();
          await _storage.setEpgLastUpdated(lastUpdated!);
        }

        if (await _db.hasTitleIndex()) await _db.rebuildTitleList();
      }

      final listings = _applyStreamGuide();
      final episodes = _pullShowGuide();

      if (cue) {
        updating.value = null;
        _syncLoadingGuide();
        notifyListeners();
      }
      _firstLoadPending = false;
      _syncLoadingGuide();
      await Future.wait([listings, episodes]);
      await _reloadCaches();
    } finally {
      isLoading = false;
      _firstLoadPending = false;
      if (_searchIndexAfterUpdate) {
        _searchIndexAfterUpdate = false;
        unawaited(Future<void>.delayed(
            const Duration(seconds: 10), buildSearchIndexWhenIdle));
      }
      if (cue) updating.value = null;
      _syncLoadingGuide();
      _guidePreviewNotify?.cancel();
      notifyListeners();
    }
  }

  Future<void> clearAll() async {
    _sourceChannels.clear();
    await _db.clearAll();
    lastUpdated = null;
    _soonRows = {};
    _soonDone.clear();
    _withData = {};
    _full.clear();
    _cacheEpoch++;
    notifyListeners();
  }

  Future<int?> _refreshOne(String url,
      {required Set<String> knownChannelIds, Set<String>? covered}) async {
    if (url.isEmpty || (shouldStop?.call() ?? false)) return null;
    error = null;
    notifyListeners();
    final host = _hostOf(url);
    final started = DateTime.now();
    final skipped = covered?.length ?? 0;
    debugPrint('EpgService: guide $host: '
        '${knownChannelIds.isEmpty ? 'every channel (no filter)' : '${knownChannelIds.length} channel(s) asked'}'
        '${skipped == 0 ? '' : ', $skipped filled by an earlier guide'}');

    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url));

      final agent = PlaylistUserAgent.instance.forUrl(url);
      if (agent != null) request.headers['User-Agent'] = agent;
      final streamedResponse =
          await client.send(request).timeout(const Duration(seconds: 30));
      if (streamedResponse.statusCode != 200) {
        throw Exception(tr('Failed to load EPG (HTTP {code})',
            {'code': streamedResponse.statusCode}));
      }

      final effectiveFilter = knownChannelIds.isEmpty
          ? null
          : knownChannelIds.map(normalizeEpgId).toSet();

      var lastProgress = DateTime.now();
      final setup = XmltvParseSetup(
        knownChannelIds: effectiveFilter,
        skipChannelIds:
            covered == null || covered.isEmpty ? null : {...covered},
        sourceUrl: url,
        now: DateTime.now(),
        catchupDays: _catchupDays,
        noTitle: tr('No Title'),
        shiftMinutes: _storage.getGuideShifts()[url] ?? 0,
      );

      final sync = _db.startSync(url, keepFrom: setup.minStopMsFor);
      Future<void> onRows(List<EpgRow> rows) async {
        if (shouldStop?.call() ?? false) {
          throw StateError('EPG refresh stopped');
        }
        await _db.syncBatch(sync, rows);
        lastProgress = DateTime.now();
        _previewGuideRows(rows);
      }

      final bytes = await _autoDecompress(stallGuard(streamedResponse.stream,
          onProgress: () => lastProgress = DateTime.now(),
          lastProgress: () => lastProgress));

      final result = readOffMainThread
          ? await parseXmltvInIsolate(bytes, setup, onRows: onRows)
          : await parseXmltv(bytes, setup, onRows: onRows);
      _filledBySource[url] = result.filled;
      covered?.addAll(result.filled);
      _sourceChannels[url] = List.unmodifiable(result.channels.values);

      for (final entry in result.channelNames.entries) {
        _channelCatalog.putIfAbsent(entry.key, () => entry.value);
        _guidesByShow = null;
        _altGuide.clear();
      }

      _nowPlayingCatalog.addAll(result.nowPlaying);

      await _db.finishSync(sync);
      debugPrint('EpgService: guide $host: ${result.stored} programmes for '
          '${result.filled.length} of ${result.channels.length} channel(s) in '
          '${_secondsSince(started)} s ($sync)');
      return result.stored;
    } catch (e) {
      error = e.toString();
      debugPrint('EpgService error: $e (guide $host, after '
          '${_secondsSince(started)} s)');
      covered?.addAll(_filledBySource[url] ?? const <String>{});
      return null;
    } finally {
      client.close();
    }
  }

  Timer? _guidePreviewNotify;

  void _previewGuideRows(List<EpgRow> rows) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final until = now + _soonAhead.inMilliseconds;
    var changed = false;
    for (final row in rows) {
      if (row.stopMs <= now || row.startMs >= until) continue;
      (_soonRows[row.channelId] ??= <EpgRow>[]).add(row);
      _soonDone.remove(row.channelId);
      _withData.add(row.channelId);
      changed = true;
    }
    if (!changed) return;
    _sliceReady = true;
    if (_guidePreviewNotify?.isActive ?? false) return;
    _guidePreviewNotify = Timer(const Duration(seconds: 2), notifyListeners);
  }

  final Map<String, Set<String>> _filledBySource = {};

  int? filledCount(String url) => _filledBySource[url]?.length;

  Future<Stream<List<int>>> _autoDecompress(Stream<List<int>> input) async {
    final it = StreamIterator(input);
    if (!await it.moveNext()) return const Stream.empty();
    final first = it.current;
    Stream<List<int>> rebuilt() async* {
      yield first;
      while (await it.moveNext()) {
        yield it.current;
      }
    }

    final isGzip = first.length >= 2 && first[0] == 0x1F && first[1] == 0x8B;
    if (isGzip) return rebuilt().transform(gzip.decoder);
    if (isXz(first)) return _unxz(rebuilt());
    return rebuilt();
  }

  @visibleForTesting
  static bool isXz(List<int> head) =>
      head.length >= 6 &&
      head[0] == 0xFD &&
      head[1] == 0x37 &&
      head[2] == 0x7A &&
      head[3] == 0x58 &&
      head[4] == 0x5A &&
      head[5] == 0x00;

  static Future<bool> _unxzInBackground(String from, String to) =>
      Isolate.run(() => _unxzFile(from, to));

  Stream<List<int>> _unxz(Stream<List<int>> compressed) async* {
    final dir = await Directory.systemTemp.createTemp('vesper_epg_');
    try {
      final packed = '${dir.path}${Platform.pathSeparator}guide.xz';
      final xml = '${dir.path}${Platform.pathSeparator}guide.xml';
      final sink = File(packed).openWrite();
      try {
        await sink.addStream(compressed);
      } finally {
        await sink.close();
      }
      if (!await _unxzInBackground(packed, xml)) {
        throw const FormatException('Damaged .xz guide');
      }
      yield* File(xml).openRead();
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  List<EpgProgram> _cached(String id) =>
      _withNameEvent(id, _full[id] ?? _soonOf(id) ?? const []);

  EpgProgram? getCurrentProgram(String channelId) {
    final list = _cached(normalizeEpgId(channelId));
    final now = DateTime.now();
    for (final p in list) {
      if (p.isNowPlaying(now)) return p;
    }
    return null;
  }

  EpgProgram? getNextProgram(String channelId) {
    final list = _cached(normalizeEpgId(channelId));
    final now = DateTime.now();
    for (final p in list) {
      if (p.start.isAfter(now)) return p;
    }
    return null;
  }

  Future<List<EpgProgram>> searchProgrammes(String query,
      {Duration ahead = const Duration(days: 7),
      int maxTitles = 60,
      int limit = 300,
      int sieve = 1000}) async {
    final search = TitleSearch(query);
    final patterns = programmeSievePatterns(search);
    if (patterns.isEmpty) return const [];
    final key = '${search.folded}|${ahead.inMinutes}|$maxTitles|$limit';
    Future<List<EpgProgram>> ask() =>
        _askProgrammes(search, key, ahead, maxTitles, limit, sieve);
    if (!isLoading) return ask();
    List<EpgProgram> lastAnswer() {
      debugPrint('EpgService: programme search waits for the guide update');
      final last = _lastProgrammeSearch;
      return last != null && last.key == key ? last.found : const [];
    }

    final waited = Stopwatch()..start();
    final asked = _searchBesideUpdate.then((_) async {
      if (waited.elapsed >= updateSearchWait ||
          !await _db.canSearchBesideWrites()) {
        return lastAnswer();
      }
      return ask();
    });

    _searchBesideUpdate =
        asked.then<Object?>((_) => null, onError: (_) => null);
    return asked.timeout(updateSearchWait, onTimeout: lastAnswer);
  }

  @visibleForTesting
  Duration updateSearchWait = const Duration(seconds: 3);

  Future<Object?> _searchBesideUpdate = Future.value();

  Future<List<EpgProgram>> _askProgrammes(TitleSearch search, String key,
      Duration ahead, int maxTitles, int limit, int sieve) async {
    final patterns = programmeSievePatterns(search);
    final now = DateTime.now();
    final until = now.add(ahead);
    try {
      final watch = Stopwatch()..start();
      final from = now.millisecondsSinceEpoch;
      if (await _db.checkTitleList()) {
        final titles = await _db
            .titlesFromList(search.terms, search.compact, from, limit: sieve);
        final picked = rankProgrammeTitles(
            search, prepareProgrammeTitles(titles),
            max: maxTitles);
        final rows = await _db.programmesOfTitles(
            picked, from, until.millisecondsSinceEpoch,
            limit: limit);
        final found = rows.map(_toProgram).toList();
        debugPrint('EpgService: programme search (title list) '
            '${titles.length} titles, ${picked.length} kept, ${found.length} '
            'airings in ${watch.elapsedMilliseconds} ms');
        _lastProgrammeSearch = (key: key, found: found);
        return found;
      }

      if (!sieveWithoutTitleList) {
        debugPrint('EpgService: programme search waits for the title list');
        return const [];
      }
      final to = math.min(until.millisecondsSinceEpoch,
          now.add(const Duration(hours: 48)).millisecondsSinceEpoch);

      final titles = {
        ...await _db.titlesMatching(
            programmeSievePatterns(search, starts: true), from, to,
            limit: sieve ~/ 2),
        ...await _db.titlesMatching(patterns, from, to, limit: sieve),
      }.toList();
      var picked = rankProgrammeTitles(search, prepareProgrammeTitles(titles),
          max: maxTitles);

      if (picked.isEmpty && search.terms.first.runes.length >= 6) {
        final start = String.fromCharCodes(search.terms.first.runes.take(4));
        final more = await _db.titlesMatching(
            programmeSievePatterns(TitleSearch(start)), from, to,
            limit: sieve);
        picked = rankProgrammeTitles(search, prepareProgrammeTitles(more),
            max: maxTitles);
      }
      final rows = picked.isEmpty
          ? const <EpgRow>[]
          : await _db.programmesTitled(picked, from, to, limit: limit);
      final found = rows.map(_toProgram).toList();
      debugPrint('EpgService: programme search ${titles.length} titles '
          'sieved, ${picked.length} kept, ${found.length} airings in '
          '${watch.elapsedMilliseconds} ms');
      _lastProgrammeSearch = (key: key, found: found);
      return found;
    } catch (e) {
      debugPrint('EpgService: programme search failed: $e');
      return const [];
    }
  }

  ({String key, List<EpgProgram> found})? _lastProgrammeSearch;

  @visibleForTesting
  static bool sieveWithoutTitleList = kIsWeb || !Platform.isAndroid;

  bool _searchIndexAfterUpdate = false;

  @visibleForTesting
  void buildSearchIndexWhenIdle([int waited = 0, int held = 0]) {
    if (isLoading) {
      _searchIndexAfterUpdate = true;
      return;
    }
    if ((PerfDiagnostics.activeJobs.isNotEmpty || StartupJobs.launching) &&
        waited < _maxIndexWaits) {
      unawaited(Future<void>.delayed(const Duration(minutes: 1),
          () => buildSearchIndexWhenIdle(waited + 1, held)));
      return;
    }

    if (UserActivity.holdBuild(held)) {
      unawaited(Future<void>.delayed(const Duration(seconds: 30),
          () => buildSearchIndexWhenIdle(waited, held + 1)));
      return;
    }
    unawaited(_db.buildSearchIndex());
  }

  static const _maxIndexWaits = 10;

  Future<List<EpgProgram>> findProgrammesByTitle(
      DateTime from, DateTime to, List<String> terms) async {
    try {
      final rows = await _db.programmesStartingWithTitle(
          from.millisecondsSinceEpoch, to.millisecondsSinceEpoch, terms);
      return rows.map(_toProgram).toList();
    } catch (e) {
      debugPrint('EpgService: title search failed: $e');
      return const [];
    }
  }

  Future<List<EpgProgram>> upcomingPrograms(String channelId) async {
    final id = normalizeEpgId(channelId);
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final rows = await _db.programmesFor([id], now);
      return [
        for (final p in _untangle(rows[id] ?? const []))
          if (p.start.millisecondsSinceEpoch > now) p
      ];
    } catch (e) {
      debugPrint('EpgService: upcoming programmes failed: $e');
      return const [];
    }
  }

  DateTime? _coverageStamp;
  final Map<int, Future<int>> _airingCounts = {};

  Future<double?> guideCoverageAt(DateTime at) async {
    if (_coverageStamp != lastUpdated) {
      _coverageStamp = lastUpdated;
      _airingCounts.clear();
    }
    Future<int> airing(DateTime t) {
      final hour = t.millisecondsSinceEpoch ~/ Duration.millisecondsPerHour;
      return _airingCounts[hour] ??=
          _db.countAiringAt(hour * Duration.millisecondsPerHour);
    }

    try {
      final now = await airing(DateTime.now());
      if (now == 0) return null;
      return await airing(at) / now;
    } catch (e) {
      debugPrint('EpgService: guide coverage failed: $e');
      _airingCounts.clear();
      return null;
    }
  }

  List<EpgProgram> programsBetween(
          String channelId, DateTime from, DateTime to) =>
      [
        for (final p in getPrograms(channelId))
          if (p.stop.isAfter(from) && p.start.isBefore(to)) p
      ];

  int get channelsWithGuide => _withData.length;

  bool hasPrograms(String channelId) =>
      _withData.contains(normalizeEpgId(channelId));

  List<EpgProgram> getPrograms(String channelId) {

    if (_readCatchupDaysIfStale()) {
      _full.clear();
      debugPrint('EpgService: catch-up channels: ${_catchupDays.length}');
    }
    final id = normalizeEpgId(channelId);
    final full = _full[id];
    if (full != null) return _withNameEvent(id, full);

    if (_sliceReady &&
        !_withData.contains(id) &&
        !_catchupDays.containsKey(id)) {
      return _withNameEvent(id, _soonOf(id) ?? const []);
    }
    if (!_inFlightLoads.contains(id)) {
      _pendingLoads.add(id);
      if (!_loadScheduled) {
        _loadScheduled = true;
        Timer.run(_loadPending);
      }
    }
    return _withNameEvent(id, _soonOf(id) ?? const []);
  }

  List<EpgProgram> displayPrograms(String epgId, String channelName) {
    final own = getPrograms(epgId);
    if (_hasEpisode(own)) return own;
    final alt = _alternateGuide(epgId, channelName,
        episodes: true, stations: _stationChannel(channelName));
    if (alt == null) return own;
    final list = getPrograms(alt);
    if (list.isEmpty) return own;
    if (_hasEpisode(list)) return list;
    if (_stationChannel(channelName) && _hasAiringTitle(channelName, list)) {
      return list;
    }
    return own;
  }

  EpgProgram? displayCurrent(String epgId, String channelName) {
    final now = DateTime.now();
    EpgProgram? echo;
    EpgProgram? plain;
    for (final program in displayPrograms(epgId, channelName)) {
      if (program.start.isAfter(now) || !program.stop.isAfter(now)) continue;
      if (guideTitleIsFiller(program.title)) continue;
      if (!guideTitleFitsChannel(channelName, program.title)) continue;
      if (guideTitleIsEpisode(program.title)) return program;
      if (guideTitleEchoesChannel(channelName, program.title)) {
        echo ??= program;
        continue;
      }
      plain ??= program;
    }
    return plain ?? echo;
  }

  bool _hasEpisode(List<EpgProgram> programs) =>
      programs.any((program) => guideTitleIsEpisode(program.title));

  bool _channelHasEpisode(String id) {
    final key = normalizeEpgId(id);
    final soon = _soonRows[key];
    if (soon != null && soon.any((row) => guideTitleIsEpisode(row.title))) {
      return true;
    }
    final full = _full[key];
    return full != null && full.any((program) => guideTitleIsEpisode(program.title));
  }

  bool _stationChannel(String name) {
    if (bingeShowName(name) != null) return false;
    final tokens = normalizedChannelTokens(name);
    if (tokens.isEmpty) return false;
    if (tokens.length == 1) return true;
    return tokens.contains('TV') ||
        tokens.contains('NEWS') ||
        tokens.contains('NETWORK') ||
        tokens.contains('CHANNEL');
  }

  bool _hasAiringTitle(String channelName, List<EpgProgram> programs) =>
      programs.any((program) => _isAiringTitle(channelName, program.title));

  bool _isAiringTitle(String channelName, String title) =>
      !guideTitleIsFiller(title) &&
      !guideTitleEchoesChannel(channelName, title);

  String? _alternateGuide(String epgId, String channelName,
      {required bool episodes, required bool stations}) {
    if (!episodes && !stations) return null;
    final cacheKey = '${normalizeEpgId(epgId)}|$channelName|$episodes|$stations';
    if (_altGuide.containsKey(cacheKey)) return _altGuide[cacheKey];
    final key = _showGuideKey(channelName);
    if (key.isEmpty) return _altGuide[cacheKey] = null;
    final index = _guidesByShow ??= _indexGuides();
    final ids = index[key];
    if (ids == null || ids.isEmpty) return _altGuide[cacheKey] = null;
    final ownId = normalizeEpgId(epgId);
    String? episodeId;
    var episodeCount = 0;
    String? realId;
    var realCount = 0;
    var checked = 0;
    var waiting = false;
    for (final id in ids) {
      if (id == ownId) continue;
      if (checked++ >= 12) break;
      if (!_full.containsKey(id) && _soonOf(id) == null) waiting = true;
      final list = getPrograms(id);
      var episodes = 0;
      var real = 0;
      for (final program in list) {
        if (guideTitleIsEpisode(program.title)) {
          episodes++;
        } else if (!guideTitleIsFiller(program.title) &&
            _showGuideKey(program.title) != key) {
          real++;
        }
      }
      if (episodes > episodeCount) {
        episodeCount = episodes;
        episodeId = id;
      }
      if (real > realCount) {
        realCount = real;
        realId = id;
      }
    }
    final chosen = episodes && episodeId != null && episodeCount >= 1
        ? episodeId
        : stations && realId != null && realCount >= 3
            ? realId
            : null;
    if (chosen == null && waiting) return null;
    return _altGuide[cacheKey] = chosen;
  }

  Map<String, List<String>> _indexGuides() {
    final map = <String, List<String>>{};
    for (final entry in _channelCatalog.entries) {
      final key = _showGuideKey(entry.value);
      if (key.isEmpty) continue;
      (map[key] ??= []).add(entry.key);
    }
    return map;
  }

  Future<void> _loadPending() async {
    _loadScheduled = false;
    if (_pendingLoads.isEmpty) return;
    final ids = _pendingLoads.toList();
    _pendingLoads.clear();
    _inFlightLoads.addAll(ids);
    final epoch = _cacheEpoch;
    try {
      final now = DateTime.now();
      var since = now.subtract(AppConstants.epgPastRetention);
      for (final id in ids) {
        final days = _catchupDays[id];
        if (days == null) continue;
        final own = now.subtract(Duration(days: days));
        if (own.isBefore(since)) since = own;
      }
      final rows = await _db.programmesFor(ids, since.millisecondsSinceEpoch);
      if (epoch != _cacheEpoch) return;
      if (_full.length + ids.length > _fullCacheLimit) _full.clear();
      for (final id in ids) {

        final minStop = _minStopMsFor(id, now);
        _full[id] = _untangle([
          for (final r in rows[id] ?? const <EpgRow>[])
            if (r.stopMs > minStop) r
        ]);
      }

      guideRowsLoaded.value++;
    } catch (e) {
      debugPrint('EpgService: guide load failed: $e');
    } finally {
      _inFlightLoads.removeAll(ids);
    }
  }

  Future<void> pullCloudGuide() {
    if (!CloudCatalog.instance.isConfigured) return Future.value();
    return _cloudGuideRun ??= _pullCloudGuide()
        .whenComplete(() => _cloudGuideRun = null);
  }

  Future<void> _pullCloudGuide() async {
    await init();
    var guide = await CloudCatalog.instance.fetchGuide();
    if (guide.unchanged) {
      final stored = await _db.channelIdsFromSource('cloud://catalog');
      if (stored.isNotEmpty) return;

      await CloudCatalog.instance.forgetGuideStamp();
      guide = await CloudCatalog.instance.fetchGuide(ignoreStamp: true);
    }
    if (guide.rows.isEmpty) return;
    final sync = _db.startSync('cloud://catalog');
    const batch = 400;
    for (var i = 0; i < guide.rows.length; i += batch) {
      final end = math.min(i + batch, guide.rows.length);
      final slice = guide.rows.sublist(i, end);
      await _db.syncBatch(sync, slice);
      _previewGuideRows(slice);
    }
    await _db.finishSync(sync);
    _cloudGuideChannels = {for (final row in guide.rows) row.channelId};
    await _reloadCaches();
    notifyListeners();
  }

  Future<void> _applyStreamGuide() {
    return _streamGuideRun ??= _applyStreamGuideNow()
        .whenComplete(() => _streamGuideRun = null);
  }

  Future<void> _applyStreamGuideNow() async {
    final load = streamGuideListings;
    if (load == null) return;
    final at = _streamGuideAt;
    if (at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 12)) {
      return;
    }
    var stored = 0;
    var channels = 0;
    try {
      await load((listings) async {
        if (listings.isEmpty) return;
        final episodeIds = <String>{
          for (final listing in listings)
            if (guideTitleIsEpisode(listing.title))
              normalizeEpgId(listing.channelId),
        };
        final rows = <EpgRow>[
          for (final listing in listings)
            if (guideTitleIsEpisode(listing.title) ||
                (!episodeIds.contains(normalizeEpgId(listing.channelId)) &&
                    !_channelHasEpisode(listing.channelId)))
              (
                channelId: normalizeEpgId(listing.channelId),
                startMs: listing.startMs,
                stopMs: listing.stopMs,
                title: listing.title,
                description: listing.description,
              ),
        ];
        if (rows.isEmpty) return;
        final ids = {for (final row in rows) row.channelId};
        await _db.deleteSourceChannels(_streamGuideSource, ids);
        final sync = _db.startSync(_streamGuideSource);
        const batch = 400;
        for (var i = 0; i < rows.length; i += batch) {
          final end = math.min(i + batch, rows.length);
          final slice = rows.sublist(i, end);
          await _db.syncBatch(sync, slice);
          _previewGuideRows(slice);
        }
        stored += rows.length;
        channels += ids.length;
        await _reloadCaches();
        notifyListeners();
      });
    } catch (e) {
      debugPrint('EpgService: stream guide: $e');
      if (stored == 0) return;
    }
    if (stored == 0) return;
    _streamGuideAt = DateTime.now();
    debugPrint('EpgService: stream guide $stored programmes, '
        '$channels channels');
  }

  Future<void> _pullShowGuide() async {
    final channels = showGuideChannels;
    final apply = applyShowGuideLinks;
    if (channels == null || apply == null) return;
    final at = _showGuideAt;
    if (at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 30)) {
      return;
    }
    final live = channels();
    if (live.isEmpty) return;
    final byServer = <String, List<ShowGuideChannel>>{};
    for (final channel in live) {
      final server = channel.server.trim().replaceAll(RegExp(r'/+$'), '');
      if (server.isEmpty) continue;
      (byServer[server] ??= []).add(channel);
    }
    final links = <String, Map<String, String>>{};
    for (final entry in byServer.entries) {
      try {
        final found = await _showGuideFor(entry.key, entry.value);
        for (final link in found.entries) {
          (links[link.key] ??= {}).addAll(link.value);
        }
      } catch (e) {
        debugPrint('EpgService: show guide ${entry.key}: $e');
      }
    }
    if (links.isEmpty) return;
    await apply(links);
    _showGuideAt = DateTime.now();
    await _reloadCaches();
    notifyListeners();
  }

  Future<Map<String, Map<String, String>>> _showGuideFor(
      String server, List<ShowGuideChannel> live) async {
    final liveKeys = <String, List<ShowGuideChannel>>{};
    for (final channel in live) {
      final key = _showGuideKey(channel.name);
      if (key.isEmpty) continue;
      (liveKeys[key] ??= []).add(channel);
    }
    if (liveKeys.isEmpty) return const <String, Map<String, String>>{};
    final url = '$server/output/epg';
    final file = File('${Directory.systemTemp.path}/ag-output-epg.xml');
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url));
      final response =
          await client.send(request).timeout(const Duration(minutes: 3));
      if (response.statusCode != 200) {
        await response.stream.drain<void>();
        throw Exception('HTTP ${response.statusCode}');
      }
      final sink = file.openWrite();
      await response.stream.pipe(sink);
      final names = await parseXmltvInIsolate(
        file.openRead(),
        XmltvParseSetup(
          knownChannelIds: const {'\u0000'},
          sourceUrl: url,
          now: DateTime.now(),
          noTitle: tr('No Title'),
        ),
        onRows: (_) async {},
      );
      final wanted = <String>{};
      final keyOfGuide = <String, String>{};
      for (final entry in names.channelNames.entries) {
        final key = _showGuideKey(entry.value);
        if (!liveKeys.containsKey(key)) continue;
        wanted.add(entry.key);
        keyOfGuide[entry.key] = key;
      }
      if (wanted.isEmpty) return const <String, Map<String, String>>{};
      final episodeCounts = <String, int>{};
      final realCounts = <String, int>{};
      final result = await parseXmltvInIsolate(
        file.openRead(),
        XmltvParseSetup(
          knownChannelIds: wanted,
          sourceUrl: _showGuideSource,
          now: DateTime.now(),
          noTitle: tr('No Title'),
        ),
        onRows: (rows) async {
          for (final row in rows) {
            if (_episodeTitle.hasMatch(row.title)) {
              episodeCounts[row.channelId] =
                  (episodeCounts[row.channelId] ?? 0) + 1;
            }
            final showKey = keyOfGuide[row.channelId];
            if (showKey != null &&
                !guideTitleIsFiller(row.title) &&
                _showGuideKey(row.title) != showKey) {
              realCounts[row.channelId] =
                  (realCounts[row.channelId] ?? 0) + 1;
            }
          }
        },
      );
      for (final entry in names.channelNames.entries) {
        _channelCatalog.putIfAbsent(entry.key, () => entry.value);
        _guidesByShow = null;
        _altGuide.clear();
      }
      debugPrint('EpgService: show guide ${episodeCounts.length} shows '
          'with episode titles (${result.stored} rows seen)');
      final winners = <String>{};
      final links = <String, Map<String, String>>{};
      for (final group in liveKeys.entries) {
        final ids = [
          for (final guide in keyOfGuide.entries)
            if (guide.value == group.key) guide.key
        ];
        String? best;
        var bestCount = 0;
        for (final id in ids) {
          final count = episodeCounts[id] ?? 0;
          if (count > bestCount) {
            best = id;
            bestCount = count;
          }
        }
        String? chosen = best != null && bestCount >= 3 ? best : null;
        if (chosen == null) {
          final station =
              group.value.any((channel) => _stationChannel(channel.name));
          if (station) {
            String? realBest;
            var realBestCount = 0;
            for (final id in ids) {
              final count = realCounts[id] ?? 0;
              if (count > realBestCount) {
                realBest = id;
                realBestCount = count;
              }
            }
            if (realBest != null && realBestCount >= 3) chosen = realBest;
          }
        }
        if (chosen == null) continue;
        winners.add(chosen);
        final episodeWinner = (episodeCounts[chosen] ?? 0) >= 3;
        for (final channel in group.value) {
          if (!episodeWinner && !_stationChannel(channel.name)) continue;
          if (channel.epgId == chosen) continue;
          (links[channel.playlistId] ??= {})[channel.rawId] = chosen;
        }
      }
      if (winners.isEmpty) return links;
      await _db.deleteSourceChannels(_showGuideSource, winners);
      final sync = _db.startSync(_showGuideSource);
      final stored = await parseXmltvInIsolate(
        file.openRead(),
        XmltvParseSetup(
          knownChannelIds: winners,
          sourceUrl: _showGuideSource,
          now: DateTime.now(),
          noTitle: tr('No Title'),
        ),
        onRows: (rows) async {
          await _db.syncBatch(sync, rows);
          _previewGuideRows(rows);
        },
      );
      debugPrint('EpgService: show guide kept ${stored.stored} episode '
          'listings on ${winners.length} channels');
      return links;
    } finally {
      client.close();
      if (file.existsSync()) file.deleteSync();
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _cloudGuideTimer?.cancel();
    _retryTimer?.cancel();
    _guidePreviewNotify?.cancel();
    _soonTimer?.cancel();
    guideRowsLoaded.dispose();
    updating.dispose();
    loadingGuide.dispose();
    super.dispose();
  }
}

final RegExp _episodeTitle = RegExp(
  r'(?:S\s*\d+\s*[. ]\s*E\s*\d+|\b\d{1,2}x\d{1,3}\b)',
  caseSensitive: false,
);

bool guideTitleIsEpisode(String title) => _episodeTitle.hasMatch(title);

bool guideTitleEchoesChannel(String channelName, String title) {
  if (guideTitleIsEpisode(title)) return false;
  final show = _showGuideKey(channelName);
  final got = _showGuideKey(title);
  return show.isNotEmpty && show == got;
}

bool guideTitleIsFiller(String title) {
  final t = title.trim().toLowerCase();
  if (t.isEmpty || t == 'no title') return true;
  if (t.contains('streaming on this service')) return true;
  if (t.contains('placeholder')) return true;
  if (t.contains('no event')) return true;
  if (t.startsWith('episodes of ')) return true;
  if (RegExp(r'\b24\s*/\s*7\b').hasMatch(t) && !_episodeTitle.hasMatch(title)) {
    return true;
  }
  return false;
}

bool _groupIs247(String? group) {
  if (group == null) return false;
  final g = group.trim().toLowerCase();
  return g == '24/7 channels' || g.startsWith('24/7') || g.startsWith('24 / 7');
}

bool guideTitleFitsChannel(String channelName, String title, {String? group}) {
  final trimmed = title.trim();
  final low = trimmed.toLowerCase();
  if (trimmed.isEmpty || low == 'no title') return false;
  if (low.contains('streaming on this service')) return false;
  if (low.contains('placeholder')) return false;
  if (low.contains('no event')) return false;
  if (low.startsWith('episodes of ')) return false;
  if (_episodeTitle.hasMatch(trimmed)) return true;
  final show = bingeShowName(channelName) ??
      (_groupIs247(group) ? channelName.trim() : null);
  if (show == null || show.isEmpty) return true;
  final want = normalizedChannelTokens(show);
  if (want.isEmpty) return true;
  final got = normalizedChannelTokens(trimmed);
  return want.every(got.contains);
}

String? bingeGuideLabel(String name, {String? group}) {
  final show = bingeShowName(name) ??
      (_groupIs247(group) ? name.trim() : null);
  if (show == null || show.isEmpty) return null;
  return '$show 24/7';
}

String? bingeShowName(String name) {
  final trimmed = name.trim();
  if (!RegExp(r'^(?:24\s*/\s*7|cm)\b', caseSensitive: false).hasMatch(trimmed)) {
    return null;
  }
  var show = trimmed.replaceFirst(_showPrefix, '');
  show = show.replaceFirst(RegExp(r'^\|\s*'), '');
  show = show.replaceFirst(_showSuffix, '').trim();
  return show.isEmpty ? null : show;
}
final RegExp _showPrefix =
    RegExp(r'^(?:24\s*/\s*7|cm)\s*:?\s*', caseSensitive: false);
final RegExp _showSuffix = RegExp(r'\s+(?:fhd|hd)$', caseSensitive: false);

String _showGuideKey(String name) {
  var show = name.trim().replaceFirst(_showPrefix, '');
  show = show.replaceFirst(_showSuffix, '');
  return canonicalChannelKey(show);
}

Map<String, List<EpgRow>> _decodeOnNow(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! List) return {};
  final out = <String, List<EpgRow>>{};
  for (final item in decoded) {
    if (item is! Map) continue;
    final id = '${item['c'] ?? ''}';
    final start = item['s'];
    final stop = item['e'];
    final title = '${item['t'] ?? ''}';
    if (id.isEmpty || title.isEmpty || start is! int || stop is! int) continue;
    (out[id] ??= []).add((
      channelId: id,
      startMs: start,
      stopMs: stop,
      title: title,
      description: item['d'] as String?,
    ));
  }
  return out;
}

String _encodeOnNowList(List<Map<String, Object?>> rows) => jsonEncode(rows);

bool _unxzFile(String from, String to) {
  final input = InputFileStream(from);
  final output = OutputFileStream(to);
  try {
    return XZDecoder().decodeStream(input, output);
  } catch (_) {
    return false;
  } finally {
    output.closeSync();
    input.closeSync();
  }
}
