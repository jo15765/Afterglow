import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/sync_merge.dart';
import 'package:nox_iptv/services/vesper_ai/watch_list.dart';
import 'package:nox_iptv/utils/constants.dart';

/// GitHub #39: a TV show left the watch list because sync took one device's
/// whole list over the other's.
const _key = AppConstants.keyVesperWatchList;

WatchListItem _show(int id, {String playlist = 'p', DateTime? done}) =>
    WatchListItem(
        series: XtreamSeries(
            seriesId: id,
            playlistId: playlist,
            name: 'Show $id',
            categoryId: '1'),
        added: DateTime(2026, 12, id),
        done: done);

WatchListItem _movie(int id, {String playlist = 'p'}) => WatchListItem(
    channel: Channel(
        id: '$playlist::xt_vod_$id',
        rawId: 'xt_vod_$id',
        playlistId: playlist,
        name: 'Movie $id',
        group: 'Films',
        url: 'http://host/movie/$id.mkv'),
    added: DateTime(2026, 12, id));

Map<String, Object?> _list(List<WatchListItem> items) => {
      't': 's',
      'v': jsonEncode([for (final i in items) i.toJson()])
    };

List<WatchListItem> _read(Object? tagged) => [
      for (final e in jsonDecode((tagged as Map)['v'] as String) as List)
        WatchListItem.fromJson(e)!
    ];

List<String> _titles(Object? tagged) =>
    [for (final i in _read(tagged)) i.title];

Object? _merge(
        {required List<WatchListItem>? base,
        required List<WatchListItem> here,
        required List<WatchListItem> server,
        bool hereNewer = false}) =>
    mergeSync(
            base: base == null
                ? null
                : SyncSnapshot({_key: _list(base)}, const {}),
            local: {_key: _list(here)},
            remote: SyncSnapshot({_key: _list(server)}, const {_key: 100}),
            pending: {_key: hereNewer ? 200 : 50},
            newestFirst: isHistoryKey)
        .values[_key];

void main() {
  test('a show added here and a movie added elsewhere both stay', () {
    for (final hereNewer in [true, false]) {
      final merged = _merge(
          base: [_movie(1)],
          here: [_show(2), _movie(1)],
          server: [_movie(3), _movie(1)],
          hereNewer: hereNewer);
      expect(
          _titles(merged),
          hereNewer
              ? ['Show 2', 'Movie 3', 'Movie 1']
              : ['Movie 3', 'Show 2', 'Movie 1']);
    }
  });

  test('joining a sync keeps this device\'s titles', () {
    final merged = _merge(base: null, here: [_show(2)], server: [_movie(1)]);
    expect(_titles(merged), ['Movie 1', 'Show 2']);
  });

  test('a removal stays removed and a Done mark travels', () {
    final base = [_show(2), _movie(1)];
    final merged = _merge(
        base: base,
        here: [_show(2, done: DateTime(2026, 12, 6)), _movie(1)],
        server: [_show(2)]);
    expect(_titles(merged), ['Show 2']);
    expect(_read(merged).single.isDone, isTrue);
  });

  test('an edit on a held list keeps what the sync was about to write', () {
    final rebased = rebaseHeldEdit(_list([_movie(1)]),
        _list([_movie(3), _movie(1)]), _list([_show(2), _movie(1)]),
        key: _key);
    expect(_titles(rebased), unorderedEquals(['Movie 1', 'Show 2', 'Movie 3']));
  });

  test('a playlist added separately: the titles take the shared id', () {
    Map<String, Object?> playlists(String id) => {
          't': 's',
          'v': jsonEncode([
            {
              'id': id,
              'mode': 'xtream',
              'xtreamServer': 'http://host',
              'xtreamUsername': 'u'
            }
          ])
        };
    final mapped = matchSyncPlaylists({
      AppConstants.keyPlaylists: playlists('here'),
      _key: _list([
        _show(2, playlist: 'here'),
        _movie(1, playlist: 'here'),
      ]),
    }, {
      AppConstants.keyPlaylists: playlists('server'),
    });
    expect([for (final i in _read(mapped[_key])) i.id],
        ['s:server::series_2', 'c:server::xt_vod_1']);
  });
}
