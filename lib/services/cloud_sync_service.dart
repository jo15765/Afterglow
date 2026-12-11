import 'dart:async';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../models/playlist_profile.dart';
import 'cloud_sync.dart';
import 'cloud_transfer.dart' show CloudTransfer, VaultKeys;
import 'device_memory_service.dart' show DeviceTypeService;
import 'device_transfer.dart' show TransferException;
import 'dispatcharr.dart' show Dispatcharr;
import 'perf_diagnostics.dart';
import 'play_on_tv/play_on_tv_protocol.dart'
    show PlayOnTvSyncAccess, PlayOnTvSyncKeys;
import '../utils/constants.dart';
import '../utils/desktop_platform.dart' show isAppleTv;
import 'storage_service.dart';
import 'sync_merge.dart'
    show SyncSnapshot, keepSyncListWhenMissing, syncViewerIds;
import 'tuliprox.dart' show Tuliprox;

({String server, String user, String pass})? playlistServerLogin(
    PlaylistProfile p) {
  if (p.mode == 'xtream') {
    final server = p.xtreamServer ?? '';
    final user = p.xtreamUsername ?? '';
    final pass = p.xtreamPassword ?? '';
    if (server.isEmpty || user.isEmpty || pass.isEmpty) return null;
    return (server: server, user: user, pass: pass);
  }
  final u = Uri.tryParse(p.m3uUrl ?? '');
  if (u == null || u.host.isEmpty) return null;
  final user = u.queryParameters['username'] ?? '';
  final pass = u.queryParameters['password'] ?? '';
  if (user.isEmpty || pass.isEmpty) return null;
  return (server: '${u.scheme}://${u.authority}', user: user, pass: pass);
}

enum SyncStatus {

  off,

  on,

  revoked,

  full,

  removed,
}

Future<SyncDeviceLabel> describeSyncDevice() async {
  var app = '';
  try {
    app = (await PackageInfo.fromPlatform()).version;
  } catch (_) {}
  if (isAppleTv) return SyncDeviceLabel(name: 'Apple TV', kind: 'tv', app: app);
  if (Platform.isAndroid) {
    Future<String> prop(String name) async {
      try {
        return '${(await Process.run('getprop', [name])).stdout}'.trim();
      } catch (_) {
        return '';
      }
    }

    final maker = await prop('ro.product.manufacturer');
    final model = await prop('ro.product.model');
    var tv = false;
    try {
      tv = await DeviceTypeService.isTelevision();
    } catch (_) {}
    return SyncDeviceLabel(
        name: syncDeviceName(maker, model,
            fallback: tv ? 'Android TV' : 'Android'),
        kind: tv ? 'tv' : 'phone',
        app: app);
  }
  if (Platform.isIOS) {
    return SyncDeviceLabel(name: 'iPhone / iPad', kind: 'phone', app: app);
  }
  final os = Platform.isWindows
      ? 'Windows'
      : Platform.isMacOS
          ? 'Mac'
          : Platform.isLinux
              ? 'Linux'
              : Platform.operatingSystem;
  var host = '';
  try {
    host = Platform.localHostname.split('.').first;
  } catch (_) {}
  return SyncDeviceLabel(
      name: host.isEmpty || host == 'localhost' ? os : '$os · $host',
      kind: 'computer',
      app: app);
}

@visibleForTesting
String syncDeviceName(String maker, String model, {required String fallback}) {
  maker = maker.trim();
  model = model.trim();
  if (model.isEmpty) return maker.isEmpty ? fallback : maker;
  if (maker.isEmpty || model.toLowerCase().startsWith(maker.toLowerCase())) {
    return model;
  }
  return '${maker[0].toUpperCase()}${maker.substring(1)} $model';
}

class CloudSyncService extends ChangeNotifier {
  CloudSyncService(this._storage, {SyncStore? store}) : _store = store {
    SyncServer.authFor ??= _tuliproxAuth;
  }

  static Future<Map<String, String>> _tuliproxAuth(SyncServer server,
          {bool fresh = false}) =>
      server.tuliprox
          ? Tuliprox.instance
              .syncAuth(server.base, server.user, server.pass, fresh: fresh)
          : Future.value(const <String, String>{});

