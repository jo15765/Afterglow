part of 'vesper_tools.dart';

// V-Musik from Vesper and AI apps (owner, 2026-12-05: "Does the AI MCP
// connector has any skill on the musik" -> "Yes and also create a XYZ
// playlist with # songs. And someone could even add artists names as
// references or specifications"). Search and play YouTube Music songs,
// albums, artists and radios, the player's buttons, the queue, likes, and
// the viewer's own V-Musik playlists: list, play, make one from songs the
// AI picked and / or reference artists (their songs + YouTube Music's radio
// of them), add to one. Never in an App Store build (kAppStoreBinary first,
// so the compiler leaves the music code out: tools/appstore/check_binary.py).

/// Tests: the YouTube Music client the music tool asks (the app's own when
/// null).
@visibleForTesting
YtmClient? debugMusicToolYtm;

YtmClient get _musicYtm => debugMusicToolYtm ?? YtmClient.instance;

/// Songs a playlist gets at once.
const _musicPlaylistMax = 100;

/// Albums / artists saved or taken out at once (a library backup comes in
/// several calls).
const _musicSaveMax = 100;

const _musicActions = [
  'search',
  'play',
  'pause',
  'resume',
  'next',
  'previous',
  'now_playing',
  'queue',
  'like',
  'playlists',
  'create_playlist',
  'add_to_playlist',
  'save',
  'unsave',
  'saved',
];

final _musicTool = VesperTool(
  name: 'music',
  description:
      'V-Musik, the app\'s music tab (songs from YouTube Music, played on '
      'this device): search songs, albums, artists and playlists; play a '
      'song (then a radio of songs like it), an album, an artist (their '
      'radio) or a playlist; pause / resume / next / previous; now_playing '
      '(the song and what comes next); queue songs; like a song; the '
      'viewer\'s own V-Musik playlists: list, play, make one '
      '(create_playlist: a name, how many songs, songs you pick for what '
      'the viewer described and / or reference artists that fill it up), '
      'add to one; the albums and artists saved in their Library: save '
      'many at once (from a backup too), unsave, saved lists them. Read '
      'vesper_help topic "music" before making playlists or saving.',
  schema: {
    'type': 'object',
    'properties': {
      'action': {'type': 'string', 'enum': _musicActions},
      'query': {
        'type': 'string',
        'description': 'search: the words to search. play / queue: play or '
            'queue the best match.',
      },
      'kind': {
        'type': 'string',
        'enum': ['all', 'songs', 'albums', 'artists', 'playlists'],
        'description': 'search: what to search (default all). saved: which '
            'to list (default all).',
      },
      'ref': {
        'type': 'string',
        'description': 'A ref from search, now_playing, playlists or saved '
            '("t3" a song, "c2" an album / artist / YouTube Music playlist, '
            '"p1" a V-Musik playlist; "liked" = the liked songs). play: what '
            'to play. like: the song (default the one playing). '
            'add_to_playlist: the playlist. save / unsave: one album / '
            'artist.',
      },
      'refs': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'queue / create_playlist / add_to_playlist: song refs. '
            'save / unsave: album / artist refs.',
      },
      'albums': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'save / unsave: albums, each "Artist - Album" (the '
            'artist makes the match sure). save looks each up on YouTube '
            'Music, unsave in the Library; the ones not found come back in '
            'not_found. At most $_musicSaveMax names and refs per call.',
      },
      'songs': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'queue / create_playlist / add_to_playlist: songs you '
            'picked, each "Artist - Title". Each is looked up on YouTube '
            'Music; the ones not found come back in not_found.',
      },
      'artists': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'create_playlist / add_to_playlist: reference '
            'artists. After your songs, their top songs and YouTube Music\'s '
            'radio of each (songs like theirs, by other artists too) fill '
            'it up to count. save / unsave: artists to save or take out, '
            'by name.',
      },
      'only_artists': {
        'type': 'boolean',
        'description': 'With artists: only those artists\' own songs.',
      },
      'name': {
        'type': 'string',
        'description': 'create_playlist: the new playlist\'s name. '
            'add_to_playlist: the playlist, by name (or ref).',
      },
      'count': {
        'type': 'integer',
        'description': 'create_playlist: how many songs (default 25, at '
            'most $_musicPlaylistMax). add_to_playlist: how many to add.',
      },
      'play_now': {
        'type': 'boolean',
        'description': 'create_playlist: start playing it.',
      },
      'next': {
        'type': 'boolean',
        'description': 'queue: right after the song playing (default: at '
            'the end).',
      },
      'shuffle': {
        'type': 'boolean',
        'description': 'play: an album or playlist in random order.',
      },
      'liked': {
        'type': 'boolean',
        'description': 'like: false = take the like away.',
      },
      'show': {
        'type': 'boolean',
        'description': 'play: also open Now playing on the TV.',
      },
      'limit': {
        'type': 'integer',
        'description': 'search: per kind, 1-20 (default 8).',
      },
    },
    'required': ['action'],
  },
  run: (box, args, caller) async {
    // A const first: App Store builds drop everything after it.
    if (kAppStoreBinary || !MusicPlayer.supported) {
      return {'error': 'V-Musik is not on this device.'};
    }
    final action = _str(args, 'action');
    try {
      return await switch (action) {
        'search' => _musicSearch(box, args),
        'play' => _musicPlay(box, args, caller),
        'pause' ||
        'resume' ||
        'next' ||
        'previous' =>
          _musicButton(box, action),
        'now_playing' => Future.value(_musicNowPlaying(box)),
        'queue' => _musicQueue(box, args, caller),
        'like' => _musicLike(box, args),
        'playlists' => Future.value(_musicPlaylists(box)),
        'create_playlist' => _musicCreatePlaylist(box, args, caller),
        'add_to_playlist' => _musicAddToPlaylist(box, args, caller),
        'save' => _musicSave(box, args, caller),
        'unsave' => _musicUnsave(box, args, caller),
        'saved' => Future.value(_musicSavedList(box, args)),
        _ => throw VesperToolError(
            'Unknown action. Actions: ${_musicActions.join(', ')}.'),
      };
    } on MusicUnavailable {
      throw VesperToolError("YouTube Music didn't answer. Try again.");
    }
  },
);

