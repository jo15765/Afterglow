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

/// A playlist's server login: Xtream's, or an M3U link's `username` /
/// `password` (Tuliprox's `get.php`). Null = none.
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

/// What Settings > Sync shows (dev-notes/cloud-sync.md).
enum SyncStatus {
  /// This device doesn't sync.
  off,

  /// Linked; [CloudSyncService.lastSync] says when it last worked.
  on,

  /// The sync code was reset on another device: link this one again.
  revoked,

  /// The sync already has [kSyncMaxDevices] devices, so this one was
  /// refused (joining, or its slot expired after 30 days unused). It
  /// doesn't sync; one of the others must stop syncing first, or it
  /// removes one in Devices on this sync ([CloudSyncService.canListDevices]).
  full,

  /// Another device removed this one in Devices on this sync: link it
  /// again to sync.
  removed,
}

/// This device as Devices on this sync shows it: the model on Android,
/// the computer's name, else the kind of device.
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

/// "onn" + "onn 4K Pro Streaming Device" -> the model alone; a model
/// without its maker gets it in front ("Homatics Box R 4K Plus").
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

/// The app's cloud sync: owns the [SyncEngine], keeps its state in the
/// support folder, and is what the Settings > Sync screen calls. Every
/// action throws [TransferException] when the relay can't be reached
/// (same errors and messages as Transfer).
///
/// When to sync (start, resume, after changes, every 5 minutes) and
/// applying other devices' changes to the running app are wired by the
/// app, not the screen.
class CloudSyncService extends ChangeNotifier {
  CloudSyncService(this._storage, {SyncStore? store}) : _store = store {
    SyncServer.authFor ??= _tuliproxAuth;
  }

  /// A sync kept on a Tuliprox signs in as its playlist user.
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

  /// Settings from other devices waiting for the next launch (playlists,
  /// Media Hub sources...): the Sync screen offers Restart now.
  bool _restartNeeded = false;
  bool get restartNeeded => _restartNeeded;

  /// The last sync's error, cleared by the next success.
  TransferException? _lastError;
  TransferException? get lastError => _lastError;

  /// Where this device's sync lives: null = VesperTV's server, else the
  /// viewer's Tuliprox ([moveTo]).
  SyncServer? _server;
  SyncServer? get server => _server;

  /// Why the sync's Tuliprox or Dispatcharr refused the last sync (sync
  /// turned off / not there, sign-in refused, out of room, too big);
  /// cleared by the next success. Settings offers to move the sync back to
  /// VesperTV's server.
  SyncServerRefused? _refusal;
  SyncServerRefused? get serverRefusal => _refusal;
  SyncServerProblem? get serverProblem => _refusal?.problem;

  /// The sync outgrew the Dispatcharr it was kept on and moved back to
  /// VesperTV's server on its own (until the app closes or the sync moves
  /// again): Settings says so.
  ({SyncServer from, SyncServerRefused why})? _movedBack;
  ({SyncServer from, SyncServerRefused why})? get movedBack => _movedBack;

  /// The copy this device synced with said the sync moved ([SyncMoved]):
  /// [syncNow] follows it.
  ({SyncServer? server})? _follow;

  /// The sync that refused this device for the limit (memory only, until
  /// the app closes): Devices on this sync can still list it and make
  /// room, then [joinAgain].
  ({List<int> secret, String? deviceId, SyncServer? server})? _refused;

  /// Whether Settings can show Devices on this sync.
  bool get canListDevices =>
      _status == SyncStatus.on ||
      (_status == SyncStatus.full && _refused != null);

  /// Tests: what [describeSyncDevice] gives.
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

  /// Play on TV's part of this device's label while it listens (its id and
  /// Wi-Fi address), set by PlayOnTv; null = nothing to add.
  static ({String id, String? host, int? port, List<String> features})?
      Function()? playOnTvLabel;

  /// This device's name as Devices on this sync shows it (Play on TV's
  /// notices); null until known.
  Future<String?> deviceName() async {
    final base = await (_label ??= describe()
        .then<SyncDeviceLabel?>((l) => l)
        .catchError((Object _) => null));
    return base?.name;
  }

