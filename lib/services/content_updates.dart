import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import 'catalog_database.dart';
import 'epg_service.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'playlist_dns.dart';
import 'playlist_wireguard.dart';

class ContentUpdates {
  ContentUpdates._();

  static const channel = MethodChannel('vespertv/content_updates');

  static const budget = Duration(minutes: 8);

  static bool get supported => !kIsWeb && Platform.isAndroid;

  static Future<void> schedule(StorageService storage) async {
    if (!supported) return;
    try {
      await saveNextDue(storage, force: true);
      await channel
          .invokeMethod<void>('schedule', {'on': storage.getContentUpdates()});
    } catch (e) {
      debugPrint('ContentUpdates: scheduler unavailable: $e');
    }
  }

  static Future<void> cancelForMusicOnly() async {
    if (!supported) return;
    try {
      await channel.invokeMethod<void>('schedule', {'on': false});
      debugPrint('ContentUpdates: off while Music only is on');
    } catch (e) {
      debugPrint('ContentUpdates: scheduler unavailable: $e');
    }
  }

  static Future<void> saveNextDue(StorageService storage,
      {bool force = false}) async {
    if (!storage.getContentUpdates()) return;
    await storage.setContentUpdatesNextDue(
        force ? null : ContentDue.next(storage, DateTime.now()));
  }

  static Future<String> diagnostics() async {
    try {
      return await channel.invokeMethod<String>('diagnostics') ??
          'ContentUpdateBg: status unavailable';
    } catch (_) {
      return 'ContentUpdateBg: status unavailable';
    }
  }