// ------------------------------------------------------------------ helpers

bool _musicFlag(Map<String, Object?> args, String key) =>
    args[key] == true || '${args[key]}'.toLowerCase() == 'true';

/// A list argument; a model may also send one string (one per line).
List<String> _musicStrings(Map<String, Object?> args, String key) {
  final v = args[key];
  final items = v is List
      ? v
      : v is String
          ? v.split(RegExp(r'[\n;]'))
          : const [];
  return [
    for (final s in items)
      if ('$s'.trim().isNotEmpty) '$s'.trim()
  ];
}

MusicLibrary _musicLibrary() =>
    MusicLibrary.instance ??
    (throw VesperToolError('V-Musik is not ready yet. Try again.'));

/// Kids profiles: no music videos anywhere (V-Musik's own rule).
List<MusicTrack> _musicKidsSafe(List<MusicTrack> songs) =>
    YtmClient.kidsProfile() ? MusicKids.items(songs) : songs;

String _musicClock(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
  return '${h > 0 ? '$h:' : ''}$mm:${sec.toString().padLeft(2, '0')}';
}

Map<String, Object?> _musicSong(VesperToolbox box, MusicTrack t) => {
      'ref': box.refFor(t),
      'title': t.title,
      if (t.artists.isNotEmpty) 'artists': t.artistLine,
      if (t.album != null && t.album!.isNotEmpty) 'album': t.album,
      if (t.duration != null) 'length': _musicClock(t.duration!),
      if (t.isVideo) 'video': true,
    };

Map<String, Object?> _musicCard(VesperToolbox box, MusicCollection c) => {
      'ref': box.refFor(c),
      'kind': c.kind.name,
      'title': c.title,
      if (c.subtitle != null && c.subtitle!.isNotEmpty) 'about': c.subtitle,
    };

String _musicFold(String s) =>
    TitleSearch.fold(s).replaceAll(RegExp(r'[^a-z0-9]'), '');

/// A song's title without its version: "(feat. ...)", "(Live)",
/// "(Z&E's Version)", "- Remastered 2011", "- Acoustic"... Only for telling
/// the same song twice apart (the live check: "Something in the Orange" and
/// its "(Z&E's Version)" both went in).
String _musicBaseTitle(String title) {
  final base = cleanSongTitle(title)
      .replaceAll(RegExp(r'\s*[\(\[][^\)\]]*[\)\]]'), '')
      .replaceAll(RegExp(r'\s+[-–—]\s+.*$'), '')
      .trim();
  return base.isEmpty ? title : base;
}

/// The top result's songs come without their artist when the top result is
/// the artist: name them, or the AI can't tell whose song it is.
List<MusicTrack> _musicTopSongs(MusicSearchResults r) {
  final top = r.top;
  if (top is! MusicCollection || top.kind != MusicCollectionKind.artist) {
    return r.topTracks;
  }
  return [
    for (final t in r.topTracks)
      t.artists.isNotEmpty
          ? t
          : MusicTrack(
              videoId: t.videoId,
              title: t.title,
              artists: [MusicArtistRef(top.title, top.id)],
              album: t.album,
              albumId: t.albumId,
              duration: t.duration,
              thumbnail: t.thumbnail,
              isVideo: t.isVideo)
  ];
}

