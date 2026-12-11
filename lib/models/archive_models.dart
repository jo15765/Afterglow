library;

import 'media_subtitle.dart';
import '../utils/app_store.dart';
import '../services/archive_posters.dart';
import '../services/stream_headers.dart';

import 'trailer.dart';

import 'dart:convert';

import 'package:crypto/crypto.dart';

enum ArchiveType {
  movie('movie'),
  series('series');

  const ArchiveType(this.wire);
  final String wire;

  static ArchiveType? fromWire(String? s) => switch (s) {
        'movie' => ArchiveType.movie,
        'series' => ArchiveType.series,
        _ => aliasOf(s),
      };

  static ArchiveType? aliasOf(String? s) => switch (s?.trim().toLowerCase()) {
        'movies' => ArchiveType.movie,
        'shows' || 'tv shows' => ArchiveType.series,
        _ => null,
      };

  static ArchiveType? bucketFor(String? s) {
    final t = s?.trim() ?? '';
    return t.isEmpty ? null : fromWire(t) ?? ArchiveType.movie;
  }
}

class ArchiveCatalog {
  const ArchiveCatalog({
    required this.type,
    required this.id,
    required this.name,
    this.extra = const {},
    this.searchable = false,
    this.searchOnly = false,
    this.genres = const [],
    this.years = const [],
    this.wireType,
    this.homeHidden = false,
    this.requestType,
    this.addonCatalogId,
  });

  final ArchiveType type;
  final String id;
  final String name;

  final String? addonCatalogId;

  final String? requestType;

  final bool homeHidden;

  final String? wireType;

  String get wire => wireType ?? type.wire;

  String get requestWire => wireType ?? requestType ?? type.wire;

  final Map<String, String> extra;

  final bool searchable;

  final bool searchOnly;

  final List<String> genres;

  final List<String> years;

  ArchiveCatalog? withGenre(String genre) =>
      extra.containsKey('genre') || !genres.contains(genre)
          ? null
          : ArchiveCatalog(
              type: type,
              id: id,
              name: name,
              extra: {...extra, 'genre': genre},
              searchable: searchable,
              searchOnly: searchOnly,
              genres: genres,
              years: years,
              wireType: wireType,
              homeHidden: homeHidden,
              requestType: requestType,
              addonCatalogId: addonCatalogId,
            );

  String get slug => extra.isEmpty
      ? id
      : '$id?${[
          for (final e in extra.entries) '${e.key}=${e.value}'
        ].join('&')}';

  Map<String, dynamic> toJson() => {
        'type': wire,
        'id': id,
        'name': name,
        if (extra.isNotEmpty) 'fixedExtra': extra,
        if (searchable) 'searchable': true,
        if (searchOnly) 'searchOnly': true,
        if (genres.isNotEmpty) 'genres': genres,
        if (years.isNotEmpty) 'years': years,
        if (homeHidden) 'homeHidden': true,
        if (requestType != null) 'requestType': requestType,
        if (addonCatalogId != null) 'addonCatalogId': addonCatalogId,
      };

  static ArchiveCatalog? fromJson(Map<String, dynamic> j) {
    final wire = j['type']?.toString().trim();
    final type = ArchiveType.bucketFor(wire);
    final alias = ArchiveType.aliasOf(wire) != null;
    final id = j['id']?.toString();
    if (type == null || id == null || id.isEmpty) return null;
    final fixed = j['fixedExtra'];
    final extras = j['extra'] as List? ?? const [];
    final genreOptions = [
      ...(j['genres'] as List? ?? const []),
      for (final e in extras)
        if (e is Map && e['name'] == 'genre' && e['isRequired'] != true)
          ...(e['options'] as List? ?? const []),
    ];
    return ArchiveCatalog(
      type: type,
      id: id,
      name: (j['name']?.toString() ?? '').trim(),
      extra: fixed is Map
          ? {for (final e in fixed.entries) '${e.key}': '${e.value}'}
          : const {},
      searchable: j['searchable'] == true ||
          extras.any((e) => e is Map && e['name'] == 'search') ||
          (j['extraSupported'] as List? ?? const []).contains('search'),
      searchOnly: j['searchOnly'] == true ||
          extras.any((e) =>
              e is Map && e['name'] == 'search' && e['isRequired'] == true) ||
          (j['extraRequired'] as List? ?? const []).contains('search'),
      genres: [
        for (final g in {for (final o in genreOptions) '$o'.trim()})
          if (g.isNotEmpty && !RegExp(r'^\d+$').hasMatch(g)) g,
      ],
      years: [
        for (final g in {
          ...genreOptions.map((o) => '$o'.trim()),
          ...(j['years'] as List? ?? const []).map((o) => '$o'.trim()),
        })
          if (RegExp(r'^\d{4}$').hasMatch(g)) g,
      ],
      wireType: wire == type.wire || alias ? null : wire,
      requestType: alias ? wire : j['requestType']?.toString(),
      addonCatalogId: j['addonCatalogId']?.toString(),
      homeHidden: j['homeHidden'] == true ||
          extras.any((e) =>
              e is Map && e['name'] == 'genre' && e['isRequired'] == true) ||
          (j['extraRequired'] as List? ?? const []).contains('genre'),
    );
  }
}

