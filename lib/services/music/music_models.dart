// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

class MusicArtistRef {
  const MusicArtistRef(this.name, [this.id]);

  final String name;

  final String? id;

  Map<String, Object?> toJson() => {'n': name, if (id != null) 'i': id};

  static MusicArtistRef fromJson(Map json) =>
      MusicArtistRef('${json['n'] ?? ''}', json['i'] as String?);
}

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

  final String? thumbnail;

  final bool isVideo;

  final String? musicVideoId;

  String? get watchVideoId => isVideo ? videoId : musicVideoId;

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

class MusicCollection {
  const MusicCollection({
    required this.id,
    required this.kind,
    required this.title,
    this.subtitle,
    this.thumbnail,
    this.params,
  });

  final String id;
  final MusicCollectionKind kind;
  final String title;
  final String? subtitle;
  final String? thumbnail;

  final String? params;
}

class MusicShelf {
  const MusicShelf(this.title, this.items);

  final String title;

  final List<Object> items;

  Iterable<MusicTrack> get tracks => items.whereType<MusicTrack>();
}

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

  final String? subtitle;

  final List<MusicArtistRef> artists;

  final String? details;
  final String? description;
  final String? thumbnail;

  final List<MusicTrack> tracks;

  final List<MusicShelf> shelves;

  final String? continuation;

  final MusicWatch? radio;

  final MusicCollection? allSongs;

  final String? banner;

  final String? subscribers;
  final String? audience;
}

class MusicWatch {
  const MusicWatch(this.playlistId, {this.videoId, this.params});

  final String playlistId;
  final String? videoId;
  final String? params;
}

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

  final Object? top;

  final List<MusicTrack> topTracks;
  final List<MusicTrack> songs;
  final List<MusicCollection> albums;
  final List<MusicCollection> artists;
  final List<MusicCollection> playlists;
  final List<MusicTrack> videos;

  final List<({String label, String params})> filters;

  bool get isEmpty =>
      top == null &&
      songs.isEmpty &&
      albums.isEmpty &&
      artists.isEmpty &&
      playlists.isEmpty &&
      videos.isEmpty;
}

class MusicRadio {
  const MusicRadio(this.tracks,
      {this.continuation, this.playlistId, this.paired = false});

  final List<MusicTrack> tracks;
  final String? continuation;

  final String? playlistId;

  final bool paired;
}