/// The song a model named, "Artist - Title" (or the other way round, or
/// just words): YouTube Music's song search + the Spotify import's matcher
/// (same title, one of its artists).
Future<MusicTrack?> _musicFind(String pick) async {
  final parts = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(pick);
  final artist = parts?.group(1)?.trim();
  final title = parts?.group(2)?.trim();
  final results = _musicKidsSafe(
      await _musicYtm.searchSongs(artist == null ? pick : '$title $artist'));
  if (results.isEmpty) return null;
  if (artist == null || title == null) return results.first;
  return bestMatch((title: title, artists: [artist], length: null), results) ??
      bestMatch((title: artist, artists: [title], length: null), results);
}

/// One reference artist's songs: their top songs, then (references) YouTube
/// Music's radio of them, or (only_artists) more of their own songs. Null:
/// no such artist on YouTube Music.
Future<List<MusicTrack>?> _musicArtistSongs(String name,
    {required bool similar}) async {
  final ytm = _musicYtm;
  final found = await ytm.search(name);
  final top = found.top;
  final candidates = [
    if (top is MusicCollection && top.kind == MusicCollectionKind.artist) top,
    ...found.artists,
  ];
  if (candidates.isEmpty) return null;
  final wanted = _musicFold(name);
  final artist = candidates.firstWhere((a) => _musicFold(a.title) == wanted,
      orElse: () => candidates.first);
  final page = await ytm.page(artist.id);
  final own = [...page.tracks];
  if (!similar) {
    final all = page.allSongs;
    if (all != null) {
      try {
        own.addAll((await ytm.page(all.id, params: all.params)).tracks);
      } on MusicUnavailable {
        // The top songs alone.
      }
    }
    return _musicKidsSafe(own);
  }
  // The artist's Mix (or, without one, a radio of their first song).
  final radio = page.radio;
  final seed = radio?.videoId ?? own.firstOrNull?.videoId;
  if (seed == null) return _musicKidsSafe(own);
  var mix = const <MusicTrack>[];
  try {
    mix = (await ytm.radio(seed,
            playlistId: radio?.videoId == null ? null : radio?.playlistId,
            params: radio?.videoId == null ? null : radio?.params))
        .tracks;
  } on MusicUnavailable {
    // Their own songs alone.
  }
  return _musicKidsSafe([...own.take(2), ...mix, ...own.skip(2)]);
}

/// The songs for a playlist: [given] (refs) and the model's [picks] first,
/// in their order, then the reference [artists]' songs taken in turn, up to
/// [count]; the same song twice (another version) only once; [skip] = songs
/// already in the playlist.
Future<({List<MusicTrack> songs, List<String> notFound, List<String> noArtist})>
    _musicGather({
  required int count,
  List<MusicTrack> given = const [],
  List<String> picks = const [],
  List<String> artists = const [],
  bool onlyArtists = false,
  List<MusicTrack> skip = const [],
}) async {
  final out = <MusicTrack>[];
  final ids = <String>{};
  final names = <String>{};
  String nameOf(MusicTrack t) => '${_musicFold(_musicBaseTitle(t.title))}|'
      '${t.artists.isEmpty ? '' : _musicFold(t.artists.first.name)}';
  for (final t in skip) {
    ids.add(t.videoId);
    names.add(nameOf(t));
  }
  void add(MusicTrack t) {
    if (out.length >= count) return;
    if (ids.contains(t.videoId) || names.contains(nameOf(t))) return;
    ids.add(t.videoId);
    names.add(nameOf(t));
    out.add(t);
  }

  for (final t in _musicKidsSafe(given)) {
    add(t);
  }

  // The model's own picks, four lookups at a time.
  final found = List<MusicTrack?>.filled(picks.length, null);
  var next = 0, failures = 0;
  Future<void> worker() async {
    while (next < picks.length) {
      final i = next++;
      try {
        found[i] = await _musicFind(picks[i]);
      } on MusicUnavailable {
        failures++;
      }
    }
  }

  await Future.wait([for (var w = 0; w < 4; w++) worker()]);
  if (picks.isNotEmpty && failures == picks.length) {
    throw const MusicUnavailable('every lookup failed');
  }
  final notFound = <String>[];
  for (final (i, t) in found.indexed) {
    if (t == null) {
      notFound.add(picks[i]);
    } else {
      add(t);
    }
  }

  // Reference artists fill the rest, one song of each in turn.
  final noArtist = <String>[];
  if (out.length < count && artists.isNotEmpty) {
    final pools = await Future.wait([
      for (final a in artists)
        _musicArtistSongs(a, similar: !onlyArtists)
            .catchError((Object _) => null, test: (e) => e is MusicUnavailable)
    ]);
    final lists = <List<MusicTrack>>[];
    for (final (i, pool) in pools.indexed) {
      if (pool == null || pool.isEmpty) {
        noArtist.add(artists[i]);
      } else {
        lists.add(pool);
      }
    }
    for (var row = 0;
        out.length < count && lists.any((l) => row < l.length);
        row++) {
      for (final l in lists) {
        if (row < l.length) add(l[row]);
      }
    }
  }
  return (songs: out, notFound: notFound, noArtist: noArtist);
}