  final StorageService _storage;
  SyncStore? _store;
  SyncEngine? _engine;

  SyncStatus _status = SyncStatus.off;
  SyncStatus get status => _status;

  DateTime? _lastSync;
  DateTime? get lastSync => _lastSync;

  bool _syncing = false;
  bool get syncing => _syncing;

  bool _restartNeeded = false;
  bool get restartNeeded => _restartNeeded;

  TransferException? _lastError;
  TransferException? get lastError => _lastError;

  SyncServer? _server;
  SyncServer? get server => _server;

  SyncServerRefused? _refusal;
  SyncServerRefused? get serverRefusal => _refusal;
  SyncServerProblem? get serverProblem => _refusal?.problem;

  ({SyncServer from, SyncServerRefused why})? _movedBack;
  ({SyncServer from, SyncServerRefused why})? get movedBack => _movedBack;

  ({SyncServer? server})? _follow;

  ({List<int> secret, String? deviceId, SyncServer? server})? _refused;

  bool get canListDevices =>
      _status == SyncStatus.on ||
      (_status == SyncStatus.full && _refused != null);

  @visibleForTesting
  static Future<SyncDeviceLabel> Function() describe = describeSyncDevice;

  Future<SyncDeviceLabel?>? _label;
  Future<String?> _deviceLabel() async {
    final base = await (_label ??= describe()
        .then<SyncDeviceLabel?>((l) => l)
        .catchError((Object _) => null));
    if (base == null) return null;
    final play = playOnTvLabel?.call();
    return (play == null
            ? base
            : base.withPlayOnTv(
                playId: play.id,
                lanHost: play.host,
                lanPort: play.port,
                features: play.features))
        .encode();
  }

  static ({String id, String? host, int? port, List<String> features})?
      Function()? playOnTvLabel;

  Future<String?> deviceName() async {
    final base = await (_label ??= describe()
        .then<SyncDeviceLabel?>((l) => l)
        .catchError((Object _) => null));
    return base?.name;
  }

  Future<void> refreshPlayOnTvLabel() async {
    if (_status != SyncStatus.on || _syncing) return;
    final engine = _engine;
    final label = await _deviceLabel();
    if (engine == null || label == null || engine.deviceLabel == label) return;
    try {
      await syncNow(pushLocal: false);
    } catch (e) {
      debugPrint('Sync: label update failed ($e)');
    }
  }

  ({List<int> secret, PlayOnTvSyncKeys keys, VaultKeys vault})? _playKeys;

  Future<PlayOnTvSyncAccess?> playOnTvAccess() async {
    if (_status != SyncStatus.on) return null;
    final state = await (await _ensureEngine()).store.load();
    final deviceId = state?.deviceId;
    if (state == null || deviceId == null) return null;
    var cached = _playKeys;
    if (cached == null || !listEquals(cached.secret, state.secret)) {
      cached = _playKeys = (
        secret: List<int>.of(state.secret),
        keys: await PlayOnTvSyncKeys.fromSecret(state.secret),
        vault: await VaultKeys.fromMaster(state.secret),
      );
    }
    return PlayOnTvSyncAccess(
        syncId: cached.vault.id,
        token: cached.vault.token,
        deviceId: deviceId,
        keys: cached.keys,
        relayRoot: state.server == null ? SyncServer.relayRoot : null);
  }

  Future<SyncEngine> _ensureEngine() async {
    final existing = _engine;
    if (existing != null) return existing;
    _store ??= FileSyncStore(
        '${(await getApplicationSupportDirectory()).path}/cloud_sync.json');
    return _engine = SyncEngine(_store!, _StorageSyncData(_storage),
        newestFirst: isHistoryKey,
        keepWhenMissing: (key) {
          final viewers = {
            AppConstants.mainViewerId,
            for (final p in _storage.getViewerProfiles()) p.id,
          };
          return keepHistoryWhenMissing(key, viewers) ||
              keepSyncListWhenMissing(key, viewers);
        },
        keepWhenServerMissing: (key, server) =>
            keepSyncListWhenMissing(key, syncViewerIds(server)));
  }