class ArchiveCatalogProvider {
  static const baseUrl = 'https://v3-cinemeta.strem.io';
  static const name = 'Cinemeta';

  static const movieGenres = [
    'Action', 'Adventure', 'Animation', 'Biography', 'Comedy', 'Crime',
    'Documentary', 'Drama', 'Family', 'Fantasy', 'History', 'Horror',
    'Mystery', 'Romance', 'Sci-Fi', 'Sport', 'Thriller', 'War', 'Western',
  ];
  static const seriesGenres = [
    ...movieGenres,
    'Reality-TV', 'Talk-Show', 'Game-Show',
  ];

  static List<ArchiveCatalog> catalogsFor(Iterable<ArchiveType> types,
      {DateTime? now}) {
    final year = '${(now ?? DateTime.now()).year}';
    return [
      for (final t in const [ArchiveType.movie, ArchiveType.series])
        if (types.contains(t)) ...[
          ArchiveCatalog(
              type: t,
              id: 'top',
              name: 'Popular',
              searchable: true,
              genres: t == ArchiveType.movie ? movieGenres : seriesGenres),
          ArchiveCatalog(
              type: t, id: 'year', name: 'New', extra: {'genre': year}),
          ArchiveCatalog(
              type: t,
              id: 'imdbRating',
              name: 'Featured',
              genres: t == ArchiveType.movie ? movieGenres : seriesGenres),
        ],
    ];
  }
}

enum MediaServerKind {
  jellyfin('Jellyfin'),
  emby('Emby'),
  plex('Plex'),
  silo('Silo');

  const MediaServerKind(this.label);
  final String label;

  static MediaServerKind? fromName(String? s) => switch (s) {
        'jellyfin' => MediaServerKind.jellyfin,
        'emby' => MediaServerKind.emby,
        'plex' => MediaServerKind.plex,
        'silo' => MediaServerKind.silo,
        _ => null,
      };
}

class MediaServerLogin {
  const MediaServerLogin({
    required this.kind,
    required this.userId,
    required this.token,
    required this.deviceId,
    this.userName = '',
    this.refreshToken,
    this.profileId,
    this.profileName,
    this.profileToken,
    this.music = false,
    this.addresses = const [],
    this.serverId,
    this.proves = false,
  });

  final MediaServerKind kind;
  final String userId;
  final String token;

  final String deviceId;
  final String userName;

  final String? refreshToken;
  final String? profileId;
  final String? profileName;
  final String? profileToken;

  final bool music;

  final List<String> addresses;

  final String? serverId;

  final bool proves;

  MediaServerLogin withAddresses(List<String> addresses) =>
      withMusic(addresses: addresses);

