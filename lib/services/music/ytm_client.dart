// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../l10n/l10n.dart';
import '../../utils/app_store.dart';
import 'music_catalog.dart';
import 'music_models.dart';
import 'music_search_filter.dart';
import 'ytm_account.dart';
import 'ytm_parser.dart';

export 'music_catalog.dart' show MusicUnavailable;

class YtmClient implements MusicCatalog {
  YtmClient({
    http.Client? client,
    String Function()? language,
    String Function()? country,
    YtmSignIn? Function()? signIn,
    void Function(YtmSignIn signIn, Map<String, String> fresh)? renewed,
    void Function(YtmSignIn signIn)? expired,
    DateTime Function()? now,
    bool Function()? kids,
  })  : _client = client ?? http.Client(),
        _language = language ?? (() => L10n.code),
        _country = country ??
            (() => PlatformDispatcher.instance.locale.countryCode ?? 'US'),
        _signIn = signIn ?? (() => YtmAccounts.instance.active),
        _renewed = renewed ?? YtmAccounts.instance.renewed,
        _expired = expired ??
            ((signIn) => unawaited(YtmAccounts.instance.markExpired(signIn))),
        _now = now ?? DateTime.now,
        _kids = kids ?? (() => kidsProfile());

  static final instance = YtmClient();

  static bool Function() kidsProfile = () => false;

  final http.Client _client;
  final String Function() _language;
  final String Function() _country;
  final YtmSignIn? Function() _signIn;
  final void Function(YtmSignIn signIn, Map<String, String> fresh) _renewed;
  final void Function(YtmSignIn signIn) _expired;
  final DateTime Function() _now;
  final bool Function() _kids;

  static const _version = '1.20251201.01.00';
  static const _agent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36';

  static const songsFilter = 'EgWKAQIIAWoQEAMQBBAJEAoQBRAREBAQFQ==';

  String? _visitor;

  @override
  bool get signedIn => _signIn() != null;