  /// Play on TV started or stopped listening: when this device's label
  /// changed (its Wi-Fi address), one light sync takes it to the relay now
  /// instead of at the next 5-minute sync (a 304 when nothing else changed).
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

  /// Play on TV: this device's place on its sync (null = not syncing), with
  /// the keys every device of the sync derives from its secret. The relay
  /// path only when the sync lives on VesperTV's relay.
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

  /// Reads the saved state; call once at startup.
  Future<void> init() async {
    final engine = await _ensureEngine();
    final state = await engine.store.load();
    _status = state == null ? SyncStatus.off : SyncStatus.on;
    _lastSync = state?.lastSync;
    _server = state?.server;
    notifyListeners();
  }

  /// The Tuliprox servers this device's playlists can keep the sync on
  /// (Tuliprox 3.3.215+ with Vesper sync on for that playlist user), one
  /// per server. Signs those playlist users in to the Player API.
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

  /// The Dispatcharr signed in at Settings > Dispatcharr, as a place for
  /// the sync (its App Data, Dispatcharr 0.33+); null = none signed in.
  /// Nothing is asked of the server here: [moveTo] checks it.
  SyncServer? dispatcharrHome() {
    final login = Dispatcharr.instance.login.value;
    if (login == null) return null;
    return SyncServer.dispatcharrAt(login.server,
        apiKey: login.apiKey, user: login.username);
  }