  Future<void> init() async {
    final engine = await _ensureEngine();
    final state = await engine.store.load();
    _status = state == null ? SyncStatus.off : SyncStatus.on;
    _lastSync = state?.lastSync;
    _server = state?.server;
    notifyListeners();
  }

  Future<List<SyncServer>> tuliproxHomes() async {
    final logins = [
      for (final p in _storage.getPlaylists())
        if (playlistServerLogin(p) case final login?) login,
    ];
    final homes = await Tuliprox.instance.syncHomes(logins);
    return [
      for (final h in homes)
        SyncServer(h.root,
            tuliprox: true, base: h.base, user: h.user, pass: h.pass),
    ];
  }

  SyncServer? dispatcharrHome() {
    final login = Dispatcharr.instance.login.value;
    if (login == null) return null;
    return SyncServer.dispatcharrAt(login.server,
        apiKey: login.apiKey, user: login.username);
  }

  Future<void> moveTo(SyncServer? target) async {
    if (_status != SyncStatus.on) return;
    final engine = await _ensureEngine();
    final state = await engine.store.load();
    if (state == null || state.server == target) return;
    final probe = await SyncClient.forSecret(state.secret, server: target);
    try {
      try {
        await probe.fetch();
      } on SyncMoved {

      }
      await probe.checkRoomFor(state.base ?? SyncSnapshot.empty);
    } finally {
      probe.close();
    }
    await _storage.setSyncHome(await engine.homeNote(target));

    await _syncOnce();
    if (_status != SyncStatus.on) return;
    await engine.switchTo(target, follow: false);
    _server = target;
    _refusal = null;
    _movedBack = null;
    notifyListeners();
    await _syncOnce();
  }

  Future<int> _moveBackFrom(SyncServer from, SyncServerRefused why) async {
    final engine = await _ensureEngine();
    final state = await engine.store.load();
    if (state == null || state.server != from) return 0;
    debugPrint('Sync: the sync outgrew $from ($why): back to Afterglow TV\'s '
        'server');
    await _storage.setSyncHome(await engine.homeNote(null));
    final client = await SyncClient.forSecret(state.secret, server: from);
    try {
      await client.markMoved(null);
    } catch (e) {

      debugPrint('Sync: couldn\'t leave the note on $from ($e)');
    } finally {
      client.close();
    }
    await engine.switchTo(null, follow: false);
    _server = null;
    _refusal = null;
    _movedBack = (from: from, why: why);
    notifyListeners();
    return await _syncOnce() ?? 0;
  }

  Future<void> setUp() async {
    final engine = await _ensureEngine();
    await engine.start(newSyncSecret());
    _status = SyncStatus.on;
    await syncNow();
  }

  Future<void> joinWithLinkCode(String code) async {
    final link = await downloadSyncLink(code);
    await _join(link.secret, server: link.server);
  }

  Future<bool> joinWithRecoveryCode(String code) async {
    final secret = parseSyncRecoveryCode(code);
    if (secret == null) return false;
    await _join(secret);
    return true;
  }

  Future<void> _join(List<int> secret, {SyncServer? server}) async {
    final engine = await _ensureEngine();
    server ??= await _tuliproxHolding(secret);
    await engine.start(secret, server: server);
    _server = server;
    _refusal = null;
    _status = SyncStatus.on;
    await syncNow();
    if (_status == SyncStatus.full) {
      throw const SyncDeviceLimit(kSyncMaxDevices);
    }
  }

  Future<SyncDeviceSlots> devices() async {
    final who = await _devicesAccess();
    if (who == null) return const SyncDeviceSlots(kSyncMaxDevices, []);
    final label = await _deviceLabel();
    final client = await SyncClient.forSecret(who.secret,
        deviceId: who.deviceId,
        label: _status == SyncStatus.on ? label : null,
        server: who.server);
    try {
      return await client.devices();
    } on SyncRevoked {
      await _onRevokedOutsideSync();
      return const SyncDeviceSlots(kSyncMaxDevices, []);
    } finally {
      client.close();
    }
  }