/// Song refs from [args]' refs (songs only).
List<MusicTrack> _musicRefSongs(VesperToolbox box, Map<String, Object?> args) {
  final out = <MusicTrack>[];
  for (final ref in _musicStrings(args, 'refs')) {
    final item = box.lookup(ref);
    if (item is! MusicTrack) {
      throw VesperToolError('$ref is not a song ref: search again.');
    }
    out.add(item);
  }
  return out;
}

// ------------------------------------------------------------------ actions

Future<Map<String, Object?>> _musicSearch(
    VesperToolbox box, Map<String, Object?> args) async {
  final query = _str(args, 'query');
  if (query.isEmpty) throw VesperToolError('query is required.');
  final kind = _str(args, 'kind').isEmpty ? 'all' : _str(args, 'kind');
  final limit = _int(args, 'limit', 8, max: 20);
  if (kind == 'songs') {
    final songs = _musicKidsSafe(await _musicYtm.searchSongs(query));
    return {
      'songs': [for (final t in songs.take(limit)) _musicSong(box, t)],
      if (songs.isEmpty) 'note': 'No song found.',
    };
  }
  final r = await _musicYtm.search(query);
  final seen = <String>{};
  final songs = [
    for (final t in _musicKidsSafe([..._musicTopSongs(r), ...r.songs]))
      if (seen.add(t.videoId)) t
  ];
  final top = r.top;
  final all = kind == 'all';
  return {
    if (all && top is MusicTrack && !(top.isVideo && YtmClient.kidsProfile()))
      'top': _musicSong(box, top)
    else if (all && top is MusicCollection)
      'top': _musicCard(box, top),
    if (all) 'songs': [for (final t in songs.take(limit)) _musicSong(box, t)],
    if (all || kind == 'albums')
      'albums': [for (final c in r.albums.take(limit)) _musicCard(box, c)],
    if (all || kind == 'artists')
      'artists': [for (final c in r.artists.take(limit)) _musicCard(box, c)],
    if (all || kind == 'playlists')
      'playlists': [
        for (final c in r.playlists.take(limit)) _musicCard(box, c)
      ],
    if (r.isEmpty) 'note': 'Nothing found.',
  };
}

Future<Map<String, Object?>> _musicPlay(
    VesperToolbox box, Map<String, Object?> args, VesperCaller caller) async {
  final player = MusicPlayer.instance;
  final shuffle = _musicFlag(args, 'shuffle');
  final ref = _str(args, 'ref');
  Object? item;
  if (ref.toLowerCase() == 'liked') {
    item = 'liked';
  } else if (ref.isNotEmpty) {
    item = box.lookup(ref);
    if (item == null) throw VesperToolError('Unknown ref $ref: search again.');
  } else {
    final query = _str(args, 'query');
    if (query.isEmpty) throw VesperToolError('ref or query is required.');
    final r = await _musicYtm.search(query);
    final songs = _musicKidsSafe([..._musicTopSongs(r), ...r.songs]);
    final top = r.top;
    item = top is MusicCollection
        ? top
        : top is MusicTrack && _musicKidsSafe([top]).isNotEmpty
            ? top
            : songs.firstOrNull;
    if (item == null) throw VesperToolError('Nothing found for "$query".');
  }

  late final String title;
  late final String what;
  switch (item) {
    case MusicTrack t:
      title = t.title;
      await _confirmRemote(
          box, caller, 'An AI app wants to play {title}.', {'title': title});
      await player.playSong(t);
      what = 'the song, then a radio of songs like it';
    case MusicCollection c when c.kind == MusicCollectionKind.artist:
      title = c.title;
      final page = await _musicYtm.page(c.id);
      await _confirmRemote(
          box, caller, 'An AI app wants to play {title}.', {'title': title});
      final radio = page.radio;
      if (radio != null && radio.videoId != null && !shuffle) {
        await player.playRadio(radio, from: title);
        what = 'the artist\'s radio';
      } else {
        final songs = _musicKidsSafe(page.tracks);
        if (songs.isEmpty) throw VesperToolError('No songs for $title.');
        await player.playList(songs, from: title, shuffled: shuffle);
        what = 'the artist\'s top songs';
      }
    case MusicCollection c:
      title = c.title;
      final songs =
          _musicKidsSafe((await _musicYtm.page(c.id, params: c.params)).tracks);
      if (songs.isEmpty) {
        throw VesperToolError('No songs to play in $title (a mood or genre '
            'page: open it with open section music instead).');
      }
      await _confirmRemote(
          box, caller, 'An AI app wants to play {title}.', {'title': title});
      await player.playList(songs, from: title, shuffled: shuffle);
      what = '${songs.length} songs';
    case MusicPlaylist p:
      title = p.name;
      final songs = _musicKidsSafe(_musicLibrary().tracksOf(p.id));
      if (songs.isEmpty) throw VesperToolError('$title has no songs.');
      await _confirmRemote(
          box, caller, 'An AI app wants to play {title}.', {'title': title});
      await player.playList(songs, from: title, shuffled: shuffle);
      what = '${songs.length} songs';
    case 'liked':
      title = tr('Liked songs');
      final songs = _musicKidsSafe(_musicLibrary().liked);
      if (songs.isEmpty) throw VesperToolError('No liked songs yet.');
      await _confirmRemote(
          box, caller, 'An AI app wants to play {title}.', {'title': title});
      await player.playList(songs, from: title, shuffled: shuffle);
      what = '${songs.length} songs';
    default:
      throw VesperToolError('$ref is not something V-Musik plays.');
  }
  if (_musicFlag(args, 'show')) MusicPlayer.openNowPlaying?.call();
  return {'playing': title, 'plays': what};
}

