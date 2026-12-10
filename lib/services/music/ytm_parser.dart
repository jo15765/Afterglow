// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'music_models.dart';

/// Reads YouTube Music's own answers (InnerTube, the WEB_REMIX client) into
/// V-Musik's data. Every reader is lenient: an item it can't read is left
/// out, never an error (YouTube Music changes its pages often).

const _dot = '•';

/// Every value under [key], anywhere in [json], in document order.
Iterable<Map> findAll(Object? json, String key) sync* {
  if (json is Map) {
    for (final e in json.entries) {
      if (e.key == key && e.value is Map) {
        yield e.value as Map;
      } else {
        yield* findAll(e.value, key);
      }
    }
  } else if (json is List) {
    for (final x in json) {
      yield* findAll(x, key);
    }
  }
}

Object? _at(Object? json, List<Object> path) {
  Object? o = json;
  for (final p in path) {
    if (p is String && o is Map) {
      o = o[p];
    } else if (p is int && o is List && p < o.length) {
      o = o[p];
    } else {
      return null;
    }
  }
  return o;
}

List<Map> _runs(Object? text) => [
      for (final r in (_at(text, ['runs']) as List?) ?? const [])
        if (r is Map) r
    ];

String runsText(Object? text) {
  final simple = _at(text, ['simpleText']);
  if (simple is String) return simple;
  return _runs(text).map((r) => '${r['text'] ?? ''}').join();
}

String? _pageType(Map run) => _at(run, [
      'navigationEndpoint',
      'browseEndpoint',
      'browseEndpointContextSupportedConfigs',
      'browseEndpointContextMusicConfig',
      'pageType'
    ]) as String?;

String? _browseId(Map run) =>
    _at(run, ['navigationEndpoint', 'browseEndpoint', 'browseId']) as String?;

/// The thumbnail closest above [target] px (else the biggest).
String? bestThumbnail(Object? thumbnails, {int target = 226}) {
  final list = [
    for (final t in (thumbnails as List?) ?? const [])
      if (t is Map && t['url'] is String) t
  ];
  if (list.isEmpty) return null;
  list.sort((a, b) =>
      ((a['width'] as num?) ?? 0).compareTo((b['width'] as num?) ?? 0));
  final pick = list.firstWhere((t) => ((t['width'] as num?) ?? 0) >= target,
      orElse: () => list.last);
  final url = pick['url'] as String;
  return url.startsWith('//') ? 'https:$url' : url;
}

/// "6:10" / "1:02:03" -> its length.
Duration? clockDuration(String? text) {
  if (text == null) return null;
  final t = text.trim();
  if (!RegExp(r'^\d{1,2}(:\d{2}){1,2}$').hasMatch(t)) return null;
  var seconds = 0;
  for (final part in t.split(':')) {
    seconds = seconds * 60 + int.parse(part);
  }
  return Duration(seconds: seconds);
}

/// A byline's runs cut at the " • " separators.
List<List<Map>> _segments(List<Map> runs) {
  final out = <List<Map>>[[]];
  for (final r in runs) {
    final text = '${r['text'] ?? ''}';
    if (text.trim() == _dot) {
      out.add([]);
    } else {
      out.last.add(r);
    }
  }
  return out.where((s) => s.isNotEmpty).toList();
}

/// The artists in a byline segment (named runs, separators dropped).
List<MusicArtistRef> _artistsOf(List<Map> segment) => [
      for (final r in segment)
        if (!RegExp(r'^\s*(,|&|and|×|x)\s*$').hasMatch('${r['text'] ?? ''}') &&
            '${r['text'] ?? ''}'.trim().isNotEmpty)
          MusicArtistRef('${r['text']}'.trim(), _browseId(r))
    ];