  Future<void> removeDevice(String slot) async {
    final who = await _devicesAccess();
    if (who == null) return;
    final client = await SyncClient.forSecret(who.secret, server: who.server);
    try {
      await client.removeDevice(slot);
      debugPrint('Sync: removed a device from this sync');
    } on SyncRevoked {
      await _onRevokedOutsideSync();
    } finally {
      client.close();
    }
  }

  Future<void> joinAgain() async {
    final refused = _refused;
    if (refused == null) return;
    await _join(refused.secret, server: refused.server);
  }

  Future<SyncServer?> _tuliproxHolding(List<int> secret) async {
    try {
      for (final home in [
        ...await tuliproxHomes(),
        if (dispatcharrHome() case final d?) d,
      ]) {
        final client = await SyncClient.forSecret(secret, server: home);
        try {
          if ((await client.fetch()).version > 0) return home;
        } catch (_) {

        } finally {
          client.close();
        }
      }
    } catch (e) {
      debugPrint('Sync: no Tuliprox looked at ($e)');
    }
    return null;
  }

  Future<({List<int> secret, String? deviceId, SyncServer? server})?>
      _devicesAccess() async {
    if (_status == SyncStatus.full) return _refused;
    if (_status != SyncStatus.on) return null;
    final state = await (await _ensureEngine()).store.load();
    return state == null
        ? null
        : (
            secret: state.secret,
            deviceId: state.deviceId,
            server: state.server
          );
  }

  Future<void> _onRevokedOutsideSync() async {
    if (_status != SyncStatus.on) return;
    await (await _ensureEngine()).stop();
    _status = SyncStatus.revoked;
    notifyListeners();
  }

  Future<CloudTransfer?> createLinkCode() async {
    final state = await (await _ensureEngine()).store.load();
    if (state == null) return null;
    return uploadSyncLink(state.secret, server: state.server);
  }

  Future<String?> recoveryCode() async {
    final state = await (await _ensureEngine()).store.load();
    return state == null ? null : syncRecoveryCode(state.secret);
  }

  Future<String> resetCode() async {
    final engine = await _ensureEngine();
    final old = await engine.store.load();
    if (old != null) {
      final client = await SyncClient.forSecret(old.secret,
          deviceId: old.deviceId, server: old.server);
      try {
        await client.revoke();
      } finally {
        client.close();
      }
    }
    final secret = newSyncSecret();
    await engine.start(secret, deviceId: old?.deviceId);
    _server = null;
    _refusal = null;
    _status = SyncStatus.on;
    await syncNow();
    final home = old?.server;
    if (home != null && _status == SyncStatus.on) {
      try {
        await moveTo(home);
      } catch (e) {
        debugPrint('Sync: the new code stays on Afterglow TV\'s server ($e)');
      }
    }
    return syncRecoveryCode(secret);
  }

  Future<void> stop() async {
    await (await _ensureEngine()).stop(leave: true);
    _status = SyncStatus.off;
    _server = null;
    _refusal = null;
    _movedBack = null;
    _lastSync = null;
    _restartNeeded = false;
    _lastError = null;
    notifyListeners();
  }

  Future<int> syncNow({bool pushLocal = true}) async {
    final pulled = await _syncOnce(pushLocal: pushLocal);
    if (pulled == null) return _afterRefusal(pushLocal);
    final engine = await _ensureEngine();
    try {

      final moved = await engine.movedElsewhere();
      if (moved != null) {
        await engine.switchTo(moved.server, follow: true);
        _server = moved.server;
        notifyListeners();
        return pulled + (await _syncOnce(pushLocal: pushLocal) ?? 0);
      }
      if (_server != null) unawaited(engine.keepRelayCopy());
    } catch (e) {
      debugPrint('Sync: couldn\'t follow the sync ($e)');
    }
    return pulled;
  }