Future<Map<String, Object?>> _musicButton(
    VesperToolbox box, String action) async {
  final player = MusicPlayer.instance;
  if (!player.active) {
    throw VesperToolError('Nothing is playing in V-Musik. Use play.');
  }
  switch (action) {
    case 'pause':
      await player.pause();
    case 'resume':
      await player.play();
    case 'next':
      await player.next();
    case 'previous':
      await player.previous();
  }
  return {'done': action, ..._musicNowPlaying(box)};
}

Map<String, Object?> _musicNowPlaying(VesperToolbox box) {
  final player = MusicPlayer.instance;
  final song = player.current;
  if (song == null) {
    return {'state': 'stopped', 'note': 'Nothing in V-Musik.'};
  }
  final length = player.duration ?? song.duration;
  return {
    'state': player.playWhenReady ? 'playing' : 'paused',
    'song': _musicSong(box, song),
    'at': _musicClock(player.position),
    if (length != null) 'of': _musicClock(length),
    if (player.from != null) 'from': player.from,
    if (player.shuffle) 'shuffle': true,
    if (player.repeat.name != 'off') 'repeat': player.repeat.name,
    'next': [
      for (final t in player.queue.skip(player.index + 1).take(10))
        _musicSong(box, t)
    ],
    'songs_after': player.queue.length - player.index - 1,
  };
}

Future<Map<String, Object?>> _musicQueue(
    VesperToolbox box, Map<String, Object?> args, VesperCaller caller) async {
  final songs = [..._musicRefSongs(box, args)];
  final notFound = <String>[];
  final query = _str(args, 'query');
  for (final pick in [
    ..._musicStrings(args, 'songs'),
    if (query.isNotEmpty) query
  ]) {
    final t = await _musicFind(pick);
    if (t == null) {
      notFound.add(pick);
    } else {
      songs.add(t);
    }
  }
  if (songs.isEmpty) {
    throw VesperToolError(notFound.isEmpty
        ? 'refs, songs or query is required.'
        : 'None found on YouTube Music: ${notFound.join('; ')}.');
  }
  final player = MusicPlayer.instance;
  if (!player.active) {
    // Nothing playing: the first one starts the music.
    await _confirmRemote(box, caller, 'An AI app wants to play {title}.',
        {'title': songs.first.title});
  }
  final next = _musicFlag(args, 'next');
  if (next) {
    for (final t in songs.reversed) {
      await player.playNext(t);
    }
  } else {
    for (final t in songs) {
      await player.addToQueue(t);
    }
  }
  return {
    'queued': [for (final t in songs) '${t.artistLine} - ${t.title}'],
    'where': next ? 'right after the song playing' : 'at the end',
    if (notFound.isNotEmpty) 'not_found': notFound,
  };
}

Future<Map<String, Object?>> _musicLike(
    VesperToolbox box, Map<String, Object?> args) async {
  final library = _musicLibrary();
  final ref = _str(args, 'ref');
  final item = ref.isEmpty ? MusicPlayer.instance.current : box.lookup(ref);
  if (item is! MusicTrack) {
    throw VesperToolError(ref.isEmpty
        ? 'Nothing is playing: give the song\'s ref.'
        : '$ref is not a song ref.');
  }
  final liked = !(args['liked'] == false || '${args['liked']}' == 'false');
  await library.setLiked(item, liked);
  return {'song': '${item.artistLine} - ${item.title}', 'liked': liked};
}

Map<String, Object?> _musicPlaylists(VesperToolbox box) {
  final library = _musicLibrary();
  return {
    'liked_songs': library.liked.length,
    'playlists': [
      for (final p in library.playlists)
        {'ref': box.refFor(p), 'name': p.name, 'songs': p.songs.length}
    ],
    'note': 'play ref plays one; ref "liked" plays the liked songs.',
  };
}

