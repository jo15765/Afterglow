// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// V-Musik's data (owner, 2026-12-04: "the music section ... adapt it to
// V-Musik", YouTube Music written fresh in Dart; "Keep it organic with
// quick picks (based on history) and all the rest a music app offers").

/// An artist named on a song, with its YouTube Music page when known.
class MusicArtistRef {
  const MusicArtistRef(this.name, [this.id]);

  final String name;

  /// The artist's browse id ("UC..."), for its page.
  final String? id;

  Map<String, Object?> toJson() => {'n': name, if (id != null) 'i': id};

  static MusicArtistRef fromJson(Map json) =>
      MusicArtistRef('${json['n'] ?? ''}', json['i'] as String?);
}

/// One song (a YouTube Music video id plays it).
class MusicTrack {
  const MusicTrack({
    required this.videoId,
    required this.title,
    this.artists = const [],
    this.album,
    this.albumId,
    this.duration,
    this.thumbnail,
    this.isVideo = false,
    this.musicVideoId,
  });

  final String videoId;
  final String title;
  final List<MusicArtistRef> artists;
  final String? album;
  final String? albumId;
  final Duration? duration;

  /// A square picture, ~226 px (YouTube Music sizes it by the link).
  final String? thumbnail;

  /// A music video (YouTube Music's OMV / UGC: a label's official video or
  /// anyone's upload), not a song's own track: its picture is a frame of
  /// the video. Kids profiles never list one ([YtmClient.kidsProfile]).
  /// Not saved as such: a restored queue / library entry is a song like any
  /// other, with itself as its [musicVideoId] (it stays watchable).
  final bool isVideo;

  /// The song's own music video (owner, 2026-12-05: "I'd like to be able to
  /// watch the songs video if there is one"): YouTube Music's Song / Video
  /// pair from a signed-in radio (`parseQueue`), else what [MusicVideos]
  /// found. Saved, so a restored queue keeps it.
  final String? musicVideoId;

  /// The video "Watch the video" plays: a music video is its own.
  String? get watchVideoId => isVideo ? videoId : musicVideoId;

  /// This song with its music video learnt after it was listed.
  MusicTrack withMusicVideo(String id) => MusicTrack(
        videoId: videoId,
        title: title,
        artists: artists,
        album: album,
        albumId: albumId,
        duration: duration,
        thumbnail: thumbnail,
        isVideo: isVideo,
        musicVideoId: id,
      );

  String get artistLine => artists.map((a) => a.name).join(', ');

  /// [thumbnail] at [size] px (YouTube Music's `=w..-h..` suffix).
  String? thumbnailAt(int size) {
    final t = thumbnail;
    if (t == null) return null;
    final sized = RegExp(r'=w\d+-h\d+');
    return sized.hasMatch(t) ? t.replaceFirst(sized, '=w$size-h$size') : t;
  }

  Map<String, Object?> toJson() => {
        'v': videoId,
        't': title,
        if (artists.isNotEmpty) 'a': [for (final a in artists) a.toJson()],
        if (album != null) 'al': album,
        if (albumId != null) 'ai': albumId,
        if (duration != null) 'd': duration!.inSeconds,
        if (thumbnail != null) 'th': thumbnail,
        if (watchVideoId case final video?) 'mv': video,
      };

  static MusicTrack? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['v'];
    if (id is! String || id.isEmpty) return null;
    final seconds = json['d'];
    final video = json['mv'];
    return MusicTrack(
      videoId: id,
      title: '${json['t'] ?? ''}',
      artists: [
        for (final a in (json['a'] as List?) ?? const [])
          if (a is Map) MusicArtistRef.fromJson(a)
      ],
      album: json['al'] as String?,
      albumId: json['ai'] as String?,
      duration: seconds is int ? Duration(seconds: seconds) : null,
      thumbnail: json['th'] as String?,
      musicVideoId: video is String && video.isNotEmpty ? video : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MusicTrack && other.videoId == videoId;

  @override
  int get hashCode => videoId.hashCode;

  @override
  String toString() => 'MusicTrack($videoId, $title)';
}

enum MusicCollectionKind { album, playlist, artist, mood }

/// An album, playlist, artist or mood card: opens its own page.
class MusicCollection {
  const MusicCollection({
    required this.id,
    required this.kind,
    required this.title,
    this.subtitle,
    this.thumbnail,
    this.params,
  });

