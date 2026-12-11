import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../models/archive_library.dart';
import '../models/archive_models.dart';
import '../models/channel.dart';
import '../models/sports.dart';
import '../models/xtream_series.dart';
import '../widgets/top_notice_overlay.dart';
import 'app_preferences.dart';
import 'archive_service.dart';
import 'play_link.dart';
import 'epg_service.dart';
import 'episode_alerts.dart';
import 'launcher_search.dart';
import 'multiview_sports.dart';
import 'playback_service.dart';
import 'playlist_manager.dart';
import 'sports_follows.dart';
import 'storage_service.dart';
import 'vesper_ai/watch_list.dart';
import '../utils/desktop_platform.dart' show isAppleTv;
import '../utils/alpha_build.dart';

class LauncherCard {
  LauncherCard({
    required this.key,
    required this.kind,
    required this.type,
    required this.title,
    this.description,
    this.episodeTitle,
    this.season,
    this.episode,
    this.image,
    this.poster = false,
    this.positionMs,
    this.durationMs,
    this.engagedMs,
    this.channel,
    this.series,
    this.hubItem,
    this.hubTitle,
    this.followed,
    this.showKey,
    this.live = false,
    this.art,
    this.version,
    this.game,
  });

  final String key;

  final String kind;

  final String type;
  final String title;
  final String? description;
  final String? episodeTitle;
  final int? season;
  final int? episode;
  final String? image;

  final bool poster;
  final int? positionMs;
  final int? durationMs;

  int? engagedMs;

  final Channel? channel;
  final XtreamSeries? series;
  final ArchiveContinueItem? hubItem;
  final HubTitle? hubTitle;
  final FollowedShow? followed;

  final String? showKey;

  final bool live;

  final Map<String, Object?>? art;

  final String? version;

  final SportsGame? game;

  Map<String, Object?> toMap() => {
        'key': key,
        'kind': kind,
        'type': type,
        'title': title,
        'description': description,
        'episodeTitle': episodeTitle,
        'season': season,
        'episode': episode,
        'image': image,
        'aspect': poster ? 'poster' : 'wide',
        'position': positionMs,
        'duration': durationMs,
        'engaged': engagedMs,
        if (live) 'live': true,
        if (art != null) 'art': art,
        if (version != null) 'v': version,
      };
}

class LauncherChannels {
  LauncherChannels._();
  static final instance = LauncherChannels._();

  static const _channel = MethodChannel('vespertv/launcher');

  static const maxContinue = 10;
  static const maxWatchList = 10;
  static const maxNew = 5;
  static const maxFavourites = 30;
  static const maxLive = 15;

  static const liveRefresh = Duration(minutes: 3);

  StorageService? _storage;
  PlaybackService? _playback;
  PlaylistManager? _playlist;
  ArchiveService? _hub;
  AppPreferences? _prefs;
  EpisodeAlerts? _alerts;
  EpgService? _epg;

  bool Function() canOpen = () => false;

  Future<void> Function(LauncherCard card)? open;

  bool _publishing = false;
  bool _again = false;
  String? _lastSent;
  DateTime? _openedAt;

  List<LauncherCard> _live = const [];
  Timer? _liveTimer;
  bool _hidden = false;

  bool get _supported =>
      _storage != null &&
      (Platform.isAndroid || isAppleTv) &&
      (_prefs?.isTelevision ?? false);

  @visibleForTesting
  bool? debugAndroid;

  bool get _takesLinks =>
      _storage != null && ((debugAndroid ?? Platform.isAndroid) || _supported);

