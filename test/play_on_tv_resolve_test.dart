import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_protocol.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_resolve.dart';

/// Play on TV finds the phone's item in the TV's own playlists, which may
/// have other ids (each device added the playlist itself).
void main() {
  // The same provider account under another id and name on each device.
  final phonePl = PlaylistProfile(
      id: 'phone-pl',
      name: 'My IPTV',
      mode: 'xtream',
      xtreamServer: 'http://line.example.tv:8080/',
      xtreamUsername: 'bob',
      xtreamPassword: 'secret',
      sortOrder: 0,
      createdAt: DateTime(2026));
  final tvPl = PlaylistProfile(
      id: 'tv-pl-42',
      name: 'Living room list',
      mode: 'xtream',
      xtreamServer: 'http://line.example.tv:8080',
      xtreamUsername: 'bob',
      xtreamPassword: 'other-password',
      sortOrder: 1,
      createdAt: DateTime(2026));
  final otherPl = PlaylistProfile(
      id: 'tv-other',
      name: 'Backup provider',
      mode: 'm3u',
      m3uUrl: 'http://backup.example.org/get.php?u=1',
      sortOrder: 2,
      createdAt: DateTime(2026));

  Channel ch(String pl, String raw, String name,
          {bool onDemand = false, String group = 'G'}) =>
      Channel(
          id: '$pl::$raw',
          rawId: raw,
          playlistId: pl,
          name: name,
          group: group,
          url: 'http://x/$raw',
          onDemand: onDemand);

  final catalog = _Catalog(
    playlists: [tvPl, otherPl],
    liveChannels: [
      ch('tv-other', 'tsn1.ca', 'TSN 1'),
      ch('tv-pl-42', 'xt_live_100', 'TSN 1 HD'),
      ch('tv-pl-42', 'xt_live_200', 'Sportsnet One'),
      ch('tv-other', 'cbc.ca', 'CBC Toronto'),
    ],
    movies: {
      'tv-pl-42::xt_vod_5':
          ch('tv-pl-42', 'xt_vod_5', 'Dune (2021)', onDemand: true),
    },
    shows: [
      XtreamSeries(
          seriesId: 77, playlistId: 'tv-pl-42', name: 'Dark', categoryId: 'c')
    ],
    episodeList: [
      ch('tv-pl-42', 'xt_ep_1', 'S01E01', onDemand: true),
      ch('tv-pl-42', 'xt_ep_2', 'S01E02', onDemand: true),
      ch('tv-pl-42', 'xt_ep_9', 'S02E01', onDemand: true),
    ],
  );

  final phoneRef = playOnTvPlaylistRef(phonePl);

  test('the same account matches across different playlist ids', () {
    expect(phoneRef.account, playOnTvAccountOf(tvPl));
    expect(phoneRef.account, isNot(playOnTvAccountOf(otherPl)));
    expect(playOnTvPlaylists(phoneRef, catalog.playlists), ['tv-pl-42']);
    // Same id (came through the sync) or same name when the account differs.
    expect(
        playOnTvPlaylists(const PlayOnTvPlaylistRef(id: 'tv-other', name: ''),
            catalog.playlists),
        ['tv-other']);
    expect(
        playOnTvPlaylists(
            const PlayOnTvPlaylistRef(id: 'zzz', name: 'backup PROVIDER'),
            catalog.playlists),
        ['tv-other']);
  });

  test('a live channel: raw id in the matching playlist, whatever its name',
      () async {
    final t = await resolvePlayOnTv(
        PlayOnTvItem(
            kind: PlayOnTvKind.live,
            name: 'TSN 1',
            playlist: phoneRef,
            rawId: 'xt_live_100'),
        catalog);
    // Not the other provider's "TSN 1": the phone's own account's copy.
    expect((t as PlayOnTvChannel).channel.id, 'tv-pl-42::xt_live_100');
  });

  test('a live channel from a provider this TV lacks: same name elsewhere',
      () async {
    final t = await resolvePlayOnTv(
        const PlayOnTvItem(
            kind: PlayOnTvKind.live,
            name: 'cbc  toronto',
            playlist: PlayOnTvPlaylistRef(account: 'nope', id: 'x'),
            rawId: 'xt_live_9'),
        catalog);
    expect((t as PlayOnTvChannel).channel.id, 'tv-other::cbc.ca');
    expect(
        await resolvePlayOnTv(
            const PlayOnTvItem(kind: PlayOnTvKind.live, name: 'Nowhere TV'),
            catalog),
        isNull);
  });

  test('a movie by its catalog id under the TV\'s own playlist id', () async {
    final t = await resolvePlayOnTv(
        PlayOnTvItem(
            kind: PlayOnTvKind.movie,
            name: 'Dune',
            playlist: phoneRef,
            rawId: 'xt_vod_5'),
        catalog);
    expect((t as PlayOnTvChannel).channel.id, 'tv-pl-42::xt_vod_5');
    // Hidden / not in the catalog for this viewer: not found.
    expect(
        await resolvePlayOnTv(
            PlayOnTvItem(
                kind: PlayOnTvKind.movie,
                name: 'Hidden film',
                playlist: phoneRef,
                rawId: 'xt_vod_6'),
            catalog),
        isNull);
  });

  test('an episode by raw id, or by season and number', () async {
    final byId = await resolvePlayOnTv(
        PlayOnTvItem(
            kind: PlayOnTvKind.episode,
            name: 'S01E02',
            playlist: phoneRef,
            rawId: 'xt_ep_2',
            seriesId: 77,
            showName: 'Dark',
            season: 1,
            episode: 2),
        catalog);
    expect((byId as PlayOnTvEpisode).episode.rawId, 'xt_ep_2');
    expect(byId.episodes.all, hasLength(3));
    // Another provider's ids: the show by name, the episode by number.
    final byNumber = await resolvePlayOnTv(
        const PlayOnTvItem(
            kind: PlayOnTvKind.episode,
            name: 'Episode',
            rawId: 'xt_ep_555',
            showName: 'dark',
            season: 2,
            episode: 1),
        catalog);
    expect((byNumber as PlayOnTvEpisode).episode.rawId, 'xt_ep_9');
  });

  test('a show opens its page', () async {
    final t = await resolvePlayOnTv(
        PlayOnTvItem(
            kind: PlayOnTvKind.show,
            name: 'Dark',
            playlist: phoneRef,
            seriesId: 77),
        catalog);
    expect((t as PlayOnTvShowPage).show.id, 'tv-pl-42::series_77');
  });
}