  Future<int> _afterRefusal(bool pushLocal) async {
    final follow = _follow;
    _follow = null;
    try {
      if (follow != null) {
        await (await _ensureEngine()).switchTo(follow.server, follow: true);
        _server = follow.server;
        _refusal = null;
        notifyListeners();
        return await _syncOnce(pushLocal: pushLocal) ?? 0;
      }
      final from = _server;
      final why = _refusal;
      if (pushLocal &&
          from != null &&
          from.dispatcharr &&
          why != null &&
          (why.problem == SyncServerProblem.tooBig ||
              why.problem == SyncServerProblem.full)) {
        return await _moveBackFrom(from, why);
      }
    } catch (e) {
      debugPrint('Sync: couldn\'t move the sync ($e)');
    }
    return 0;
  }

  Future<int?> _syncOnce({bool pushLocal = true}) async {
    if (_status != SyncStatus.on) return null;
    final engine = await _ensureEngine();
    _syncing = true;
    _lastAttempt = DateTime.now();
    notifyListeners();
    final watch = Stopwatch()..start();
    try {
      engine.deviceLabel = await _deviceLabel();

      final result = await PerfDiagnostics.task(
          'sync',
          () => engine.sync(
              pushLocal: pushLocal,
              applyNow: (key) =>
                  !_appLoaded ||
                  _isFileKey(key) ||
                  StorageService.isLiveSyncKey(key)));
      _lastError = null;
      _refusal = null;
      _lastSync = DateTime.now();
      _refused = null;
      if (result == null) return null;
      _restartNeeded = _appLoaded && result.deferred > 0;
      debugPrint('Sync: ${result.pulled} in, ${result.deferred} held, '
          '${result.pushed ? 'pushed ${(result.bytes / 1024).round()} KB' : result.pushLater ? 'nothing new, own changes go up after launch' : 'nothing pushed'}'
          '${result.busy ? ', busy (retry later)' : ''}, '
          '${watch.elapsedMilliseconds} ms');
      if (_appLoaded && result.applied.isNotEmpty) {
        onApplied?.call(result.applied);
      }
      return result.pulled;
    } on SyncRevoked {
      debugPrint('Sync: code was reset on another device');
      await engine.stop();
      _status = SyncStatus.revoked;
      return null;
    } on SyncDeviceLimit catch (e) {
      debugPrint('Sync: refused, the sync already has ${e.max} devices');
      final state = await engine.store.load();
      _refused = state == null
          ? null
          : (
              secret: state.secret,
              deviceId: state.deviceId,
              server: state.server
            );
      await engine.stop();
      _status = SyncStatus.full;
      return null;
    } on SyncRemoved {
      debugPrint('Sync: removed on another device');
      await engine.stop();
      _status = SyncStatus.removed;
      _refused = null;
      return null;
    } on TransferException catch (e) {
      debugPrint('Sync: failed (${e.kind.name}) after '
          '${watch.elapsedMilliseconds} ms');
      _lastError = e;
      return null;
    } on SyncServerRefused catch (e) {
      debugPrint('Sync: ${_server ?? 'the server'} refused it ($e)');
      _refusal = e;
      return null;
    } on SyncMoved catch (e) {
      debugPrint('Sync: the copy on ${_server ?? 'the server'} says the sync '
          'moved to ${e.server ?? 'Afterglow TV\'s server'}');
      _follow = (server: e.server);
      return null;
    } on SyncConflict {

      debugPrint('Sync: lost the race 3 times, later');
      return null;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  static const coldBudget = Duration(seconds: 4);

  static const _every = Duration(minutes: 5);

  static const _changeEvery = Duration(minutes: 2);

  bool _appLoaded = false;
  DateTime? _lastAttempt;
  Timer? _periodic;
  Timer? _changeTimer;

  void Function(Set<String> keys)? onApplied;

  Future<void> syncBeforeLoad() async {
    if (_status != SyncStatus.on) return;
    await syncNow(pushLocal: false).timeout(coldBudget, onTimeout: () => 0);
  }

  Future<void> applyHeldBeforeLoad() async {
    final engine = await _ensureEngine();
    final store = engine.store;
    if (store is FileSyncStore && !store.hasHeld()) return;
    final watch = Stopwatch()..start();
    await init();
    if (_status != SyncStatus.on) return;
    final result = await engine.applyHeld();
    if (store is FileSyncStore) store.markChecked();
    debugPrint('Sync: launch wrote ${result?.pulled ?? 0} held settings '
        'from this device\'s sync file, ${watch.elapsedMilliseconds} ms');
  }

  Future<void> initAndPullAfterLaunch() async {
    await init();
    if (_status != SyncStatus.on) return;
    _appLoaded = true;
    await syncNow(pushLocal: false);
  }

  Future<void> pushPending() async {
    if (_status != SyncStatus.on) return;
    final engine = await _ensureEngine();
    if (await PerfDiagnostics.task('sync', engine.hasLocalChanges)) {
      await syncNow();
    }
  }

  void startAutomatic() {
    _appLoaded = true;
    _periodic?.cancel();
    _periodic = Timer.periodic(_every, (_) {
      if (onScreen()) unawaited(syncNow());
    });
  }

  @visibleForTesting
  static bool Function() onScreen = _onScreen;

  static bool _onScreen() {
    try {
      final state = SchedulerBinding.instance.lifecycleState;
      return state == null ||
          state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
    } catch (_) {
      return true;
    }
  }

  void onResumed() {
    final last = _lastAttempt;
    if (last != null && DateTime.now().difference(last) < _changeEvery) {
      return;
    }
    unawaited(syncNow());
  }

  void noteLocalChange() {
    if (_status != SyncStatus.on || _changeTimer != null) return;
    final last = _lastAttempt;
    final wait = last == null
        ? const Duration(seconds: 10)
        : _changeEvery - DateTime.now().difference(last);
    _changeTimer =
        Timer(wait.isNegative ? const Duration(seconds: 10) : wait, () async {
      _changeTimer = null;

      if (!onScreen()) return;
      final engine = await _ensureEngine();
      if (await engine.hasLocalChanges()) await syncNow();
    });
  }

  @override
  void dispose() {
    _periodic?.cancel();
    _changeTimer?.cancel();
    super.dispose();
  }
}

const _filePrefix = 'file:';

bool _isFileKey(String key) => key.startsWith(_filePrefix);

bool keepHistoryWhenMissing(String key, Set<String> viewerIds) {
  if (!_isFileKey(key)) return false;
  final name = key.substring(_filePrefix.length);
  const viewerPrefix = 'recently_played_vp_';
  return !name.startsWith(viewerPrefix) ||
      viewerIds.contains(name.substring(viewerPrefix.length));
}

bool isHistoryKey(String key) =>
    _isFileKey(key) ||
    key.startsWith(AppConstants.keyArchiveHistory) ||
    key.startsWith(AppConstants.keyVesperWatchList);

class _StorageSyncData implements SyncData {
  _StorageSyncData(this.storage);
  final StorageService storage;

  @override
  Future<Map<String, Object?>> exportForSync() async => {
        ...storage.exportForSync(),
        for (final e in (await storage.recentlyPlayedFiles()).entries)
          '$_filePrefix${e.key}': {'t': 's', 'v': e.value},
      };

  @override
  Future<void> applySyncChanges(
      Map<String, Object?> changed, Set<String> removed) async {
    String? file(String key) {
      final name = key.substring(_filePrefix.length);
      return StorageService.isRecentlyPlayedFile(name) ? name : null;
    }

    for (final e in changed.entries) {
      if (!_isFileKey(e.key)) continue;
      final name = file(e.key);
      final v = e.value is Map ? (e.value as Map)['v'] : null;
      if (name != null && v is String) await storage.writeCacheFile(name, v);
    }
    for (final key in removed.where(_isFileKey)) {
      final name = file(key);
      if (name != null) await storage.deleteCacheFile(name);
    }
    await storage.applySyncChanges({
      for (final e in changed.entries)
        if (!_isFileKey(e.key)) e.key: e.value
    }, removed.where((k) => !_isFileKey(k)).toSet());
  }
}