/// A song row (search results, shelves, album / playlist pages).
///
/// [searchRow]: search results and suggestions start their line with the
/// row's kind ("Song", "Video", "Titre"... in the viewer's language),
/// skipped. [page]: an album page's rows have no picture, album or (often)
/// artist of their own: the page's are used.
MusicTrack? trackFromListItem(Map item,
    {bool searchRow = false, MusicPage? page}) {
  final columns = [
    for (final c in (item['flexColumns'] as List?) ?? const [])
      if (c is Map) c['musicResponsiveListItemFlexColumnRenderer']
  ];
  if (columns.isEmpty) return null;
  final titleRuns = _runs(_at(columns.first, ['text']));
  final videoId = (_at(item, ['playlistItemData', 'videoId']) ??
      _at(titleRuns.firstOrNull,
          ['navigationEndpoint', 'watchEndpoint', 'videoId'])) as String?;
  if (videoId == null || videoId.isEmpty) return null;
  final title = runsText(_at(columns.first, ['text'])).trim();
  var artists = <MusicArtistRef>[];
  String? album, albumId;
  Duration? duration;
  for (final (c, column) in columns.skip(1).indexed) {
    final segments = _segments(_runs(_at(column, ['text'])));
    for (final (i, segment) in segments.indexed) {
      if (searchRow && c == 0 && i == 0 && segments.length > 1) continue;
      final types = segment.map(_pageType).whereType<String>().toSet();
      final text = segment.map((r) => '${r['text'] ?? ''}').join().trim();
      if (text.isEmpty) continue;
      if (types.contains('MUSIC_PAGE_TYPE_ALBUM')) {
        album = text;
        albumId = segment.map(_browseId).whereType<String>().firstOrNull;
      } else if (clockDuration(text) case final d?) {
        duration = d;
      } else if (types.contains('MUSIC_PAGE_TYPE_ARTIST') ||
          types.contains('MUSIC_PAGE_TYPE_USER_CHANNEL')) {
        artists = _artistsOf(segment);
      } else if (artists.isEmpty && c == 0 && !_isStat(text)) {
        // An artist without a page of its own ("Song • Artist").
        artists = _artistsOf(segment);
      }
    }
  }
  // Album and playlist pages put the length in a fixed column.
  duration ??= clockDuration(runsText(_at(item, [
    'fixedColumns',
    0,
    'musicResponsiveListItemFixedColumnRenderer',
    'text'
  ])));
  return MusicTrack(
    videoId: videoId,
    title: title,
    artists: artists.isEmpty ? (page?.artists ?? const []) : artists,
    album:
        album ?? (page?.kind == MusicCollectionKind.album ? page!.title : null),
    albumId:
        albumId ?? (page?.kind == MusicCollectionKind.album ? page!.id : null),
    duration: duration,
    thumbnail: bestThumbnail(_at(item, [
          'thumbnail',
          'musicThumbnailRenderer',
          'thumbnail',
          'thumbnails'
        ])) ??
        (page?.kind == MusicCollectionKind.album ? page!.thumbnail : null),
    isVideo: isMusicVideo(videoTypeOf(item)),
  );
}

/// "403M plays", "1,2 Mrd. Aufrufe", "2013": numbers, not names.
bool _isStat(String text) => RegExp(r'^\d').hasMatch(text);

/// YouTube Music's kind of a row's video: ATV = a song (art track), OMV /
/// UGC = a music video, PODCAST_EPISODE.
String? videoTypeOf(Map item) {
  for (final w in findAll(item, 'watchEndpoint')) {
    final type = _at(w, [
      'watchEndpointMusicSupportedConfigs',
      'watchEndpointMusicConfig',
      'musicVideoType'
    ]);
    if (type is String) return type;
  }
  return null;
}

/// [videoTypeOf] says a music video (a label's official video or anyone's
/// upload), not a song's own track.
bool isMusicVideo(String? type) =>
    type != null && (type.contains('OMV') || type.contains('UGC'));