  MediaServerLogin withMusic(
          {List<String>? addresses, String? serverId, bool? proves}) =>
      MediaServerLogin(
        kind: kind,
        userId: userId,
        token: token,
        deviceId: deviceId,
        userName: userName,
        refreshToken: refreshToken,
        profileId: profileId,
        profileName: profileName,
        profileToken: profileToken,
        music: music,
        addresses: addresses ?? this.addresses,
        serverId: serverId ?? this.serverId,
        proves: proves ?? this.proves,
      );

  MediaServerLogin withTokens(String token, String? refreshToken) =>
      MediaServerLogin(
        kind: kind,
        userId: userId,
        token: token,
        deviceId: deviceId,
        userName: userName,
        refreshToken: refreshToken ?? this.refreshToken,
        profileId: profileId,
        profileName: profileName,
        profileToken: profileToken,
        music: music,
        addresses: addresses,
        serverId: serverId,
        proves: proves,
      );

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'userId': userId,
        'token': token,
        'deviceId': deviceId,
        if (userName.isNotEmpty) 'userName': userName,
        if (refreshToken != null) 'refreshToken': refreshToken,
        if (profileId != null) 'profileId': profileId,
        if (profileName != null) 'profileName': profileName,
        if (profileToken != null) 'profileToken': profileToken,
        if (music) 'music': true,
        if (addresses.isNotEmpty) 'addrs': addresses,
        if (serverId != null) 'sid': serverId,
        if (proves) 'prv': true,
      };

  static MediaServerLogin? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = MediaServerKind.fromName(j['kind']?.toString());
    final userId = j['userId']?.toString();
    final token = j['token']?.toString();
    if (kind == null || userId == null || token == null) return null;
    return MediaServerLogin(
      kind: kind,
      userId: userId,
      token: token,
      deviceId: j['deviceId']?.toString() ?? userId,
      userName: j['userName']?.toString() ?? '',
      refreshToken: j['refreshToken']?.toString(),
      profileId: j['profileId']?.toString(),
      profileName: j['profileName']?.toString(),
      profileToken: j['profileToken']?.toString(),
      music: j['music'] == true,
      addresses: [
        for (final a in (j['addrs'] is List ? j['addrs'] as List : const []))
          if (a is String && a.isNotEmpty) a,
      ],
      serverId: j['sid']?.toString(),
      proves: j['prv'] == true,
    );
  }
}

enum TrackerKind {
  trakt('Trakt'),
  simkl('Simkl');

  const TrackerKind(this.label);
  final String label;

  static TrackerKind? fromName(String? s) => switch (s) {
        'trakt' => TrackerKind.trakt,
        'simkl' => TrackerKind.simkl,
        _ => null,
      };
}

class TrackerLogin {
  const TrackerLogin({
    required this.kind,
    required this.accessToken,
    this.refreshToken,
    this.expiresAtMs,
    this.userName = '',
  });

  final TrackerKind kind;
  final String accessToken;
  final String? refreshToken;
  final int? expiresAtMs;
  final String userName;

  bool get needsRefresh =>
      refreshToken != null &&
      expiresAtMs != null &&
      DateTime.now().millisecondsSinceEpoch >
          expiresAtMs! - const Duration(hours: 1).inMilliseconds;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'access': accessToken,
        if (refreshToken != null) 'refresh': refreshToken,
        if (expiresAtMs != null) 'expires': expiresAtMs,
        if (userName.isNotEmpty) 'user': userName,
      };

  static TrackerLogin? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = TrackerKind.fromName(j['kind']?.toString());
    final access = j['access']?.toString();
    if (kind == null || access == null) return null;
    return TrackerLogin(
      kind: kind,
      accessToken: access,
      refreshToken: j['refresh']?.toString(),
      expiresAtMs: (j['expires'] as num?)?.toInt(),
      userName: j['user']?.toString() ?? '',
    );
  }
}