  void attach({
    required StorageService storage,
    required PlaybackService playback,
    required PlaylistManager playlist,
    required ArchiveService hub,
    required AppPreferences prefs,
    EpisodeAlerts? alerts,
    EpgService? epg,
  }) {
    _storage = storage;
    _playback = playback;
    _playlist = playlist;
    _hub = hub;
    _prefs = prefs;
    _alerts = alerts;
    _epg = epg;
    if (!_takesLinks) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'link') unawaited(openPending());
    });
  }

  bool get openedRecently =>
      _openedAt != null &&
      DateTime.now().difference(_openedAt!) < const Duration(minutes: 1);

  Future<bool> get hasPendingLink async {
    if (!_takesLinks) return false;
    try {
      return await _channel.invokeMethod<bool>('hasLink') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _openChannelLink(Uri uri) async {
    final playlist = _playlist;
    if (playlist == null) return;
    _openedAt = DateTime.now();
    final channel = await PlayLink.resolve(uri, playlist);
    if (channel == null) {
      debugPrint('Launcher: channel link, no such channel for this viewer');
      TopNotice.show(tr('Channel not found for this link'));
      return;
    }
    debugPrint('Launcher: open channel link');
    await open?.call(LauncherCard(
        key: 'play',
        kind: 'search',
        type: 'channel',
        title: channel.name,
        channel: channel));
  }

  Future<void> openPending() async {
    if (!_takesLinks || !canOpen()) return;
    String? link;
    try {
      link = await _channel.invokeMethod<String>('takeLink');
    } catch (_) {
      return;
    }
    final uri = link == null ? null : Uri.tryParse(link);
    if (uri != null && uri.host == PlayLink.host) {
      await _openChannelLink(uri);
      return;
    }
    if (!_supported) return;
    if (uri != null && uri.path == '/find') {

      _openedAt = DateTime.now();
      final card = await LauncherSearch.instance.resolve(uri);
      if (card == null) {
        debugPrint('Launcher: search result ${uri.queryParameters['t']} '
            'no longer here');
        return;
      }
      debugPrint('Launcher: open search ${card.type}');
      await open?.call(card);
      return;
    }
    final key = uri?.queryParameters['k'];
    if (key == null) return;
    _openedAt = DateTime.now();
    final isLive = key.startsWith('live:');
    if (key.startsWith('fav:') || isLive) {
      await _playlist?.ensureLiveChannelsLoaded();
    }
    LauncherCard? card;
    for (final c in [...watchNextCards(), ...favouriteCards(), ..._live]) {
      if (c.key == key) card = c;
    }
    if (card == null && isLive) {

      try {
        for (final c in await liveCards()) {
          if (c.key == key) card = c;
        }
      } catch (_) {}

      card ??= LauncherCard(key: key, kind: 'row', type: 'event', title: '');
    }
    if (card == null) {

      debugPrint('Launcher: card ${key.split(':').first} no longer here');
      return;
    }
    debugPrint('Launcher: open ${card.kind} ${card.type}');
    await open?.call(card);
  }

  void appHidden() {
    if (!_supported) return;
    _hidden = true;
    unawaited(Future<void>.delayed(
        isAppleTv
            ? const Duration(milliseconds: 300)
            : const Duration(seconds: 2),
        publish));
  }

  void appShown() => _hidden = false;

  Future<void> publish({bool force = false}) async {
    final storage = _storage;
    if (storage == null || !_supported) return;
    if (_publishing) {
      _again = true;
      return;
    }
    _publishing = true;
    try {
      final Map<String, Object?> payload;

      final liveRow = !isAppleTv &&
          storage.getLauncherRows() &&
          storage.getLauncherLive() &&
          MultiviewSports.leagues(storage).isNotEmpty;
      if (!storage.getLauncherRows()) {
        _live = const [];
        payload = {'watchNext': const [], 'channels': const []};
      } else {
        await _playlist?.ensureLiveChannelsLoaded();
        final watchNext = watchNextCards();
        final previous = _decodeState(storage.getLauncherState());
        final state = stampEngaged(
            watchNext, previous, DateTime.now().millisecondsSinceEpoch);
        await storage.setLauncherState(jsonEncode(state));
        if (liveRow) {
          try {
            await liveCards();
          } catch (e) {

            debugPrint('Launcher: live games failed: $e');
          }
        } else {
          _live = const [];
        }
        payload = {
          'watchNext': [for (final c in watchNext) c.toMap()],
          'channels': [
            {
              'id': 'favourites',
              'name': tr('Favourite channels'),
              'items': [for (final c in favouriteCards()) c.toMap()],
            },

            if (liveRow)
              {
                'id': 'live',
                'name': tr('Live now in Sports'),
                'items': [for (final c in _live) c.toMap()],
              },
          ],
        };
      }
      final sent = jsonEncode(payload);
      if (force || sent != _lastSent) {
        final report = await _channel.invokeMethod<Map>(
            'publish',
            isAppleTv
                ? topShelf(
                    watchNext: [
                      for (final c in (payload['watchNext'] as List))
                        c as Map<String, Object?>
                    ],
                    favourites: [
                      for (final row in (payload['channels'] as List))
                        if ((row as Map)['id'] == 'favourites')
                          for (final c in (row['items'] as List))
                            c as Map<String, Object?>
                    ],
                  )
                : payload);
        if (report?['error'] == null) _lastSent = sent;

        debugPrint('Launcher: $report');
      } else if (_live.isNotEmpty) {

        await _channel.invokeMethod<void>('liveAlive');
      }
      await _scheduleLive(liveRow ? storage : null);
    } catch (e) {
      debugPrint('Launcher: publish failed: $e');
    } finally {
      _publishing = false;
      if (_again) {
        _again = false;
        unawaited(publish());
      }
    }
  }

  static Map<String, List<int>> _decodeState(String? raw) {
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return {};
      return {
        for (final e in map.entries)
          if (e.value is List && (e.value as List).length == 2)
            '${e.key}': [
              for (final v in e.value as List) (v as num).toInt(),
            ],
      };
    } catch (_) {
      return {};
    }
  }

  @visibleForTesting
  static Map<String, List<int>> stampEngaged(
      List<LauncherCard> cards, Map<String, List<int>> previous, int now) {
    final state = <String, List<int>>{};
    var i = 0;
    for (final c in cards) {
      final position = c.positionMs ?? -1;
      if (c.engagedMs == null) {
        final before = previous[c.key];
        c.engagedMs =
            before != null && before[0] == position ? before[1] : now - i;
      }
      state[c.key] = [position, c.engagedMs!];
      i++;
    }
    return state;
  }

  static String? safeImage(String? url) {
    if (url == null || url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    const secret = {
      'api_key',
      'apikey',
      'x-plex-token',
      'token',
      'access_token',
      'key',
      'username',
      'user',
      'password',
      'pass',
    };
    for (final k in uri.queryParameters.keys) {
      if (secret.contains(k.toLowerCase())) return null;
    }
    return url;
  }

  static ({String? image, bool poster}) hubArt(
      {String? background, String? poster, String? imdb}) {
    final wide = safeImage(background);
    if (wide != null) return (image: wide, poster: false);
    final tall = safeImage(poster);
    if (tall != null) return (image: tall, poster: true);
    if (imdb != null && RegExp(r'^tt\d+$').hasMatch(imdb)) {
      return (
        image: 'https://images.metahub.space/background/medium/$imdb/img',
        poster: false
      );
    }
    return (image: null, poster: false);
  }

  static ({String? image, bool poster}) _iptvArt(
      String? backdrop, String? cover) {
    final wide = safeImage(backdrop);
    if (wide != null) return (image: wide, poster: false);
    final tall = safeImage(cover);
    return (image: tall, poster: tall != null);
  }

  static String cardKey(String prefix, String identity) =>
      '$prefix:${sha1.convert(utf8.encode(identity)).toString().substring(0, 16)}';

  List<LauncherCard> watchNextCards() {
    final storage = _storage, playback = _playback, hub = _hub;
    if (storage == null || playback == null || hub == null) return [];
    final continuing =
        _continueCards(storage, playback, hub).take(maxContinue).toList();
    final shows = {
      for (final c in continuing)
        if (c.showKey != null) c.showKey!
    };
    return [
      ...continuing,
      ..._newEpisodeCards(hub, shows).take(maxNew),
      ..._watchListCards(storage, hub).take(maxWatchList),
    ];
  }

  static Channel? _nextEpisode(Object? entry, {required String after}) {
    if (entry is! Map || entry['after'] != after || entry['next'] is! Map) {
      return null;
    }
    try {
      return Channel.fromJson(Map<String, dynamic>.from(entry['next'] as Map));
    } catch (_) {
      return null;
    }
  }

  LauncherCard _episodeCard(Channel c, String kind, XtreamSeries series,
      {int? positionMs, int? durationMs}) {
    final art = _iptvArt(c.anyBackdropUrl, c.seriesCoverUrl ?? c.logoUrl);
    return LauncherCard(
      key: cardKey(kind == 'next' ? 'nx' : 'cw', c.id),
      kind: kind,
      type: 'episode',
      title: c.seriesName ?? c.name,
      episodeTitle: c.name,
      image: art.image,
      poster: art.poster,
      positionMs: positionMs,
      durationMs: durationMs,
      series: series,
      showKey: FollowedShow.iptvKey(series.playlistId, series.seriesId),
    );
  }

  List<LauncherCard> _continueCards(
      StorageService storage, PlaybackService playback, ArchiveService hub) {
    final cards = <({int at, LauncherCard card})>[];
    final played = playback.recentlyPlayed;
    ({int? position, int? duration}) progress(String id) =>
        storage.isResumeFraction(id)
            ? (position: null, duration: null)
            : (
                position: storage.getLastPosition(id),
                duration: storage.getLastDuration(id) > 0
                    ? storage.getLastDuration(id)
                    : null,
              );

    final nextEpisodes = storage.getNextEpisodes();
    final seenSeries = <String>{};
    for (var i = 0; i < played.length; i++) {
      final c = played[i];
      if (c.isLive || c.playlistId == ArchiveService.playlistId) continue;

      if (_playlist?.isChannelUnderLock(c) ?? false) continue;
      final isEpisode = c.rawId.startsWith('xt_ep_');
      if (isEpisode && c.seriesId != null) {
        final show = '${c.playlistId}:${c.seriesId}';
        final series = XtreamSeries(
          seriesId: c.seriesId!,
          playlistId: c.playlistId,
          name: c.seriesName ?? c.name,
          categoryId: '',
          coverUrl: c.seriesCoverUrl,
        );
        if (storage.isFullyWatched(c.id)) {

          final next = _nextEpisode(nextEpisodes[show], after: c.id);
          if (next == null ||
              storage.getLastPosition(next.id) > 0 ||
              !seenSeries.add(show)) {
            continue;
          }
          cards.add((at: i, card: _episodeCard(next, 'next', series)));
          continue;
        }
        if (storage.getLastPosition(c.id) <= 0 || !seenSeries.add(show)) {
          continue;
        }
        final p = progress(c.id);
        cards.add((
          at: i,
          card: _episodeCard(c, 'continue', series,
              positionMs: p.position, durationMs: p.duration)
        ));
      } else if (!isEpisode) {
        if (storage.getLastPosition(c.id) <= 0 ||
            storage.isFullyWatched(c.id)) {
          continue;
        }
        final p = progress(c.id);
        final art = _iptvArt(c.anyBackdropUrl, c.posterUrl ?? c.logoUrl);
        cards.add((
          at: i,
          card: LauncherCard(
            key: cardKey('cw', c.id),
            kind: 'continue',
            type: 'movie',
            title: c.name,
            image: art.image,
            poster: art.poster,
            positionMs: p.position,
            durationMs: p.duration,
            channel: c,
          )
        ));
      }
    }

    for (final entry in [
      ...hub.continueWatching(ArchiveType.movie),
      ...hub.continueWatching(ArchiveType.series)
    ]) {
      final source = entry.source, meta = entry.meta, ep = entry.episode;

      if (meta.type == ArchiveType.series && ep == null) continue;
      final vod = 'arc_vod_${source.key}_${meta.id}';
      final epPrefix = 'arc_ep_${source.key}_${meta.id}';
      var at = played
          .indexWhere((c) => c.rawId == vod || c.rawId.startsWith(epPrefix));
      if (at < 0) at = played.length;
      final id = ep == null
          ? ArchiveService.channelId(source, meta.id, episode: false)
          : ArchiveService.channelId(source, ep.id, episode: true);
      final p = entry.resume ? progress(id) : (position: null, duration: null);
      final art = hubArt(
          background: meta.backgroundUrl,
          poster: meta.posterUrl,
          imdb: meta.imdb);
      cards.add((
        at: at,
        card: LauncherCard(
          key: cardKey('hub', id),

          kind: ep != null && !entry.resume ? 'next' : 'continue',
          type: ep == null ? 'movie' : 'episode',
          title: meta.name,
          description: meta.description,
          episodeTitle: ep == null || ep.title.isEmpty ? null : ep.title,
          season: ep?.season,
          episode: ep?.episode,
          image: art.image,
          poster: art.poster,
          positionMs: p.position,
          durationMs: p.duration,
          hubItem: entry,
          showKey: FollowedShow.hubKey(source.manifestUrl, meta.id),
        )
      ));
    }
    cards.sort((a, b) => a.at.compareTo(b.at));
    return [for (final e in cards) e.card];
  }

  List<LauncherCard> _watchListCards(
      StorageService storage, ArchiveService hub) {
    final cards = <LauncherCard>[];
    for (final i in WatchList.instance.load(storage)) {
      if ((i.channel?.isLive ?? false) || i.isDone) continue;
      if (i.hub case final h?) {
        final source = hub.enabledSources
            .where((s) => s.manifestUrl == h.sourceUrl)
            .firstOrNull;
        if (source == null || source.underOther) continue;
      }
      final art = i.hub != null
          ? hubArt(
              background: i.backdropUrl,
              poster: i.posterUrl,
              imdb: i.hub!.meta.imdb)
          : _iptvArt(i.backdropUrl, i.posterUrl);
      cards.add(LauncherCard(
        key: cardKey('wl', i.id),
        kind: 'watchlist',
        type: i.isShow ? 'series' : 'movie',
        title: i.title,
        description: i.hub?.meta.description,
        image: art.image,
        poster: art.poster,
        engagedMs: i.added.millisecondsSinceEpoch,
        channel: i.channel,
        series: i.series,
        hubTitle: i.hub,
      ));
    }
    return cards;
  }

  List<LauncherCard> _newEpisodeCards(ArchiveService hub, Set<String> shows) {
    final alerts = _alerts;
    if (alerts == null) return [];
    final cards = <LauncherCard>[];
    final noticed = <String>{};
    for (final n in alerts.notices) {
      final show = alerts.show(n.showKey);
      if (show == null ||
          shows.contains(n.showKey) ||
          !noticed.add(n.showKey)) {
        continue;
      }
      if (show.isMediaHub) {
        final source = hub.enabledSources
            .where((s) => s.manifestUrl == show.sourceUrl)
            .firstOrNull;
        if (source == null || source.underOther || show.meta == null) continue;
      } else if (show.playlistId == null || show.seriesId == null) {
        continue;
      }
      final art = show.isMediaHub
          ? hubArt(
              background: show.backdropUrl,
              poster: show.posterUrl,
              imdb: show.imdbId)
          : _iptvArt(show.backdropUrl, show.posterUrl);
      cards.add(LauncherCard(
        key: cardKey('ne', '${n.showKey}|${n.season}|${n.episode}'),
        kind: 'new',
        type: 'episode',
        title: n.title,
        description: n.count > 1
            ? tr('{count} new episodes - {code} is available',
                {'count': '${n.count}', 'code': n.code})
            : tr('{code} is available', {'code': n.code}),
        episodeTitle: n.episodeTitle,
        season: n.season,
        episode: n.episode,
        image: art.image,
        poster: art.poster,
        engagedMs: n.at.millisecondsSinceEpoch,
        followed: show,
        showKey: n.showKey,
      ));
    }
    return cards;
  }

  Future<void> _scheduleLive(StorageService? storage) async {
    _liveTimer?.cancel();
    _liveTimer = null;
    if (storage == null) return;
    var wait = const Duration(hours: 1);
    if (_live.isNotEmpty) {
      wait = liveRefresh;
    } else {
      try {
        final next = await MultiviewSports.nextStart(storage);
        if (next != null) {
          final until =
              next.difference(DateTime.now()) + const Duration(minutes: 1);
          if (until < wait) wait = until < liveRefresh ? liveRefresh : until;
        }
      } catch (_) {}
    }
    _liveTimer?.cancel();
    _liveTimer = Timer(wait, () => unawaited(_liveTick()));
  }

  Future<void> _liveTick() async {
    if (_hidden) {
      await publish();
      return;
    }
    if (_live.isNotEmpty) {
      try {
        await _channel.invokeMethod<void>('liveAlive');
      } catch (_) {}
    }
    final storage = _storage;
    final on = storage != null &&
        storage.getLauncherRows() &&
        storage.getLauncherLive();
    await _scheduleLive(on ? storage : null);
  }

  Future<List<LauncherCard>> liveCards() async {
    final storage = _storage, playlist = _playlist, epg = _epg;
    if (storage == null || playlist == null || epg == null) return const [];
    final games = await MultiviewSports.liveGames(
        storage: storage, playlist: playlist, epg: epg);
    final sorted = MultiviewSports.sortTodaysGames(games,
        follows: SportsFollows.load(storage),
        favoriteLeagueId: storage.getSportsFavoriteLeague());
    final hideScores = storage.getSportsHideScores();
    return _live = [
      for (final g in sorted.take(maxLive)) liveCard(g, hideScores: hideScores)
    ];
  }

  @visibleForTesting
  static LauncherCard liveCard(LiveGameChannel g, {required bool hideScores}) {
    final game = g.game, channel = g.channel;
    final a = game.first, b = game.second;
    final scored = !hideScores &&
        !game.isEventOnly &&
        (a.score?.isNotEmpty ?? false) &&
        (b.score?.isNotEmpty ?? false);
    final status = game.statusText.trim();
    String side(SportsTeam t) =>
        t.abbreviation.isNotEmpty ? t.abbreviation : t.shortName;
    final art = <String, Object?>{
      'live': tr('LIVE'),
      'league': game.league.shortName,
      'status': status,
      'channel': channel.name,
      if (game.isEventOnly) ...{
        'event': game.title,
        'logo': safeImage(game.league.logoUrl),
      } else
        'teams': [
          for (final t in [a, b])
            {
              'name': side(t),
              'logo': safeImage(t.logoUrl),
              'color': t.color,
              'score': scored ? t.score : null,
            }
        ],
    };
    return LauncherCard(
      key: cardKey('live', '${game.league.id}:${game.id}'),
      kind: 'row',
      type: 'event',
      title: game.title,
      description: [
        if (scored) '${side(a)} ${a.score} – ${b.score} ${side(b)}',
        if (status.isNotEmpty) status,
        game.league.name,
        channel.name,
      ].join(' · '),
      image: safeImage(channel.logoUrl),
      live: true,
      art: art,
      version: sha1
          .convert(utf8.encode(jsonEncode(art)))
          .toString()
          .substring(0, 16),
      channel: channel,
      game: game,
    );
  }

  @visibleForTesting
  static Map<String, Object?> topShelf({
    required List<Map<String, Object?>> watchNext,
    required List<Map<String, Object?>> favourites,
  }) {
    Map<String, Object?> item(Map<String, Object?> c) {
      final season = c['season'] as int?, episode = c['episode'] as int?;
      final position = c['position'] as int?, duration = c['duration'] as int?;
      final image = c['image'] as String?;
      return {
        'id': c['key'],
        'title': season != null && episode != null
            ? '${c['title']} · S${season}E$episode'
            : c['title'],
        if (image != null && image.isNotEmpty) 'image': image,
        'shape': c['type'] == 'channel'
            ? 'square'
            : c['aspect'] == 'poster'
                ? 'poster'
                : 'wide',
        if (position != null && duration != null && duration > 0)
          'progress': (position / duration).clamp(0.0, 1.0),
        'link': Uri(
            scheme: kAlphaBuild ? 'vespertv-alpha' : 'vespertv',
            host: 'launcher',
            queryParameters: {'k': '${c['key']}'}).toString(),
      };
    }

    List<Map<String, Object?>> kinds(Set<String> wanted) => [
          for (final c in watchNext)
            if (wanted.contains(c['kind'])) item(c)
        ];
    final rows = [
      (tr('Continue Watching'), kinds({'continue', 'next'})),
      (tr('New episodes'), kinds({'new'})),
      (tr('Watch list'), kinds({'watchlist'})),
      (tr('Favourite channels'), [for (final c in favourites) item(c)]),
    ];
    return {
      'rows': [
        for (final (title, items) in rows)
          if (items.isNotEmpty) {'title': title, 'items': items}
      ],
    };
  }

  List<LauncherCard> favouriteCards() {
    final playlist = _playlist, prefs = _prefs;
    if (playlist == null || prefs == null) return [];
    return [
      for (final c in playlist
          .orderedFavoriteLiveChannels(mixPlaylists: prefs.mixFavoritePlaylists)

          .where((c) => !playlist.isChannelUnderLock(c))
          .take(maxFavourites))
        LauncherCard(
          key: cardKey('fav', c.id),
          kind: 'row',
          type: 'channel',
          title: c.name,
          image: safeImage(c.logoUrl),
          channel: c,
        ),
    ];
  }
}