/// A queue / radio row (the `next` answer); [musicVideoId]: the song's
/// paired video ([parseQueue]).
MusicTrack? trackFromPanel(Map v, {String? musicVideoId}) {
  final videoId = v['videoId'];
  if (videoId is! String || videoId.isEmpty) return null;
  final byline = _segments(_runs(v['longBylineText'] ?? v['shortBylineText']));
  String? album, albumId;
  var artists = <MusicArtistRef>[];
  for (final (i, segment) in byline.indexed) {
    final types = segment.map(_pageType).whereType<String>().toSet();
    final text = segment.map((r) => '${r['text'] ?? ''}').join().trim();
    if (types.contains('MUSIC_PAGE_TYPE_ALBUM')) {
      album = text;
      albumId = segment.map(_browseId).whereType<String>().firstOrNull;
    } else if (i == 0) {
      artists = _artistsOf(segment);
    }
  }
  return MusicTrack(
    videoId: videoId,
    title: runsText(v['title']).trim(),
    artists: artists,
    album: album,
    albumId: albumId,
    duration: clockDuration(runsText(v['lengthText'])),
    thumbnail: bestThumbnail(_at(v, ['thumbnail', 'thumbnails'])),
    isVideo: isMusicVideo(videoTypeOf(v)),
    musicVideoId: musicVideoId,
  );
}

MusicCollectionKind? _kindOf(String? pageType, String id) {
  switch (pageType) {
    case 'MUSIC_PAGE_TYPE_ALBUM':
    case 'MUSIC_PAGE_TYPE_AUDIOBOOK':
      return MusicCollectionKind.album;
    case 'MUSIC_PAGE_TYPE_PLAYLIST':
      return MusicCollectionKind.playlist;
    case 'MUSIC_PAGE_TYPE_ARTIST':
    case 'MUSIC_PAGE_TYPE_USER_CHANNEL':
      return MusicCollectionKind.artist;
  }
  if (id.startsWith('MPRE')) return MusicCollectionKind.album;
  if (id.startsWith('VL') || id.startsWith('RD') || id.startsWith('PL')) {
    return MusicCollectionKind.playlist;
  }
  if (id.startsWith('UC')) return MusicCollectionKind.artist;
  return null;
}

/// A card (shelves): a song, or an album / playlist / artist.
Object? itemFromTwoRow(Map t) {
  final title = runsText(t['title']).trim();
  final thumb = bestThumbnail(_at(t, [
    'thumbnailRenderer',
    'musicThumbnailRenderer',
    'thumbnail',
    'thumbnails'
  ]));
  final subtitleRuns = _runs(t['subtitle']);
  final subtitle = runsText(t['subtitle']).trim();
  final videoId =
      _at(t, ['navigationEndpoint', 'watchEndpoint', 'videoId']) as String?;
  if (videoId != null) {
    final segments = _segments(subtitleRuns);
    final named = segments.firstWhere(
        (s) => s.any((r) => _pageType(r) == 'MUSIC_PAGE_TYPE_ARTIST'),
        orElse: () => segments.length > 1 ? segments[1] : const []);
    return MusicTrack(
      videoId: videoId,
      title: title,
      artists: _artistsOf(named),
      thumbnail: thumb,
      isVideo: isMusicVideo(videoTypeOf(t)),
    );
  }
  final browse = _at(t, ['navigationEndpoint', 'browseEndpoint']);
  if (browse is! Map) return null;
  final id = browse['browseId'];
  if (id is! String || id.isEmpty) return null;
  final pageType = _at(browse, [
    'browseEndpointContextSupportedConfigs',
    'browseEndpointContextMusicConfig',
    'pageType'
  ]) as String?;
  final kind = _kindOf(pageType, id);
  if (kind == null) return null;
  return MusicCollection(
      id: id,
      kind: kind,
      title: title,
      subtitle: subtitle.isEmpty ? null : subtitle,
      thumbnail: thumb);
}

/// Songs of a search (songs filter) or any page listing song rows.
List<MusicTrack> parseSongRows(Object? json) => [
      for (final item in findAll(json, 'musicResponsiveListItemRenderer'))
        if (trackFromListItem(item) case final t?) t
    ];