  Future<Object?> _call(String endpoint, Map<String, Object?> body,
      {Map<String, String>? query,
      YtmSignIn? as,
      bool needsAccount = false,
      bool signedOut = false}) async {

    if (kAppStoreBinary) throw const MusicUnavailable('App Store build');
    final account = signedOut ? null : (as ?? _signIn());
    if (needsAccount && account == null) {
      throw const MusicUnavailable('signed out');
    }
    final country = _country().toUpperCase();
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.https('music.youtube.com', '/youtubei/v1/$endpoint',
                {'prettyPrint': 'false', ...?query}),
            headers: {
              'content-type': 'application/json',
              'origin': YtmSignIn.musicOrigin,
              'referer': 'https://music.youtube.com/',
              'user-agent': _agent,
              'x-youtube-client-name': '67',
              'x-youtube-client-version': _version,
              if (account == null && _visitor != null)
                'x-goog-visitor-id': _visitor!,
              if (account != null) ..._accountHeaders(account),
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB_REMIX',
                  'clientVersion': _version,
                  'hl': _language(),
                  'gl':
                      RegExp(r'^[A-Z]{2}$').hasMatch(country) ? country : 'US',
                  if (account == null && _visitor != null)
                    'visitorData': _visitor,
                },
                if (_kids()) 'user': {'enableSafetyMode': true},
              },
              ...body,
            }),
          )
          .timeout(const Duration(seconds: 12));
    } on TimeoutException {
      throw const MusicUnavailable('no answer');
    } catch (e) {
      throw MusicUnavailable('${e.runtimeType}');
    }
    if (account != null && as == null) {
      _renewed(account, YtmSignIn.setCookies(response.headers['set-cookie']));
    }
    if (response.statusCode == 401 && account != null) {

      debugPrint('Music: $endpoint refused the sign-in');
      if (as != null) throw const MusicUnavailable('signed out');
      _expired(account);
      if (needsAccount) throw const MusicUnavailable('signed out');
      return _call(endpoint, body, query: query, signedOut: true);
    }
    if (response.statusCode != 200) {
      debugPrint('Music: $endpoint HTTP ${response.statusCode}');
      throw MusicUnavailable('HTTP ${response.statusCode}');
    }
    final Object? data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw const MusicUnavailable('not JSON');
    }
    if (account != null && as == null && loggedInOf(data) == false) {

      _expired(account);
      if (needsAccount) throw const MusicUnavailable('signed out');
    }
    if (account == null && data is Map && _visitor == null) {
      final visitor = (data['responseContext'] as Map?)?['visitorData'];
      if (visitor is String && visitor.isNotEmpty) _visitor = visitor;
    }
    return data;
  }

  Map<String, String> _accountHeaders(YtmSignIn account) => {
        'cookie': account.cookieHeader,
        if (account.authorization(_now()) case final auth?)
          'authorization': auth,
        'x-goog-authuser': '0',
        'x-origin': YtmSignIn.musicOrigin,
      };

  Future<T> _read<T>(String endpoint, Map<String, Object?> body,
      T Function(Object? json) parse,
      {YtmSignIn? as, bool needsAccount = false}) async {
    final json =
        await _call(endpoint, body, as: as, needsAccount: needsAccount);
    try {
      return parse(json);
    } on MusicUnavailable {
      rethrow;
    } catch (e) {
      debugPrint('Music: $endpoint answer unreadable: $e');
      throw const MusicUnavailable('unreadable');
    }
  }

  @override
  Future<MusicSearchResults> search(String query) =>
      _read('search', {'query': query}, parseSearch).then(_forKids);

  @override
  Future<MusicSearchResults> searchFiltered(String query, String params) =>
      _read('search', {'query': query, 'params': params}, parseSearch)
          .then(_forKids);

  @override
  Future<List<MusicTrack>> searchSongs(String query) => _read(
      'search',
      {'query': query, 'params': songsFilter},
      (json) => parseSearch(json).songs);

  @override
  Future<({List<String> words, List<Object> items})> suggestions(
          String input) =>
      _read('music/get_search_suggestions', {'input': input}, parseSuggestions)
          .then((s) =>
              _kids() ? (words: s.words, items: MusicKids.items(s.items)) : s);

  @override
  Future<List<MusicShelf>> home() =>
      _read('browse', {'browseId': 'FEmusic_home'}, parseShelves)
          .then(_shelvesForKids);

  @override
  Future<List<MusicShelf>> charts() =>
      _read('browse', {'browseId': 'FEmusic_charts'}, parseShelves)
          .then(_shelvesForKids);

  @override
  Future<List<MusicShelf>> newReleases() =>
      _read('browse', {'browseId': 'FEmusic_new_releases'}, parseShelves)
          .then(_shelvesForKids);

  @override
  Future<List<MusicCollection>> moods() =>
      _read('browse', {'browseId': 'FEmusic_moods_and_genres'}, parseMoods);

  @override
  Future<MusicPage> page(String id, {String? params}) => _read(
          'browse',
          {
            'browseId': id,
            if (params != null) 'params': params,
          },
          (json) => parsePage(json, id))
      .then((p) => _kids() ? MusicKids.page(p) : p);

  MusicSearchResults _forKids(MusicSearchResults r) =>
      _kids() ? MusicKids.search(r) : r;

  List<MusicShelf> _shelvesForKids(List<MusicShelf> s) =>
      _kids() ? MusicKids.shelves(s) : s;

  @override
  Future<({List<MusicTrack> tracks, String? continuation})> more(
          String continuation,
          {MusicPage? page}) =>
      _read('browse', {'continuation': continuation},
          (json) => parseMore(json, page: page));

  @override
  Future<MusicRadio> radio(String videoId,
          {String? playlistId, String? params}) =>
      _read(
          'next',
          {
            'videoId': videoId,
            'playlistId': playlistId ?? 'RDAMVM$videoId',
            if (params != null) 'params': params,
            'isAudioOnly': true,
            'enablePersistentPlaylistPanel': true,
            'tunerSettingValue': 'AUTOMIX_SETTING_NORMAL',
          },
          parseRadio);

  @override
  Future<MusicRadio> radioMore(String continuation, {String? playlistId}) =>
      _read(
          'next',
          {
            'continuation': continuation,
            if (playlistId != null) 'playlistId': playlistId,
            'isAudioOnly': true,
            'enablePersistentPlaylistPanel': true,
          },
          parseRadio);

  @override
  Future<({String text, String? source})?> lyrics(String videoId) async {
    final id = await _read(
        'next',
        {
          'videoId': videoId,
          'isAudioOnly': true,
        },
        lyricsBrowseIdOf);
    if (id == null) return null;
    return _read('browse', {'browseId': id}, parseLyricsPage);
  }

  Future<YtmAccountInfo?> accountInfo(YtmSignIn signIn) =>
      _read('account/account_menu', const {}, parseAccountMenu, as: signIn);

  @override
  Future<List<Object>> library(String browseId, {int pages = 3}) async {
    var page = await _read('browse', {'browseId': browseId}, parseLibrary,
        needsAccount: true);
    final items = [...page.items];
    final seen = {for (final item in items) _keyOf(item)};
    var token = page.continuation;
    for (var i = 0; i < pages && token != null; i++) {
      page = await _read('browse', {'continuation': token}, parseLibrary,
          needsAccount: true);
      for (final item in page.items) {
        if (seen.add(_keyOf(item))) items.add(item);
      }
      if (page.continuation == token) break;
      token = page.continuation;
    }
    return items;
  }

  static String _keyOf(Object item) => switch (item) {
        MusicTrack t => 'v:${t.videoId}',
        MusicCollection c => 'c:${c.id}',
        _ => '$item',
      };

  @override
  Future<void> rate(String videoId, {required bool like}) => _call(
      like ? 'like/like' : 'like/removelike',
      {
        'target': {'videoId': videoId}
      },
      needsAccount: true);

  @override
  Future<String?> createPlaylist(String title, List<String> videoIds,
      {String description = ''}) async {
    final first = videoIds.take(100).toList();
    final json = await _call(
        'playlist/create',
        {
          'title': title,
          'description': description,
          'privacyStatus': 'PRIVATE',
          if (first.isNotEmpty) 'videoIds': first,
        },
        needsAccount: true);
    final id = json is Map ? json['playlistId'] : null;
    if (id is! String || id.isEmpty) return null;
    for (var i = 100; i < videoIds.length; i += 100) {
      await addToPlaylist(
          id, videoIds.sublist(i, math.min(i + 100, videoIds.length)));
    }
    return id;
  }

  @override
  Future<void> addToPlaylist(String playlistId, List<String> videoIds) => _call(
      'browse/edit_playlist',
      {
        'playlistId': playlistId,
        'actions': [
          for (final id in videoIds)
            {
              'action': 'ACTION_ADD_VIDEO',
              'addedVideoId': id,
              'dedupeOption': 'DEDUPE_OPTION_SKIP',
            }
        ],
      },
      needsAccount: true);

  @override
  Future<void> addToHistory(String videoId) async {
    final account = _signIn();
    if (account == null || !account.history) return;
    final json =
        await _call('player', {'videoId': videoId}, needsAccount: true);
    final base = _playbackUrl(json);
    if (base == null) return;
    final url = Uri.parse(base.replaceFirst(
        'https://s.youtube.com/', 'https://music.youtube.com/'));
    final ping = url.replace(queryParameters: {
      ...url.queryParameters,
      'ver': '2',
      'c': 'WEB_REMIX',
      'cpn': _cpn(),
    });
    try {
      final response = await _client.get(ping, headers: {
        'origin': YtmSignIn.musicOrigin,
        'referer': 'https://music.youtube.com/',
        'user-agent': _agent,
        ..._accountHeaders(account),
      }).timeout(const Duration(seconds: 12));
      if (response.statusCode >= 300) {
        debugPrint('Music: history ping HTTP ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('Music: history ping failed (${e.runtimeType})');
    }
  }

  static String? _playbackUrl(Object? json) {
    if (json is! Map) return null;
    final tracking = json['playbackTracking'];
    if (tracking is! Map) return null;
    final playback = tracking['videostatsPlaybackUrl'];
    if (playback is! Map) return null;
    final url = playback['baseUrl'];
    return url is String && url.startsWith('https://') ? url : null;
  }

  static String _cpn() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_';
    final random = math.Random();
    return String.fromCharCodes(
        [for (var i = 0; i < 16; i++) chars.codeUnitAt(random.nextInt(64))]);
  }
}