Future<Map<String, Object?>> _musicCreatePlaylist(
    VesperToolbox box, Map<String, Object?> args, VesperCaller caller) async {
  final library = _musicLibrary();
  final name = _str(args, 'name');
  if (name.isEmpty) throw VesperToolError('name is required.');
  final given = _musicRefSongs(box, args);
  final picks = _musicStrings(args, 'songs');
  final artists = _musicStrings(args, 'artists');
  if (given.isEmpty && picks.isEmpty && artists.isEmpty) {
    throw VesperToolError('Give songs (your picks, each "Artist - Title"), '
        'refs and / or reference artists. Read vesper_help topic "music".');
  }
  final count = _int(args, 'count', 25, max: _musicPlaylistMax);
  final got = await _musicGather(
      count: count,
      given: given,
      picks: picks,
      artists: artists,
      onlyArtists: _musicFlag(args, 'only_artists'));
  if (got.songs.isEmpty) {
    throw VesperToolError('No song found on YouTube Music for that.'
        '${got.notFound.isEmpty ? '' : ' Not found: ${got.notFound.join('; ')}.'}');
  }
  await _confirmRemote(
      box,
      caller,
      'An AI app wants to make the V-Musik playlist "{name}" with {count} '
      'songs.',
      {'name': name, 'count': got.songs.length});
  final list = await library.createPlaylist(name, songs: got.songs);
  final play = _musicFlag(args, 'play_now');
  if (play) {
    await MusicPlayer.instance.playList(got.songs, from: list.name);
  }
  return {
    'created': list.name,
    'ref': box.refFor(list),
    'songs': [for (final t in got.songs) '${t.artistLine} - ${t.title}'],
    if (got.songs.length < count)
      'note': 'Only ${got.songs.length} of the $count songs asked: give more '
          'songs or artists and use add_to_playlist.',
    if (got.notFound.isNotEmpty) 'not_found': got.notFound,
    if (got.noArtist.isNotEmpty) 'artists_not_found': got.noArtist,
    if (play) 'playing': true,
  };
}

Future<Map<String, Object?>> _musicAddToPlaylist(
    VesperToolbox box, Map<String, Object?> args, VesperCaller caller) async {
  final library = _musicLibrary();
  final ref = _str(args, 'ref');
  final name = _str(args, 'name');
  MusicPlaylist? list;
  if (ref.isNotEmpty) {
    final item = box.lookup(ref);
    if (item is MusicPlaylist) list = library.playlist(item.id);
  } else if (name.isNotEmpty) {
    final wanted = _musicFold(name);
    list = library.playlists
        .where((p) => _musicFold(p.name) == wanted)
        .firstOrNull;
  }
  if (list == null) {
    throw VesperToolError('No such V-Musik playlist. Playlists: '
        '${library.playlists.map((p) => p.name).join('; ')}.');
  }
  final given = _musicRefSongs(box, args);
  final picks = _musicStrings(args, 'songs');
  final artists = _musicStrings(args, 'artists');
  if (given.isEmpty && picks.isEmpty && artists.isEmpty) {
    throw VesperToolError('Give songs, refs and / or reference artists.');
  }
  final count = _int(args, 'count',
      given.length + picks.length > 0 ? given.length + picks.length : 10,
      max: _musicPlaylistMax);
  final got = await _musicGather(
      count: count,
      given: given,
      picks: picks,
      artists: artists,
      onlyArtists: _musicFlag(args, 'only_artists'),
      skip: library.tracksOf(list.id));
  if (got.songs.isEmpty) {
    throw VesperToolError('Nothing new to add (already in it or not found).'
        '${got.notFound.isEmpty ? '' : ' Not found: ${got.notFound.join('; ')}.'}');
  }
  await _confirmRemote(
      box,
      caller,
      'An AI app wants to add {count} songs to the V-Musik playlist '
      '"{name}".',
      {'name': list.name, 'count': got.songs.length});
  await library.addToPlaylist(list.id, got.songs);
  return {
    'playlist': list.name,
    'added': [for (final t in got.songs) '${t.artistLine} - ${t.title}'],
    'songs_now': (library.playlist(list.id)?.songs.length ?? 0),
    if (got.notFound.isNotEmpty) 'not_found': got.notFound,
    if (got.noArtist.isNotEmpty) 'artists_not_found': got.noArtist,
  };
}

// ------------------------------------------- saved albums and artists
//
// A viewer's AI filling V-Musik's Library from a backup (Discord, 2026-12-06:
// "add save album and save artist to the AI tools. Once they do, I can fill
// those sections in one go from your backup").