/// A radio / queue (`next`): its songs in order, each once.
///
/// Signed in, YouTube Music pairs a song with its music video (its Song /
/// Video switch): that row is a `playlistPanelVideoWrapperRenderer` with the
/// song under `primaryRenderer` and the video under `counterpart[0]
/// .counterpartRenderer` (the shape ytmusicapi reads; signed out never has
/// one, checked 2026-12-05). The video goes on the song
/// ([MusicTrack.musicVideoId]), never into the queue as a song of its own.
List<MusicTrack> parseQueue(Object? json) {
  final videoOf = Map<Map, String>.identity();
  final counterparts = Set<Map>.identity();
  for (final w in findAll(json, 'playlistPanelVideoWrapperRenderer')) {
    final song = _at(w, ['primaryRenderer', 'playlistPanelVideoRenderer']);
    final pairs = w['counterpart'];
    for (final c in pairs is List ? pairs : const []) {
      final video =
          _at(c, ['counterpartRenderer', 'playlistPanelVideoRenderer']);
      if (video is! Map) continue;
      counterparts.add(video);
      final id = video['videoId'];
      final type = videoTypeOf(video);
      // A music video's pair is its song: nothing to watch there.
      if (song is Map &&
          id is String &&
          id.isNotEmpty &&
          !isMusicVideo(videoTypeOf(song)) &&
          (type == null || isMusicVideo(type))) {
        videoOf.putIfAbsent(song, () => id);
      }
    }
  }
  final seen = <String>{};
  return [
    for (final v in findAll(json, 'playlistPanelVideoRenderer'))
      if (!counterparts.contains(v))
        if (trackFromPanel(v, musicVideoId: videoOf[v]) case final t?
            when seen.add(t.videoId))
          t
  ];
}

/// A page's rows (home, charts, an artist): carousels and song lists.
List<MusicShelf> parseShelves(Object? json, {bool carouselsOnly = false}) {
  final out = <MusicShelf>[];
  for (final section in findAll(json, 'sectionListRenderer')) {
    for (final c in (section['contents'] as List?) ?? const []) {
      if (c is! Map) continue;
      final carousel = c['musicCarouselShelfRenderer'];
      final list = c['musicShelfRenderer'];
      if (carousel is Map) {
        final title = runsText(_at(carousel, [
          'header',
          'musicCarouselShelfBasicHeaderRenderer',
          'title'
        ])).trim();
        final items = <Object>[
          for (final x in (carousel['contents'] as List?) ?? const [])
            if (x is Map)
              if (_cardOrRow(x) case final item?) item
        ];
        if (title.isNotEmpty && items.isNotEmpty) {
          out.add(MusicShelf(title, items));
        }
      } else if (list is Map && !carouselsOnly) {
        final title = runsText(list['title']).trim();
        final items = <Object>[
          for (final x in (list['contents'] as List?) ?? const [])
            if (x is Map)
              if (_cardOrRow(x) case final item?) item
        ];
        if (items.isNotEmpty) out.add(MusicShelf(title, items));
      }
    }
  }
  return out;
}

/// A carousel entry: a card, a song row, or a row that opens a page (an
/// artist in Charts' Top artists).
Object? _cardOrRow(Map x) {
  final card = x['musicTwoRowItemRenderer'];
  if (card is Map) return itemFromTwoRow(card);
  final row = x['musicResponsiveListItemRenderer'];
  if (row is Map) return trackFromListItem(row) ?? collectionFromListItem(row);
  return null;
}