class _Catalog implements PlayOnTvCatalog {
  _Catalog({
    required this.playlists,
    required this.liveChannels,
    required this.movies,
    required this.shows,
    required this.episodeList,
  });

  @override
  final List<PlaylistProfile> playlists;
  final List<Channel> liveChannels;
  final Map<String, Channel> movies;
  final List<XtreamSeries> shows;
  final List<Channel> episodeList;

  @override
  Future<List<Channel>> live() async => liveChannels;

  @override
  List<Channel> onDemand(String category) => const [];

  @override
  Future<Channel?> movie(String id) async => movies[id];

  @override
  Future<List<Channel>> moviesNamed(String name) async => [
        for (final m in movies.values)
          if (samePlayOnTvName(m.name, name)) m
      ];

  @override
  Future<XtreamSeries?> show(String id) async =>
      shows.where((s) => s.id == id).firstOrNull;

  @override
  Future<List<XtreamSeries>> showsNamed(String name) async => shows;

  @override
  Future<PlayOnTvEpisodes> episodes(XtreamSeries show) async {
    final seasonOf = <String, int>{};
    final numberOf = <String, int>{};
    for (final e in episodeList) {
      final m = RegExp(r'S(\d+)E(\d+)').firstMatch(e.name)!;
      seasonOf[e.id] = int.parse(m[1]!);
      numberOf[e.id] = int.parse(m[2]!);
    }
    return PlayOnTvEpisodes(episodeList, seasonOf, numberOf);
  }
}