class ArchiveSource {
  const ArchiveSource({
    required this.manifestUrl,
    required this.name,
    this.description = '',
    this.logoUrl,
    this.version,
    this.addonId,
    this.catalogs = const [],
    this.catalogProviderUrl,
    this.enabled = true,
    this.server,
    this.tracker,
    this.otherChoice,
    this.liveTvChoice,
    this.listOnly = false,
    this.imdbResources = const {},
    this.searchCatalogsChecked = true,
  });

  final String manifestUrl;
  final String name;
  final String description;

  bool get isMusicServer {
    final login = server;
    if (login == null) return false;
    return login.music ||
        (login.kind == MediaServerKind.jellyfin &&
            catalogs.isEmpty &&
            description.startsWith('V-Musik · '));
  }

  final String? logoUrl;

  final String? version;

  final String? addonId;
  final List<ArchiveCatalog> catalogs;

  final bool searchCatalogsChecked;

  final String? catalogProviderUrl;
  final bool enabled;

  final MediaServerLogin? server;

  final TrackerLogin? tracker;

  bool get streamOnly => catalogProviderUrl != null;

  bool get suppliesOwnMetadata => !streamOnly && !listOnly && tracker == null;

  final bool listOnly;

  final Map<String, List<String>> imdbResources;
  bool supportsImdb(String resource, String type) =>
      imdbResources[resource]?.contains(type) == true ||
      (resource == 'stream' &&
          imdbResources.isEmpty &&
          streamOnly &&
          catalogs.any((c) => c.type.wire == type));

  final bool? otherChoice;

  bool get autoOther =>
      !streamOnly &&
      !listOnly &&
      server == null &&
      tracker == null &&
      catalogs.any((c) => c.wireType != null);

  bool get underOther => otherChoice ?? false;

  final bool? liveTvChoice;

  bool get autoLiveTv =>
      !streamOnly &&
      !listOnly &&
      server == null &&
      tracker == null &&
      catalogs.any((c) => c.wire == 'tv' || c.wire == 'channel');

  bool get isLiveTv =>
      server == null && tracker == null && (liveTvChoice ?? autoLiveTv);

  bool get canBeLiveTv =>
      !streamOnly &&
      !listOnly &&
      server == null &&
      tracker == null &&
      (liveTvChoice != null || catalogs.any((c) => c.wireType != null));

  String get baseUrl {
    if (server != null) return manifestUrl.split('#').first;
    final u = manifestUrl.trim();
    return u.endsWith('/manifest.json')
        ? u.substring(0, u.length - '/manifest.json'.length)
        : u.replaceAll(RegExp(r'/+$'), '');
  }

  String get catalogBaseUrl =>
      catalogProviderUrl ??
      (tracker != null ? ArchiveCatalogProvider.baseUrl : baseUrl);

  String get key => sha1
      .convert(utf8.encode(server?.kind == MediaServerKind.plex
          ? 'plex:${server!.userId}'
          : manifestUrl))
      .toString()
      .substring(0, 12);

  ArchiveSource copyWith(
          {bool? enabled,
          List<ArchiveCatalog>? catalogs,
          TrackerLogin? tracker,
          MediaServerLogin? server,
          bool? otherChoice,
          bool? liveTvChoice}) =>
      ArchiveSource(
        manifestUrl: manifestUrl,
        name: name,
        description: description,
        logoUrl: logoUrl,
        version: version,
        addonId: addonId,
        catalogs: catalogs ?? this.catalogs,
        catalogProviderUrl: catalogProviderUrl,
        enabled: enabled ?? this.enabled,
        server: server ?? this.server,
        tracker: tracker ?? this.tracker,
        otherChoice: otherChoice ?? this.otherChoice,
        liveTvChoice: liveTvChoice ?? this.liveTvChoice,
        listOnly: listOnly,
        imdbResources: imdbResources,
        searchCatalogsChecked: searchCatalogsChecked,
      );