/// A list row that opens a page (artist, album, playlist), not a song;
/// [searchRow] as in [trackFromListItem].
MusicCollection? collectionFromListItem(Map item, {bool searchRow = false}) {
  final browse = _at(item, ['navigationEndpoint', 'browseEndpoint']);
  if (browse is! Map) return null;
  final id = browse['browseId'];
  if (id is! String || id.isEmpty) return null;
  final pageType = _at(browse, [
    'browseEndpointContextSupportedConfigs',
    'browseEndpointContextMusicConfig',
    'pageType'
  ]) as String?;
  final kind = _kindOf(pageType, id);
  if (kind == null) return null;
  final columns = [
    for (final c in (item['flexColumns'] as List?) ?? const [])
      if (c is Map) c['musicResponsiveListItemFlexColumnRenderer']
  ];
  final title =
      columns.isEmpty ? '' : runsText(_at(columns.first, ['text'])).trim();
  if (title.isEmpty) return null;
  final segments = columns.length > 1
      ? _segments(_runs(_at(columns[1], ['text'])))
      : <List<Map>>[];
  final shown = searchRow && segments.length > 1 ? segments.skip(1) : segments;
  final subtitle = shown
      .map((s) => s.map((r) => '${r['text'] ?? ''}').join().trim())
      .where((t) => t.isNotEmpty)
      .join(' $_dot ');
  return MusicCollection(
      id: id,
      kind: kind,
      title: title,
      subtitle: subtitle.isEmpty ? null : subtitle,
      thumbnail: bestThumbnail(_at(item,
          ['thumbnail', 'musicThumbnailRenderer', 'thumbnail', 'thumbnails'])));
}

/// Moods & genres' buttons.
List<MusicCollection> parseMoods(Object? json) => [
      for (final b in findAll(json, 'musicNavigationButtonRenderer'))
        if (_at(b, ['clickCommand', 'browseEndpoint']) case final Map e)
          if (e['browseId'] is String)
            MusicCollection(
                id: e['browseId'] as String,
                kind: MusicCollectionKind.mood,
                title: runsText(b['buttonText']).trim(),
                params: e['params'] as String?)
    ];

/// The token for a page's / radio's next rows, when it has more.
String? continuationOf(Object? json) {
  for (final key in const [
    'nextContinuationData',
    'nextRadioContinuationData',
    'continuationCommand'
  ]) {
    for (final c in findAll(json, key)) {
      final t = c['continuation'] ?? c['token'];
      if (t is String && t.isNotEmpty) return t;
    }
  }
  return null;
}

/// A radio (`next`): its songs, its own id and the token for more.
MusicRadio parseRadio(Object? json) => MusicRadio(parseQueue(json),
    continuation: continuationOf(json),
    playlistId: findAll(json, 'playlistPanelRenderer')
        .map((p) => p['playlistId'])
        .whereType<String>()
        .firstOrNull,
    paired: findAll(json, 'playlistPanelVideoWrapperRenderer').isNotEmpty);

/// The song's lyrics page on YouTube Music (`MPLYt...`), from `next`.
String? lyricsBrowseIdOf(Object? json) {
  for (final b in findAll(json, 'browseEndpoint')) {
    final id = b['browseId'];
    if (id is String && id.startsWith('MPLY')) return id;
  }
  return null;
}

/// A lyrics page's text (YouTube Music's own lyrics: plain, not timed).
({String text, String? source})? parseLyricsPage(Object? json) {
  for (final shelf in findAll(json, 'musicDescriptionShelfRenderer')) {
    final text = runsText(shelf['description']).trim();
    if (text.isEmpty) continue;
    final source = runsText(shelf['footer']).trim();
    return (text: text, source: source.isEmpty ? null : source);
  }
  return null;
}

