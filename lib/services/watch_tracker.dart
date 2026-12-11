import 'dart:async';

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/channel.dart';
import 'archive_discovery_service.dart';
import 'archive_service.dart';
import 'tracker_api.dart';
import 'tracker_sync.dart';

class WatchTracker {
  WatchTracker._();
  static final instance = WatchTracker._();

  ArchiveService? _service;
  TrackerApi _api = TrackerApi();

  void attach(ArchiveService service,
      {TrackerApi? api,
      String? Function()? tmdbKey,
      ArchiveDiscoveryService? lookup}) {
    _service = service;
    if (api != null) _api = api;
    _tmdbKey = tmdbKey;
    if (lookup != null) _lookup = lookup;
  }

  String? Function()? _tmdbKey;
  ArchiveDiscoveryService? _lookup;

  final Map<String, String?> _lookedUp = {};

  final Map<String, TrackedItem> _items = {};

  final Map<String, String> _sent = {};

  void register(String channelId, TrackedItem item) {
    if (!item.hasIds) return _drop(channelId);
    _items[channelId] = item;
    _sent.remove(channelId);
  }

  bool isTracked(String channelId) => _items.containsKey(channelId);

  TrackedItem? itemFor(String channelId) => _items[channelId];

  void _drop(String channelId) => _items.remove(channelId);

  Future<void> started(String channelId) => _report(channelId, 'start', 0);

  Future<void> startedChannel(Channel channel) async {
    if (!_items.containsKey(channel.id)) {
      var tmdb = providerMovieTmdb(channel);
      if (tmdb == null) {
        _endedWhileLooking.remove(channel.id);
        tmdb = await (_looking[channel.id] = _lookedUpMovieTmdb(channel));
        _looking.remove(channel.id);
      }
      if (tmdb != null) {
        register(channel.id, TrackedItem.movie(null, tmdb: tmdb));
      }

      if (_endedWhileLooking.remove(channel.id)) return;
    }
    return started(channel.id);
  }

  final Map<String, Future<String?>> _looking = {};
  final Set<String> _endedWhileLooking = {};

  Future<String?> _lookedUpMovieTmdb(Channel channel) async {
    if (!isProviderMovie(channel)) return null;
    if (_lookedUp.containsKey(channel.id)) return _lookedUp[channel.id];
    final key = (_tmdbKey?.call() ?? '').trim();
    final service = _service;
    if (key.isEmpty || service == null) return null;
    if ((await service.trackerLogins()).isEmpty) return null;
    try {
      final id = await (_lookup ??= ArchiveDiscoveryService()).tmdbIdFor(
          ArchiveMeta(
              id: 'iptv:${channel.id}',
              name: channel.name,
              type: ArchiveType.movie,

              year: RegExp(r'\((?:19|20)\d{2}\)').hasMatch(channel.name)
                  ? null
                  : channel.knownYear?.toString()),
          key,
          L10n.code);
      _lookedUp[channel.id] = id;
      debugPrint('TrackerScrobble: movie without a TMDB id '
          '${id == null ? 'not found on TMDB' : 'matched tmdb $id'}');
      return id;
    } catch (e) {

      debugPrint('TrackerScrobble: TMDB lookup failed: ${e.runtimeType}');
      return null;
    }
  }

  @visibleForTesting
  static bool isProviderMovie(Channel channel) =>
      channel.playlistId != ArchiveService.playlistId &&
      !channel.transientPlayback &&
      !channel.isLive &&
      channel.seriesId == null &&
      !channel.rawId.startsWith('xt_ep_') &&
      (channel.rawId.startsWith('xt_vod_') || channel.onDemand);

  @visibleForTesting
  static String? providerMovieTmdb(Channel channel) {
    if (!channel.rawId.startsWith('xt_vod_')) return null;
    final id = channel.tmdbId?.trim();
    return id == null || id.isEmpty || id == '0' ? null : id;
  }

  Future<void> stopped(
      String channelId, Duration position, Duration duration) async {
    final looking = _looking[channelId];
    if (looking != null) {
      _endedWhileLooking.add(channelId);
      await looking;
    }
    if (duration <= Duration.zero) {

      if (_items.containsKey(channelId)) {
        debugPrint('TrackerScrobble: stop skipped (no duration)');
      }
      return;
    }
    final progress =
        (position.inMilliseconds / duration.inMilliseconds * 100).clamp(0, 100);
    await _report(
        channelId, progress >= 80 ? 'stop' : 'pause', progress.toDouble());
  }

  Future<void> _report(String channelId, String action, double progress) async {
    final item = _items[channelId];
    final service = _service;
    if (item == null || service == null) return;
    if (_sent[channelId] == action && action != 'start') return;
    _sent[channelId] = action;
    final logins = await service.trackerLogins();
    await Future.wait([
      for (final login in logins) _api.scrobble(login, item, action, progress),
    ]);
    if (action != 'start') {
      TrackerSync.instance.invalidate();

      if (logins.isNotEmpty) unawaited(service.refreshTrackerContinue());
    }
  }
}