  Map<String, dynamic> toJson() => {
        'url': manifestUrl,
        'name': name,
        'description': description,
        'logo': logoUrl,
        if (version != null) 'version': version,
        if (addonId != null) 'addonId': addonId,
        'catalogs': [for (final c in catalogs) c.toJson()],
        if (catalogProviderUrl != null) 'catalogProvider': catalogProviderUrl,
        'enabled': enabled,
        if (server != null) 'server': server!.toJson(),
        if (tracker != null) 'tracker': tracker!.toJson(),
        if (otherChoice != null) 'other': otherChoice,
        if (liveTvChoice != null) 'liveTv': liveTvChoice,
        if (listOnly) 'listOnly': true,
        if (imdbResources.isNotEmpty) 'imdbResources': imdbResources,
        'searchCatalogsChecked': searchCatalogsChecked,
      };

  factory ArchiveSource.fromJson(Map<String, dynamic> j) {
    final stored = [
      for (final c in (j['catalogs'] as List? ?? const []))
        if (c is Map)
          if (ArchiveCatalog.fromJson(Map<String, dynamic>.from(c))
              case final cat?)
            cat,
    ];
    final provider = j['catalogProvider'] as String?;
    return ArchiveSource(
      manifestUrl: j['url'] as String,
      name: (j['name'] as String?) ?? j['url'] as String,
      description: (j['description'] as String?) ?? '',
      logoUrl: j['logo'] as String?,
      version: j['version'] is String ? j['version'] as String : null,
      addonId: j['addonId'] is String ? j['addonId'] as String : null,

      catalogs: provider == null || j['tracker'] != null
          ? stored
          : ArchiveCatalogProvider.catalogsFor(
              {for (final c in stored) c.type}),
      catalogProviderUrl: provider,
      enabled: j['enabled'] != false,
      server: MediaServerLogin.fromJson(j['server']),
      tracker: TrackerLogin.fromJson(j['tracker']),
      otherChoice: j['other'] is bool ? j['other'] as bool : null,
      liveTvChoice: j['liveTv'] is bool ? j['liveTv'] as bool : null,
      listOnly: j['listOnly'] == true,
      searchCatalogsChecked: j['searchCatalogsChecked'] == true,
      imdbResources: {
        for (final entry in (j['imdbResources'] is Map
            ? (j['imdbResources'] as Map).entries
            : <MapEntry>[]))
          if (entry.value is List)
            entry.key.toString(): [
              for (final t in entry.value)
                if (t == 'movie' || t == 'series') t.toString()
            ],
      },
    );
  }
}

class ArchiveMeta {
  const ArchiveMeta({
    required this.id,
    required this.type,
    required this.name,
    String? posterUrl,
    this.backgroundUrl,
    this.logoUrl,
    this.year,
    this.description,
    this.genres = const [],
    this.runtime,
    this.rating,
    this.cast = const [],
    this.director = const [],
    this.videos = const [],
    this.wireType,
    this.imdbId,
    this.trailers = const [],
    this.trailerStreams = const [],
    this.released,
    this.popularity,
  }) : originalPosterUrl = posterUrl;

  final String? released;

  final double? popularity;

  DateTime? get releaseDate {
    final r = released;
    if (r != null) {
      final d = DateTime.tryParse(r);
      if (d != null) return DateTime(d.year, d.month, d.day);
    }
    final y = RegExp(r'^\s*(\d{4})\s*$').firstMatch(year ?? '')?.group(1);
    return y == null ? null : DateTime(int.parse(y));
  }

  bool get hasReleaseDay =>
      released != null && DateTime.tryParse(released!) != null;

  final String id;
  final ArchiveType type;
  final String name;

  final String? imdbId;
  final List<String> trailers;
  final List<ArchiveStream> trailerStreams;

  String? get imdb {
    if (imdbId != null) return imdbId;
    final base = id.split(':').first;
    return RegExp(r'^tt\d+$').hasMatch(base) ? base : null;
  }

  final String? wireType;