/// A search's answer ([parseSearch]) and the filter chips' params by
/// their position (Songs, Videos...: read from the answer, they change).
MusicSearchResults parseSearch(Object? json) {
  Object? top;
  final topTracks = <MusicTrack>[];
  for (final card in findAll(json, 'musicCardShelfRenderer')) {
    top ??= _topResult(card);
    for (final x in (card['contents'] as List?) ?? const []) {
      final row = x is Map ? x['musicResponsiveListItemRenderer'] : null;
      if (row is Map) {
        if (trackFromListItem(row, searchRow: true) case final t?) {
          topTracks.add(t);
        }
      }
    }
  }
  final songs = <MusicTrack>[], videos = <MusicTrack>[];
  final albums = <MusicCollection>[],
      artists = <MusicCollection>[],
      playlists = <MusicCollection>[];
  final seen = <String>{};
  // The mixed search's rows (itemSectionRenderer) start with their kind;
  // a filtered search's (musicShelfRenderer, "Songs") don't.
  for (final key in const ['itemSectionRenderer', 'musicShelfRenderer']) {
    final searchRow = key == 'itemSectionRenderer';
    for (final section in findAll(json, key)) {
      for (final row in findAll(section, 'musicResponsiveListItemRenderer')) {
        if (trackFromListItem(row, searchRow: searchRow) case final t?) {
          if (!seen.add(t.videoId)) continue;
          (t.isVideo ? videos : songs).add(t);
        } else if (collectionFromListItem(row, searchRow: searchRow)
            case final c?) {
          if (!seen.add(c.id)) continue;
          switch (c.kind) {
            case MusicCollectionKind.album:
              albums.add(c);
            case MusicCollectionKind.artist:
              artists.add(c);
            case MusicCollectionKind.playlist:
              playlists.add(c);
            case MusicCollectionKind.mood:
              break;
          }
        }
      }
    }
  }
  return MusicSearchResults(
      top: top,
      topTracks: topTracks,
      songs: songs,
      albums: albums,
      artists: artists,
      playlists: playlists,
      videos: videos,
      filters: [
        for (final chip in findAll(json, 'chipCloudChipRenderer'))
          if (_at(chip, ['navigationEndpoint', 'searchEndpoint', 'params'])
              case final String params)
            (label: runsText(chip['text']).trim(), params: params)
      ]);
}

Object? _topResult(Map card) {
  final titleRuns = _runs(card['title']);
  final first = titleRuns.firstOrNull;
  if (first == null) return null;
  final title = runsText(card['title']).trim();
  final thumb = bestThumbnail(_at(card,
      ['thumbnail', 'musicThumbnailRenderer', 'thumbnail', 'thumbnails']));
  final segments = _segments(_runs(card['subtitle']));
  final videoId =
      _at(first, ['navigationEndpoint', 'watchEndpoint', 'videoId']) as String?;
  if (videoId != null) {
    final named = segments
        .where((s) => s.any((r) => _pageType(r) == 'MUSIC_PAGE_TYPE_ARTIST'))
        .firstOrNull;
    return MusicTrack(
        videoId: videoId,
        title: title,
        artists: named == null ? const [] : _artistsOf(named),
        thumbnail: thumb,
        isVideo: isMusicVideo(videoTypeOf(first)));
  }
  final id = _browseId(first);
  if (id == null) return null;
  final kind = _kindOf(_pageType(first), id);
  if (kind == null) return null;
  final subtitle = segments
      .skip(segments.length > 1 ? 1 : 0)
      .map((s) => s.map((r) => '${r['text'] ?? ''}').join().trim())
      .join(' $_dot ');
  return MusicCollection(
      id: id,
      kind: kind,
      title: title,
      subtitle: subtitle.isEmpty ? null : subtitle,
      thumbnail: thumb);
}

/// Words to complete the search with, and quick results (an artist, songs).
({List<String> words, List<Object> items}) parseSuggestions(Object? json) {
  final words = <String>[];
  final items = <Object>[];
  for (final s in findAll(json, 'searchSuggestionRenderer')) {
    final text = runsText(s['suggestion']).trim();
    if (text.isNotEmpty) words.add(text);
  }
  for (final row in findAll(json, 'musicResponsiveListItemRenderer')) {
    final item = trackFromListItem(row, searchRow: true) ??
        collectionFromListItem(row, searchRow: true);
    if (item != null) items.add(item);
  }
  return (words: words, items: items);
}