/// An artist's name to compare: folded, a leading "The" left out ("The
/// Beatles" = "Beatles").
String _musicArtistKey(String name) => _musicFold(
    name.trim().replaceFirst(RegExp(r'^the\s+', caseSensitive: false), ''));

/// The album among [albums] titled [title] (an edition like "(Deluxe)" or
/// "- Remastered" aside) by [artist] (in the card's line, "Album • Norah
/// Jones • 2002"). With an artist, one title starting with the other counts
/// too; without one, only the same title.
MusicCollection? _musicAlbumNamed(
    Iterable<MusicCollection> albums, String title, String? artist) {
  final want = _musicFold(_musicBaseTitle(title));
  if (want.isEmpty) return null;
  final who = artist == null ? null : _musicArtistKey(artist);
  bool by(MusicCollection c) =>
      who == null || _musicFold(c.subtitle ?? '').contains(who);
  final list = [
    for (final c in albums)
      if (c.kind == MusicCollectionKind.album) c
  ];
  for (final c in list) {
    if (_musicFold(_musicBaseTitle(c.title)) == want && by(c)) return c;
  }
  if (who == null) return null;
  for (final c in list) {
    final t = _musicFold(_musicBaseTitle(c.title));
    if (t.isNotEmpty && (t.startsWith(want) || want.startsWith(t)) && by(c)) {
      return c;
    }
  }
  return null;
}

/// "Artist - Album" split (the other way round is tried by the callers), or
/// just a title.
({String title, String? artist}) _musicAlbumParts(String pick) {
  final m = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(pick);
  if (m == null) return (title: pick.trim(), artist: null);
  return (title: m.group(2)!.trim(), artist: m.group(1)!.trim());
}

/// The album a model named: YouTube Music's search, then [_musicAlbumNamed]
/// both ways round. A wrong album saved is worse than one not found.
Future<MusicCollection?> _musicFindAlbum(String pick) async {
  final p = _musicAlbumParts(pick);
  final r = await _musicYtm
      .search(p.artist == null ? p.title : '${p.title} ${p.artist}');
  final top = r.top;
  final albums = [
    if (top is MusicCollection && top.kind == MusicCollectionKind.album) top,
    ...r.albums,
  ];
  if (p.artist == null) return _musicAlbumNamed(albums, p.title, null);
  return _musicAlbumNamed(albums, p.title, p.artist) ??
      _musicAlbumNamed(albums, p.artist!, p.title);
}

/// The artist a model named: YouTube Music's top card and artists, the same
/// name only.
Future<MusicCollection?> _musicFindArtist(String name) async {
  final r = await _musicYtm.search(name);
  final top = r.top;
  final want = _musicArtistKey(name);
  return [
    if (top is MusicCollection && top.kind == MusicCollectionKind.artist) top,
    ...r.artists,
  ].where((a) => _musicArtistKey(a.title) == want).firstOrNull;
}

/// Album / artist refs from ref + refs (a YouTube Music playlist saves too).
List<MusicCollection> _musicRefCollections(
    VesperToolbox box, Map<String, Object?> args) {
  final out = <MusicCollection>[];
  for (final ref in [
    if (_str(args, 'ref').isNotEmpty) _str(args, 'ref'),
    ..._musicStrings(args, 'refs'),
  ]) {
    final item = box.lookup(ref);
    if (item is! MusicCollection || item.kind == MusicCollectionKind.mood) {
      throw VesperToolError('$ref is not an album / artist ref: search again.');
    }
    out.add(item);
  }
  return out;
}

String _musicSavedName(MusicCollection c) =>
    c.subtitle == null || c.subtitle!.isEmpty
        ? '${c.kind.name}: ${c.title}'
        : '${c.kind.name}: ${c.title} (${c.subtitle})';