  String get wire => wireType ?? type.wire;

  final String? originalPosterUrl;

  String? get posterUrl => ArchivePosters.pattern.isEmpty
      ? originalPosterUrl
      : ArchivePosters.apply(
              imdb: imdb,
              tmdb: _tmdbId.firstMatch(id)?.group(1),
              type: type.wire) ??
          originalPosterUrl;
  static final _tmdbId = RegExp(r'^tmdb:(\d+)');
  final String? backgroundUrl;

  final String? logoUrl;

  String? get logo =>
      logoUrl ??
      (imdb == null
          ? null
          : 'https://images.metahub.space/logo/medium/$imdb/img');

  final String? year;
  final String? description;
  final List<String> genres;
  final String? runtime;

  final String? rating;
  final List<String> cast;
  final List<String> director;

  final List<ArchiveVideo> videos;

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  static List<String> _strs(Object? v) => [
        for (final x in (v is List ? v : const []))
          if (_str(x) case final s?) s,
      ];

  static ArchiveMeta? fromJson(Map<String, dynamic> j,
      {ArchiveType? fallbackType, String? fallbackWire}) {
    final id = _str(j['id']);
    final name = _str(j['name']);
    final ownWire = _str(j['type']);
    final wire = ownWire ?? fallbackWire ?? fallbackType?.wire;
    final type = ownWire != null
        ? ArchiveType.bucketFor(ownWire)
        : (fallbackType ?? ArchiveType.bucketFor(wire));
    if (id == null || name == null || type == null) return null;
    return ArchiveMeta(
      id: id,
      type: type,
      wireType:
          wire == null || wire == type.wire || ArchiveType.aliasOf(wire) != null
              ? null
              : wire,
      imdbId: _str(j['imdb_id']),
      trailers: TrailerLinks.fromMetadata(j),
      trailerStreams: ArchiveStream.trailersFromMetadata(j),
      name: name,
      posterUrl: _str(j['poster']),
      backgroundUrl: _str(j['background']),
      logoUrl: _str(j['logo']),
      year: _str(j['releaseInfo']) ?? _str(j['year']),
      description: _str(j['description']),
      genres: _strs(j['genres']),
      runtime: _str(j['runtime']),
      rating: _str(j['imdbRating']),
      released: _str(j['released']),
      popularity: switch (j['popularity']) {
        final num n => n.toDouble(),
        final String t => double.tryParse(t),
        _ => null,
      },
      cast: _strs(j['cast']),
      director: _strs(j['director']),
      videos: [
        for (final v in (j['videos'] as List? ?? const []))
          if (v is Map)
            if (ArchiveVideo.fromJson(Map<String, dynamic>.from(v))
                case final video?)
              video,
      ]..sort((a, b) {
          final s = a.season.compareTo(b.season);
          return s != 0 ? s : a.episode.compareTo(b.episode);
        }),
    );
  }

  Map<String, dynamic> toJson({bool includeVideos = false}) => {
        'id': id,
        'type': wire,
        'name': name,
        if (trailers.isNotEmpty || trailerStreams.isNotEmpty)
          'trailerStreams': [
            for (final id in trailers) {'ytId': id},
            for (final stream in trailerStreams)
              if (stream.ytId == null || !trailers.contains(stream.ytId))
                stream.toJson(),
          ],
        if (includeVideos) 'videos': [for (final v in videos) v.toJson()],
        if (cast.isNotEmpty) 'cast': cast,
        if (director.isNotEmpty) 'director': director,
        if (rating != null) 'imdbRating': rating,
        if (imdbId != null) 'imdb_id': imdbId,
        if (originalPosterUrl != null) 'poster': originalPosterUrl,
        if (backgroundUrl != null) 'background': backgroundUrl,
        if (logoUrl != null) 'logo': logoUrl,
        if (year != null) 'releaseInfo': year,
        if (description != null) 'description': description,
        if (genres.isNotEmpty) 'genres': genres,
        if (runtime != null) 'runtime': runtime,
        if (released != null) 'released': released,
        if (popularity != null) 'popularity': popularity,
      };
}