/// An album, playlist, artist or mood page.
MusicPage parsePage(Object? json, String id) {
  Map? header;
  String? headerKind;
  for (final key in const [
    'musicResponsiveHeaderRenderer',
    'musicImmersiveHeaderRenderer',
    'musicVisualHeaderRenderer',
    'musicDetailHeaderRenderer',
    'musicEditablePlaylistDetailHeaderRenderer',
    'musicHeaderRenderer',
  ]) {
    header = findAll(json, key).firstOrNull;
    if (header != null) {
      headerKind = key;
      break;
    }
  }
  final kind = _kindOf(null, id);
  final strap = _runs(header?['straplineTextOne']);
  final artists = [
    for (final r in strap)
      if (_pageType(r) == 'MUSIC_PAGE_TYPE_ARTIST' ||
          _pageType(r) == 'MUSIC_PAGE_TYPE_USER_CHANNEL')
        MusicArtistRef('${r['text']}'.trim(), _browseId(r))
  ];
  final description = header?['description'];
  final descriptionText = (description is Map &&
          description['musicDescriptionShelfRenderer'] is Map)
      ? runsText(
          _at(description, ['musicDescriptionShelfRenderer', 'description']))
      : runsText(description);
  final thumbs = _at(header,
          ['thumbnail', 'musicThumbnailRenderer', 'thumbnail', 'thumbnails']) ??
      _at(header, [
        'thumbnail',
        'croppedSquareThumbnailRenderer',
        'thumbnail',
        'thumbnails'
      ]) ??
      _at(header, [
        'foregroundThumbnail',
        'musicThumbnailRenderer',
        'thumbnail',
        'thumbnails'
      ]);
  final title = runsText(header?['title']).trim();
  final shell = MusicPage(
    id: id,
    kind: kind,
    title: title,
    artists: artists.isNotEmpty
        ? artists
        : [
            if (strap.isNotEmpty)
              MusicArtistRef(runsText(header?['straplineTextOne']).trim())
          ],
    thumbnail: bestThumbnail(thumbs, target: 544),
  );
  // The song list: a playlist's shelf, else the first shelf of song rows
  // (an album's songs, an artist's top songs).
  Map? songShelf = findAll(json, 'musicPlaylistShelfRenderer').firstOrNull;
  if (songShelf == null) {
    for (final shelf in findAll(json, 'musicShelfRenderer')) {
      if (findAll(shelf, 'musicResponsiveListItemRenderer')
          .any((r) => trackFromListItem(r) != null)) {
        songShelf = shelf;
        break;
      }
    }
  }
  final tracks = <MusicTrack>[];
  final seen = <String>{};
  if (songShelf != null) {
    for (final row in findAll(songShelf, 'musicResponsiveListItemRenderer')) {
      if (trackFromListItem(row, page: shell) case final t?
          when seen.add(t.videoId)) {
        tracks.add(t);
      }
    }
  }
  final more = _at(songShelf,
          ['title', 'runs', 0, 'navigationEndpoint', 'browseEndpoint']) ??
      _at(songShelf, ['bottomEndpoint', 'browseEndpoint']);
  MusicWatch? radio;
  for (final place in [header?['startRadioButton'], header]) {
    for (final key in const ['watchEndpoint', 'watchPlaylistEndpoint']) {
      for (final w in findAll(place, key)) {
        final playlist = w['playlistId'];
        if (radio == null && playlist is String && playlist.startsWith('RD')) {
          radio = MusicWatch(playlist,
              videoId: w['videoId'] as String?, params: w['params'] as String?);
        }
      }
    }
  }
  return MusicPage(
    id: id,
    kind: kind,
    title: title,
    subtitle: runsText(header?['subtitle']).trim().isEmpty
        ? null
        : runsText(header?['subtitle']).trim(),
    artists: shell.artists,
    details: runsText(header?['secondSubtitle']).trim().isEmpty
        ? null
        : runsText(header?['secondSubtitle']).trim(),
    description: descriptionText.trim().isEmpty ? null : descriptionText.trim(),
    thumbnail: shell.thumbnail,
    tracks: tracks,
    shelves: parseShelves(json, carouselsOnly: true),
    // The song shelf's own last row (a playlist past 100 songs). The section
    // list's token is not more songs: it loads "Related playlists".
    continuation: continuationOf(songShelf),
    radio: radio,
    banner: headerKind == 'musicImmersiveHeaderRenderer' ||
            headerKind == 'musicVisualHeaderRenderer'
        ? bestThumbnail(thumbs, target: 1080)
        : null,
    subscribers: _nonEmpty(runsText(_at(header, [
          'subscriptionButton',
          'subscribeButtonRenderer',
          'longSubscriberCountText'
        ]))) ??
        _nonEmpty(runsText(_at(header, [
          'subscriptionButton',
          'subscribeButtonRenderer',
          'subscriberCountText'
        ]))),
    audience: _nonEmpty(runsText(header?['monthlyListenerCount'])),
    allSongs: more is Map && more['browseId'] is String
        ? MusicCollection(
            id: more['browseId'] as String,
            kind: MusicCollectionKind.playlist,
            title: runsText(songShelf?['title']).trim(),
            params: more['params'] as String?)
        : null,
  );
}