  static Future<void> waitForBackgroundRun(StorageService storage,
      {Duration max = const Duration(seconds: 5)}) async {
    if (!supported) return;
    final watch = Stopwatch()..start();
    var waited = false;
    try {
      while (await channel.invokeMethod<bool>('isRunning') == true) {
        waited = true;
        if (watch.elapsed >= max) {
          debugPrint('ContentUpdates: background run still going after '
              '${max.inSeconds} s, starting anyway');
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    } catch (_) {
      return;
    }
    if (!waited) return;
    debugPrint('ContentUpdates: waited ${watch.elapsedMilliseconds} ms for '
        'the background run to stop');

    await storage.reloadPreferences();
  }

  static AppLifecycleListener? _lifecycle;

  static void attachApp({
    required StorageService storage,
    required Future<bool> Function() refreshGuide,
    required Future<(int, int)> Function(bool Function() stop) syncPlaylists,
  }) {
    if (!supported) return;
    channel.setMethodCallHandler((call) async {
      if (call.method != 'runInApp') throw MissingPluginException();
      final started = DateTime.now();
      String? stopReason() =>
          DateTime.now().difference(started) >= budget ? 'time' : null;
      final outcome = await ContentUpdateRunner(
        storage: storage,
        refreshGuide: refreshGuide,
        syncPlaylists: () => syncPlaylists(() => stopReason() != null),
        stopReason: stopReason,
      ).run();
      debugPrint('ContentUpdates: in the app ${outcome.describe()} '
          'took=${DateTime.now().difference(started).inSeconds}s');
      await saveNextDue(storage);
      return outcome.toJson();
    });
    _lifecycle?.dispose();
    _lifecycle = AppLifecycleListener(
        onHide: () => unawaited(saveNextDue(storage).catchError((_) {})));
    unawaited(schedule(storage));
  }
}

class ContentDue {
  ContentDue._();

  static final _overdue = DateTime.fromMillisecondsSinceEpoch(0);

  static DateTime? guide(StorageService storage) {
    final hasGuide =
        storage.getPlaylists().any((p) => p.enabled && p.guideUrls.isNotEmpty);
    if (!hasGuide) return null;
    final last = storage.getEpgLastUpdated();
    return last == null ? _overdue : last.add(guideInterval(storage));
  }

  static const int minGuideMinutes = 180;

  static Duration guideInterval(StorageService storage) {
    final minutes = storage.getRefreshInterval();
    return Duration(
        minutes: minutes < minGuideMinutes ? minGuideMinutes : minutes);
  }

  static Duration earlyFor(Duration interval) {
    final quarter = interval ~/ 4;
    const most = Duration(hours: 3);
    return quarter < most ? quarter : most;
  }

  static Map<String, DateTime> playlists(StorageService storage) => {
        for (final p in storage.getPlaylists())
          if (p.enabled && p.isXtream)
            p.id: storage
                    .getLastFullSyncAt(p.id)
                    ?.add(p.syncInterval - earlyFor(p.syncInterval)) ??
                _overdue,
      };

  static bool guideDue(StorageService storage, DateTime now) =>
      !(guide(storage)?.isAfter(now) ?? true);

  static int playlistsDue(StorageService storage, DateTime now) =>
      playlists(storage).values.where((at) => !at.isAfter(now)).length;

  static DateTime? next(StorageService storage, DateTime now) {
    DateTime? first;
    for (final at in [guide(storage), ...playlists(storage).values]) {
      if (at != null && (first == null || at.isBefore(first))) first = at;
    }
    return first;
  }
}

class ContentUpdateOutcome {
  const ContentUpdateOutcome(this.result,
      {this.guide = 'not_due', this.synced = 0, this.due = 0});

  final String result;

  final String guide;
  final int synced;
  final int due;

  Map<String, Object> toJson() =>
      {'result': result, 'guide': guide, 'synced': synced, 'due': due};

  String describe() => 'result=$result guide=$guide playlists=$synced/$due';
}

class ContentUpdateRunner {
  ContentUpdateRunner({
    required this.storage,
    required this.refreshGuide,
    required this.syncPlaylists,
    this.prepare,
    this.stopReason,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  final StorageService storage;
  final Future<bool> Function() refreshGuide;
  final Future<(int, int)> Function() syncPlaylists;

  final Future<void> Function()? prepare;

  final String? Function()? stopReason;
  final DateTime Function() now;

  bool get _stopped => stopReason?.call() != null;

  Future<ContentUpdateOutcome> run() async {
    final at = now();
    final guideDue = ContentDue.guideDue(storage, at);
    final playlistsDue = ContentDue.playlistsDue(storage, at);
    if (!guideDue && playlistsDue == 0) {
      return const ContentUpdateOutcome('nothing_due');
    }
    await prepare?.call();
    var guide = guideDue ? 'stopped' : 'not_due';
    if (guideDue && !_stopped) {
      final ok = await refreshGuide();
      guide = ok ? 'updated' : (_stopped ? 'stopped' : 'failed');
    }
    var synced = 0, due = playlistsDue;
    if (playlistsDue > 0 && !_stopped) {
      (synced, due) = await syncPlaylists();
    }
    final reason = stopReason?.call();
    return ContentUpdateOutcome(
      reason != null
          ? 'stopped($reason)'
          : guide == 'failed' || synced < due
              ? 'partial'
              : 'ok',
      guide: guide,
      synced: synced,
      due: due,
    );
  }
}

@pragma('vm:entry-point')
void contentUpdateBackgroundMain() {

  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    const bridge = ContentUpdates.channel;
    final started = DateTime.now();

    String? stoppedBy;
    final watch = Timer.periodic(const Duration(seconds: 1), (_) async {
      try {
        stoppedBy ??= await bridge.invokeMethod<String>('stopReason');
      } catch (_) {}
    });
    String? stopReason() =>
        stoppedBy ??
        (DateTime.now().difference(started) >= ContentUpdates.budget
            ? 'time'
            : null);
    PlaylistManager? manager;
    EpgService? epg;
    try {
      final storage = StorageService();
      await storage.init(migrate: false);

      installPlaylistDns(storage);

      await storage.loadWireGuard(migrate: false);
      PlaylistWireGuard.instance.attach(storage);
      await L10n.apply(storage.getLanguage());
      final outcome = await ContentUpdateRunner(
        storage: storage,
        stopReason: stopReason,
        prepare: () async {
          final m = manager = PlaylistManager(storage, CatalogDatabase());
          await m.init();
        },
        refreshGuide: () async {
          final m = manager!;
          final service = epg = EpgService(storage)
            ..catchupDaysProvider = m.catchupDaysByEpgId
            ..beforeRefresh = m.ensureLiveChannelsLoaded
            ..shouldStop = () => stopReason() != null;
          await m.ensureLiveChannelsLoaded();
          return service.refreshOnce(m.epgSources());
        },
        syncPlaylists: () => manager!
            .runDueCatalogSync(stop: () => stopReason() != null, early: true),
      ).run();
      await ContentUpdates.saveNextDue(storage);
      await bridge.invokeMethod<void>('finish', outcome.toJson());
    } catch (e) {
      await bridge.invokeMethod<void>('finish', {
        'result': switch (stopReason()) {
          final String reason => 'stopped($reason)',
          null => 'error(${e.runtimeType})',
        },
      });
    } finally {
      watch.cancel();
      epg?.dispose();
      manager?.dispose();
    }
  }, (error, stack) {},
      zoneSpecification:
          ZoneSpecification(print: (self, parent, zone, line) {}));
}