class ArchiveVideo {
  const ArchiveVideo({
    required this.id,
    required this.title,
    required this.season,
    required this.episode,
    this.thumbnailUrl,
    this.overview,
    this.released,
  });

  final String id;
  final String title;
  final int season;
  final int episode;
  final String? thumbnailUrl;
  final String? overview;

  final String? released;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'season': season,
        'episode': episode,
        if (released != null) 'released': released,
        if (thumbnailUrl != null) 'thumbnail': thumbnailUrl,
        if (overview != null) 'overview': overview
      };

  static ArchiveVideo? fromJson(Map<String, dynamic> j) {
    final id = j['id']?.toString();
    if (id == null || id.isEmpty) return null;
    int toInt(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    final season = toInt(j['season']);
    final episode = toInt(j['episode'] ?? j['number']);
    return ArchiveVideo(
      id: id,
      title: (j['title'] ?? j['name'] ?? '').toString().trim(),
      season: season,
      episode: episode,
      thumbnailUrl: ArchiveMeta._str(j['thumbnail']),
      overview: ArchiveMeta._str(j['overview'] ?? j['description']),
      released: ArchiveMeta._str(j['released'] ?? j['firstAired']),
    );
  }
}

class ArchiveStream {
  const ArchiveStream(
      {this.url = '',
      this.ytId,
      this.nzbUrl,
      this.servers = const [],
      this.fileIdx,
      this.fileMustInclude,
      this.name,
      this.title,
      this.fileName,
      this.videoHash,
      this.subtitleUrl,
      this.subtitles = const [],
      this.requestHeaders = const {},
      this.bingeGroup,
      this.sizeBytes});

  final String? ytId;

  final String? nzbUrl;
  final List<String> servers;
  final int? fileIdx;
  final String? fileMustInclude;
  bool get isUsenet => !kAppStoreBinary && nzbUrl != null;

  String get linkKey => kAppStoreBinary || url.isNotEmpty || nzbUrl == null
      ? url
      : 'nzb:$nzbUrl#${fileIdx ?? ''}#${fileMustInclude ?? ''}';
  static final Expando<String> _identities = Expando();
  String get identity => _identities[this] ??= _streamIdentity();
  String _streamIdentity() {
    if (ytId != null) return 'yt:$ytId';
    final headers = {
      for (final entry in requestHeaders.entries)
        entry.key.toLowerCase(): entry.value
    };
    final keys = headers.keys.toList()..sort();

    return sha256
        .convert(utf8.encode(jsonEncode([
          linkKey,
          {for (final key in keys) key: headers[key]}
        ])))
        .toString();
  }

  Uri? get playbackUri => ytId != null
      ? (TrailerLinks.videoId(ytId) == null
          ? null
          : Uri.https('www.youtube.com', '/watch', {'v': ytId!}))
      : Uri.tryParse(url);