/// More rows of a long playlist ([MusicPage.continuation]).
({List<MusicTrack> tracks, String? continuation}) parseMore(Object? json,
    {MusicPage? page}) {
  final seen = <String>{};
  return (
    tracks: [
      for (final row in findAll(json, 'musicResponsiveListItemRenderer'))
        if (trackFromListItem(row, page: page) case final t?
            when seen.add(t.videoId))
          t
    ],
    continuation: continuationOf(json),
  );
}

String? _nonEmpty(String text) {
  final t = text.trim();
  return t.isEmpty ? null : t;
}

// --- Signed in (V-Musik settings > YouTube Music account) --------------------

/// The signed-in account: its name, @handle and picture.
typedef YtmAccountInfo = ({String name, String? handle, String? photo});

/// The account menu's header (`account/account_menu`); null when YouTube
/// Music answered as signed out (no account header).
YtmAccountInfo? parseAccountMenu(Object? json) {
  final header = findAll(json, 'activeAccountHeaderRenderer').firstOrNull;
  if (header == null) return null;
  final name = runsText(header['accountName']).trim();
  if (name.isEmpty) return null;
  final handle = runsText(header['channelHandle']).trim();
  return (
    name: name,
    handle: handle.isEmpty ? null : handle,
    photo:
        bestThumbnail(_at(header, ['accountPhoto', 'thumbnails']), target: 120),
  );
}

/// Whether YouTube Music answered as signed in: its tracking params'
/// `logged_in` ("1" / "0"), null when the answer doesn't say.
bool? loggedInOf(Object? json) {
  final services = _at(json, ['responseContext', 'serviceTrackingParams']);
  if (services is! List) return null;
  for (final service in services) {
    if (service is! Map) continue;
    for (final p in (service['params'] as List?) ?? const []) {
      if (p is Map && p['key'] == 'logged_in') return p['value'] == '1';
    }
  }
  return null;
}

/// One of the account's library lists (playlists with Liked Music, saved
/// albums, followed artists): its cards and rows in order, each once, and
/// the token for more.
({List<Object> items, String? continuation}) parseLibrary(Object? json) {
  final items = <Object>[];
  final seen = <String>{};
  void add(Object? item) {
    final key = switch (item) {
      MusicTrack t => 'v:${t.videoId}',
      MusicCollection c => 'c:${c.id}',
      _ => null,
    };
    if (key != null && seen.add(key)) items.add(item!);
  }

  for (final card in findAll(json, 'musicTwoRowItemRenderer')) {
    add(itemFromTwoRow(card));
  }
  for (final row in findAll(json, 'musicResponsiveListItemRenderer')) {
    add(trackFromListItem(row) ?? collectionFromListItem(row));
  }
  return (items: items, continuation: continuationOf(json));
}