  /// YouTube Music's browse id ("MPREb_...", "VL...", "UC...", "FEmusic_...").
  final String id;
  final MusicCollectionKind kind;
  final String title;
  final String? subtitle;
  final String? thumbnail;

  /// A mood's browse params.
  final String? params;
}

/// A row of a page: its title and its songs / cards.
class MusicShelf {
  const MusicShelf(this.title, this.items);

  final String title;

  /// [MusicTrack]s and [MusicCollection]s.
  final List<Object> items;

  Iterable<MusicTrack> get tracks => items.whereType<MusicTrack>();
}

/// An album, playlist, artist or mood page.
class MusicPage {
  const MusicPage({
    required this.id,
    required this.title,
    this.kind,
    this.subtitle,
    this.artists = const [],
    this.details,
    this.description,
    this.thumbnail,
    this.tracks = const [],
    this.shelves = const [],
    this.continuation,
    this.radio,
    this.allSongs,
    this.banner,
    this.subscribers,
    this.audience,
  });

  final String id;
  final MusicCollectionKind? kind;
  final String title;

  /// "Album • 2013", "Playlist • 2026".
  final String? subtitle;

  /// An album's artists (its header line).
  final List<MusicArtistRef> artists;

  /// "13 songs • 1 hour, 14 minutes".
  final String? details;
  final String? description;
  final String? thumbnail;

  /// An album's / playlist's songs, an artist's top songs.
  final List<MusicTrack> tracks;

  /// Albums, singles, related artists, a mood's playlists...
  final List<MusicShelf> shelves;

  /// More songs of a long playlist ([YtmClient.more]).
  final String? continuation;

  /// An artist's radio (its Mix button): [YtmClient.radio] with it.
  final MusicWatch? radio;

  /// An artist's whole song list (the "Top songs" shelf's link).
  final MusicCollection? allSongs;

  /// An artist's wide photo (2.4:1, up to 1080 px) for the page's top.
  final String? banner;

  /// "7.23M subscribers", "67.1M monthly audience" (artists).
  final String? subscribers;
  final String? audience;
}

/// What a YouTube Music play button starts: a radio or playlist ([playlistId]
/// "RD..."), from [videoId] when given.
class MusicWatch {
  const MusicWatch(this.playlistId, {this.videoId, this.params});

  final String playlistId;
  final String? videoId;
  final String? params;
}

/// A search's answer: the top result, then what YouTube Music found by kind.
class MusicSearchResults {
  const MusicSearchResults({
    this.top,
    this.topTracks = const [],
    this.songs = const [],
    this.albums = const [],
    this.artists = const [],
    this.playlists = const [],
    this.videos = const [],
    this.filters = const [],
  });

  /// A [MusicTrack] or [MusicCollection].
  final Object? top;

  /// The songs under the top result (an artist's best known).
  final List<MusicTrack> topTracks;
  final List<MusicTrack> songs;
  final List<MusicCollection> albums;
  final List<MusicCollection> artists;
  final List<MusicCollection> playlists;
  final List<MusicTrack> videos;

  /// YouTube Music's own filter chips (Songs, Videos, Albums...: their
  /// names in the viewer's language, their search params).
  final List<({String label, String params})> filters;

  bool get isEmpty =>
      top == null &&
      songs.isEmpty &&
      albums.isEmpty &&
      artists.isEmpty &&
      playlists.isEmpty &&
      videos.isEmpty;
}

/// A radio: songs that go with a seed, and the token for more.
class MusicRadio {
  const MusicRadio(this.tracks,
      {this.continuation, this.playlistId, this.paired = false});

  final List<MusicTrack> tracks;
  final String? continuation;

  /// The radio's own id ("RDAMVM..."), for asking again.
  final String? playlistId;

  /// YouTube Music paired its songs with their music videos in this answer
  /// (signed in only: checked 2026-12-05, a signed-out answer never has a
  /// pair): a song here without [MusicTrack.musicVideoId] has none.
  final bool paired;
}