Future<Map<String, Object?>> _musicSave(
    VesperToolbox box, Map<String, Object?> args, VesperCaller caller) async {
  final library = _musicLibrary();
  final given = _musicRefCollections(box, args);
  final albums = _musicStrings(args, 'albums');
  final artists = _musicStrings(args, 'artists');
  final asked = given.length + albums.length + artists.length;
  if (asked == 0) {
    throw VesperToolError('Give albums ("Artist - Album"), artists (names) '
        'and / or album / artist refs.');
  }
  if (asked > _musicSaveMax) {
    throw VesperToolError('At most $_musicSaveMax at once ($asked given): '
        'send the rest in another call.');
  }

  // Four lookups at a time, as for playlists.
  final picks = [
    for (final a in albums) (name: a, album: true),
    for (final a in artists) (name: a, album: false),
  ];
  final found = List<MusicCollection?>.filled(picks.length, null);
  var next = 0, failures = 0;
  Future<void> worker() async {
    while (next < picks.length) {
      final i = next++;
      try {
        found[i] = picks[i].album
            ? await _musicFindAlbum(picks[i].name)
            : await _musicFindArtist(picks[i].name);
      } on MusicUnavailable {
        failures++;
      }
    }
  }

  await Future.wait([for (var w = 0; w < 4; w++) worker()]);
  if (picks.isNotEmpty && failures == picks.length && given.isEmpty) {
    throw const MusicUnavailable('every lookup failed');
  }

  final notFound = <String>[];
  final items = [...given];
  for (final (i, c) in found.indexed) {
    if (c == null) {
      notFound.add(picks[i].name);
    } else {
      items.add(c);
    }
  }
  final seen = <String>{};
  final fresh = <MusicCollection>[];
  final already = <String>[];
  for (final c in items) {
    if (!seen.add(c.id)) continue;
    if (library.isSaved(c.id)) {
      already.add(_musicSavedName(c));
    } else {
      fresh.add(c);
    }
  }
  if (fresh.isNotEmpty) {
    await _confirmRemote(
        box,
        caller,
        'An AI app wants to save {count} albums and artists to your V-Musik '
        'library.',
        {'count': fresh.length});
    await library.setSavedMany(fresh, true);
  }
  return {
    'saved': [for (final c in fresh) _musicSavedName(c)],
    if (already.isNotEmpty) 'already_saved': already,
    if (notFound.isNotEmpty) 'not_found': notFound,
    'library_now': library.saved.length,
    if (fresh.isEmpty) 'note': 'Nothing new to save.',
  };
}

Future<Map<String, Object?>> _musicUnsave(
    VesperToolbox box, Map<String, Object?> args, VesperCaller caller) async {
  final library = _musicLibrary();
  final saved = library.saved;
  final hits = <MusicCollection>[];
  final notFound = <String>[];
  for (final c in _musicRefCollections(box, args)) {
    if (library.isSaved(c.id)) {
      hits.add(c);
    } else {
      notFound.add(c.title);
    }
  }
  for (final pick in _musicStrings(args, 'albums')) {
    final p = _musicAlbumParts(pick);
    final c = p.artist == null
        ? _musicAlbumNamed(saved, p.title, null)
        : _musicAlbumNamed(saved, p.title, p.artist) ??
            _musicAlbumNamed(saved, p.artist!, p.title);
    if (c == null) {
      notFound.add(pick);
    } else {
      hits.add(c);
    }
  }
  for (final name in _musicStrings(args, 'artists')) {
    final want = _musicArtistKey(name);
    final c = saved
        .where((a) =>
            a.kind == MusicCollectionKind.artist &&
            _musicArtistKey(a.title) == want)
        .firstOrNull;
    if (c == null) {
      notFound.add(name);
    } else {
      hits.add(c);
    }
  }
  final seen = <String>{};
  final out = [
    for (final c in hits)
      if (seen.add(c.id)) c
  ];
  if (out.isEmpty) {
    if (notFound.isEmpty) {
      throw VesperToolError('Give albums ("Artist - Album"), artists (names) '
          'and / or refs from saved.');
    }
    return {
      'removed': const <String>[],
      'not_found': notFound,
      'note': 'None of those is saved: saved lists the Library.',
    };
  }
  if (out.length > _musicSaveMax) {
    throw VesperToolError('At most $_musicSaveMax at once.');
  }
  await _confirmRemote(
      box,
      caller,
      'An AI app wants to remove {count} albums and artists from your V-Musik '
      'library.',
      {'count': out.length});
  await library.setSavedMany(out, false);
  return {
    'removed': [for (final c in out) _musicSavedName(c)],
    if (notFound.isNotEmpty) 'not_found': notFound,
    'library_now': library.saved.length,
  };
}

/// The Library's saved albums, artists and YouTube Music playlists, newest
/// first, with refs (play one, or unsave it).
Map<String, Object?> _musicSavedList(
    VesperToolbox box, Map<String, Object?> args) {
  final saved = _musicLibrary().saved;
  final kind = _str(args, 'kind');
  const most = 300;
  List<MusicCollection> of(MusicCollectionKind k) => [
        for (final c in saved)
          if (c.kind == k) c
      ];
  final groups = <String, List<MusicCollection>>{
    if (kind.isEmpty || kind == 'all' || kind == 'albums')
      'albums': of(MusicCollectionKind.album),
    if (kind.isEmpty || kind == 'all' || kind == 'artists')
      'artists': of(MusicCollectionKind.artist),
    if (kind.isEmpty || kind == 'all' || kind == 'playlists')
      'playlists': of(MusicCollectionKind.playlist),
  };
  final cut = groups.values.any((l) => l.length > most);
  return {
    for (final e in groups.entries)
      e.key: [for (final c in e.value.take(most)) _musicCard(box, c)],
    'counts': {for (final e in groups.entries) e.key: e.value.length},
    if (cut) 'note': 'The first $most of each, newest first.',
  };
}