  /// Keeps the sync on [target] from now on: a Tuliprox from
  /// [tuliproxHomes] or the [dispatcharrHome] (no device limit), or null =
  /// back to VesperTV's server. A Dispatcharr is refused
  /// ([SyncServerProblem.tooBig] / [SyncServerProblem.full]) when the sync
  /// doesn't fit in what it keeps for one app. [target] is checked first (throws [TransferException] /
  /// [SyncServerRefused], nothing changed). Then this device writes the
  /// note that sends the others there ([AppConstants.keySyncHome]) into the
  /// old copy, moves, and uploads everything there; the other devices
  /// follow at their next sync ([syncNow]). Everything keeps syncing, every
  /// playlist (Tuliprox or not): the server only holds the sealed data.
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
        // An old copy there that moved away: this device replaces it.
      }
      await probe.checkRoomFor(state.base ?? SyncSnapshot.empty);
    } finally {
      probe.close();
    }
    await _storage.setSyncHome(await engine.homeNote(target));
    // The old copy tells the other devices. One that can't take it (a
    // Tuliprox that turned sync off) is left: its devices are refused too
    // and move back the same way.
    await _syncOnce();
    if (_status != SyncStatus.on) return;
    await engine.switchTo(target, follow: false);
    _server = target;
    _refusal = null;
    _movedBack = null;
    notifyListeners();
    await _syncOnce();
  }

  /// The sync grew past what the Dispatcharr [from] keeps for one app (or
  /// what's left of its user's total): back to VesperTV's server, on its
  /// own. The note to the others goes into the relay copy (like [moveTo])
  /// and into the Dispatcharr copy ([SyncClient.markMoved]), so devices that
  /// only read follow too.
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
      // Devices still there hit the same limit at their next upload.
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

  /// First device: a new sync from this device's data.
  Future<void> setUp() async {
    final engine = await _ensureEngine();
    await engine.start(newSyncSecret());
    _status = SyncStatus.on;
    await syncNow();
  }

  /// Joins the sync a 16-digit link code points to (shown on a linked
  /// device). Throws [TransferException] (`notFound` = wrong or expired).
  Future<void> joinWithLinkCode(String code) async {
    final link = await downloadSyncLink(code);
    await _join(link.secret, server: link.server);
  }

  /// Joins with a recovery code. False when the code isn't valid (typo);
  /// a valid code whose sync was deleted after 3 months unused starts a
  /// new one from this device.
  Future<bool> joinWithRecoveryCode(String code) async {
    final secret = parseSyncRecoveryCode(code);
    if (secret == null) return false;
    await _join(secret);
    return true;
  }

  /// Throws [SyncDeviceLimit] when the sync already has its devices
  /// (nothing is kept on this device then). [server]: where a link code
  /// says the sync lives; else a Tuliprox of this device's playlists that
  /// holds it, else VesperTV's server (whose old copy may send this device
  /// on: [syncNow]).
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

  /// Devices on this sync: its places, most recently seen first, with the
  /// names the devices sealed. Throws [TransferException].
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

  /// Frees another device's place ([SyncDeviceSlot.id]): it stops syncing
  /// at its next sync. Throws [TransferException].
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

  /// Joins the sync that refused this device again, once a place is free.
  /// Throws [SyncDeviceLimit] when it's still full.
  Future<void> joinAgain() async {
    final refused = _refused;
    if (refused == null) return;
    await _join(refused.secret, server: refused.server);
  }

  /// A Tuliprox of this device's playlists, or its Dispatcharr, that already
  /// holds the sync of [secret] (a recovery code typed on a device that has
  /// the playlist / the Dispatcharr sign-in).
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
          // Not there, or not now: the next one.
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

  /// A 16-digit code (10 minutes) for linking another device; null when
  /// this device doesn't sync.
  Future<CloudTransfer?> createLinkCode() async {
    final state = await (await _ensureEngine()).store.load();
    if (state == null) return null;
    return uploadSyncLink(state.secret, server: state.server);
  }

  /// The recovery code ("ABCD-EFGH-…"); null when not syncing. The screen
  /// asks for the profile PIN first when one is set.
  Future<String?> recoveryCode() async {
    final state = await (await _ensureEngine()).store.load();
    return state == null ? null : syncRecoveryCode(state.secret);
  }

  /// Reset sync code: a new secret holds the data from now on. The old
  /// one's encrypted data and device slots are removed from the server
  /// (only a small "reset" marker stays 30 days, so devices still on it
  /// stop and must be linked again). Returns the new recovery code.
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

  /// Stops syncing on this device and frees its slot on the server; its
  /// data stays, the other devices keep syncing.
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

  /// One sync now. Returns how many settings changed here from other
  /// devices (0 when not syncing or on error; see [lastError]).
  /// [pushLocal]: see [SyncEngine.sync] (false only before the services
  /// load, [syncBeforeLoad]).
  Future<int> syncNow({bool pushLocal = true}) async {
    final pulled = await _syncOnce(pushLocal: pushLocal);
    if (pulled == null) return _afterRefusal(pushLocal);
    final engine = await _ensureEngine();
    try {
      // Another device moved the sync (to a Tuliprox, or back): follow it.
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

  /// After a sync that didn't go through: follows a copy that says the sync
  /// moved, or takes the sync off a Dispatcharr it outgrew (live syncs
  /// only: the launch's pull leaves it to the next one).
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

  /// One sync where the sync lives now; null when not syncing or on error
  /// ([lastError], [serverProblem], [status]).
  Future<int?> _syncOnce({bool pushLocal = true}) async {
    if (_status != SyncStatus.on) return null;
    final engine = await _ensureEngine();
    _syncing = true;
    _lastAttempt = DateTime.now();
    notifyListeners();
    final watch = Stopwatch()..start();
    try {
      engine.deviceLabel = await _deviceLabel();
      // Checked per key when the merge decides, so a sync that started
      // before the services loaded still holds what they now own.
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
      // Three uploads lost the race in a row: next sync tries again.
      debugPrint('Sync: lost the race 3 times, later');
      return null;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  // ------------------------------------------------------------- lifecycle

  /// How long the splash waits for the sync before the services load.
  static const coldBudget = Duration(seconds: 4);

  /// Sync on its own every this long while the app is open.
  static const _every = Duration(minutes: 5);

  /// Changes noticed by [noteLocalChange] go up at most this often (watch
  /// positions change every few seconds while playing).
  static const _changeEvery = Duration(minutes: 2);

  bool _appLoaded = false;
  DateTime? _lastAttempt;
  Timer? _periodic;
  Timer? _changeTimer;

  /// Called with the keys a live sync wrote, so the app can reload what
  /// holds them (favourites, hidden groups, positions, palette).
  void Function(Set<String> keys)? onApplied;

  /// The sync before the services load (they read storage once): every
  /// key may be written here. Waits at most [coldBudget]; a slower sync
  /// keeps going and holds what the services own from then on.
  /// Pull only: this device's own changes wait for [pushPending].
  Future<void> syncBeforeLoad() async {
    if (_status != SyncStatus.on) return;
    await syncNow(pushLocal: false).timeout(coldBudget, onTimeout: () => 0);
  }

  /// Every launch, before the services load: writes what earlier syncs
  /// held for a launch (playlists, settings, editor changes; everything
  /// after a join that remapped ids) from this device's own sync file, no
  /// network ([SyncEngine.applyHeld]). With Fast startup nothing else did
  /// since 1.0.71, so those never arrived. Costs one file check when
  /// nothing is held ([FileSyncStore.hasHeld]).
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

  /// Fast startup: the launch doesn't wait for the server (the state file
  /// + the round trip cost ~1.8 s of every cold launch on the Homatics,
  /// owner 2026-11-19). Called once the services are loaded and [onApplied]
  /// is set: like the 5-minute sync, live-safe keys (favourites, hidden
  /// groups, positions, palette) apply now, the rest at the next launch.
  Future<void> initAndPullAfterLaunch() async {
    await init();
    if (_status != SyncStatus.on) return;
    _appLoaded = true;
    await syncNow(pushLocal: false);
  }

  /// After the launch (main.dart, past StartupQuiet): sends what
  /// [syncBeforeLoad] left pending, if anything.
  Future<void> pushPending() async {
    if (_status != SyncStatus.on) return;
    final engine = await _ensureEngine();
    if (await PerfDiagnostics.task('sync', engine.hasLocalChanges)) {
      await syncNow();
    }
  }

  /// The services are up: from now on only live-safe keys are written,
  /// and sync runs on a timer, on resume and after changes.
  void startAutomatic() {
    _appLoaded = true;
    _periodic?.cancel();
    _periodic = Timer.periodic(_every, (_) {
      if (onScreen()) unawaited(syncNow());
    });
  }

  /// Whether VesperTV is on screen. In the background Android cuts an
  /// app's network (`blocked=APP_BACKGROUND`, owner's Xiaomi 2026-12-01):
  /// every timed sync there failed in ~150 ms and left "Couldn't reach..."
  /// on the Sync page (most of the 1,200 quick failures in saved logs).
  /// Coming back syncs anyway ([onResumed]). Tests replace it.
  @visibleForTesting
  static bool Function() onScreen = _onScreen;

  static bool _onScreen() {
    try {
      final state = SchedulerBinding.instance.lifecycleState;
      return state == null ||
          state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
    } catch (_) {
      return true; // No binding (tests).
    }
  }

  /// The app came back to the screen.
  void onResumed() {
    final last = _lastAttempt;
    if (last != null && DateTime.now().difference(last) < _changeEvery) {
      return;
    }
    unawaited(syncNow());
  }

  /// Something the user owns may have changed (favourites, positions…):
  /// syncs within [_changeEvery] if it really differs from the server's.
  void noteLocalChange() {
    if (_status != SyncStatus.on || _changeTimer != null) return;
    final last = _lastAttempt;
    final wait = last == null
        ? const Duration(seconds: 10)
        : _changeEvery - DateTime.now().difference(last);
    _changeTimer =
        Timer(wait.isNegative ? const Duration(seconds: 10) : wait, () async {
      _changeTimer = null;
      // Left the app meanwhile: coming back syncs it ([onResumed]).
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

/// Sync keys for files rather than prefs: `file:<cache name>`. Only the
/// Continue Watching histories (re-read by `PlaybackService.reloadForViewer`).
const _filePrefix = 'file:';

bool _isFileKey(String key) => key.startsWith(_filePrefix);

/// A Continue Watching file missing here is "unknown" (Android emptied the
/// cache folder: sync writes it back) only while its viewer still exists;
/// a deleted profile's file is a real removal, or the profile's history
/// would come back and stay on the server for good.
bool keepHistoryWhenMissing(String key, Set<String> viewerIds) {
  if (!_isFileKey(key)) return false;
  final name = key.substring(_filePrefix.length);
  const viewerPrefix = 'recently_played_vp_';
  return !name.startsWith(viewerPrefix) ||
      viewerIds.contains(name.substring(viewerPrefix.length));
}

/// Newest-first lists: Continue Watching, Media Hub Recently watched and the
/// watch list.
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