  static ArchiveStream? fromJson(Map row) {
    final video =
        TrailerLinks.videoId(row['ytId']) ?? TrailerLinks.videoId(row['url']);
    final uri = row['url'] is String ? Uri.tryParse(row['url']) : null;
    final nzb = kAppStoreBinary || video != null || _isWebLink(uri)
        ? null
        : _webLink(row['nzbUrl']);
    if (video == null && nzb == null && !_isWebLink(uri)) return null;
    return ArchiveStream(
        url: video == null && nzb == null ? uri.toString() : '',
        ytId: video,
        nzbUrl: nzb,
        servers: nzb == null
            ? const []
            : [
                for (final s
                    in row['servers'] is List ? row['servers'] : const [])
                  if (s is String && s.trim().isNotEmpty) s.trim()
              ],
        fileIdx:
            nzb == null ? null : num.tryParse('${row['fileIdx']}')?.toInt(),
        fileMustInclude:
            nzb == null ? null : ArchiveMeta._str(row['fileMustInclude']),
        fileName: row['behaviorHints'] is Map
            ? ArchiveMeta._str(row['behaviorHints']['filename'])
            : null,
        bingeGroup: row['behaviorHints'] is Map
            ? ArchiveMeta._str(row['behaviorHints']['bingeGroup'])
            : null,
        requestHeaders: streamRequestHeaders(row['behaviorHints'] is Map &&
                row['behaviorHints']['proxyHeaders'] is Map
            ? row['behaviorHints']['proxyHeaders']['request']
            : null),
        subtitles: [
          for (final item
              in row['subtitles'] is List ? row['subtitles'] : const [])
            if (item is Map)
              if (MediaSubtitle.fromJson(item) case final subtitle?) subtitle,
        ],
        videoHash: row['behaviorHints'] is Map
            ? ArchiveMeta._str(row['behaviorHints']['videoHash'])
            : null,
        sizeBytes: (row['behaviorHints'] is Map
            ? num.tryParse('${row['behaviorHints']['videoSize']}')?.toInt()
            : null),
        name: ArchiveMeta._str(row['name']),
        title: ArchiveMeta._str(row['title'] ?? row['description']),
        subtitleUrl: row['subtitles'] is List &&
                (row['subtitles'] as List).isNotEmpty &&
                row['subtitles'][0] is Map
            ? ArchiveMeta._str(row['subtitles'][0]['url'])
            : null);
  }

  static bool _isWebLink(Uri? uri) =>
      uri != null &&
      ['http', 'https'].contains(uri.scheme) &&
      uri.host.isNotEmpty;

  static String? _webLink(Object? raw) {
    final uri = raw is String ? Uri.tryParse(raw.trim()) : null;
    return _isWebLink(uri) ? uri.toString() : null;
  }

  Map<String, dynamic> toJson() => {
        if (sizeBytes != null ||
            fileName != null ||
            videoHash != null ||
            bingeGroup != null ||
            requestHeaders.isNotEmpty)
          'behaviorHints': {
            if (sizeBytes != null) 'videoSize': sizeBytes,
            if (fileName != null) 'filename': fileName,
            if (videoHash != null) 'videoHash': videoHash,
            if (bingeGroup != null) 'bingeGroup': bingeGroup,
            if (requestHeaders.isNotEmpty)
              'proxyHeaders': {'request': requestHeaders},
          },
        if (subtitles.isNotEmpty)
          'subtitles': [for (final s in subtitles) s.toJson()],
        if (ytId != null) 'ytId': ytId,
        if (url.isNotEmpty) 'url': url,
        if (!kAppStoreBinary && nzbUrl != null) 'nzbUrl': nzbUrl,
        if (servers.isNotEmpty) 'servers': servers,
        if (fileIdx != null) 'fileIdx': fileIdx,
        if (fileMustInclude != null) 'fileMustInclude': fileMustInclude,
        if (name != null) 'name': name,
        if (title != null) 'title': title
      };

  static List<ArchiveStream> trailersFromMetadata(Map data) => [
        for (final key in ['trailers', 'trailerStreams', 'RemoteTrailers'])
          if (data[key] is List)
            for (final row in data[key])
              if (row is Map && row['type'] != 'Clip')
                if (fromJson({
                  ...row,
                  if (row['source'] != null) 'ytId': row['source'],
                  if (row['Url'] != null) 'url': row['Url']
                })
                    case final stream?)
                  stream,
      ];

  final String url;
  final int? sizeBytes;
  final String? fileName;
  final String? videoHash;

  final String? name;

  final String? title;

  String? get label {
    final s = [name, title?.replaceAll(RegExp(r'\s*\n\s*'), ' ')]
        .whereType<String>()
        .join(' · ');
    return s.isEmpty ? null : s;
  }

  final String? subtitleUrl;
  final List<MediaSubtitle> subtitles;
  final Map<String, String> requestHeaders;
  final String? bingeGroup;
}
