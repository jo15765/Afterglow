import 'media_subtitle.dart';
import 'catchup.dart';
import 'media_file_info.dart';
import '../services/channel_name_events.dart' show isEventChannelName;

typedef ChannelLink = ({String playlistId, String rawId});

class Channel {
  Channel({
    required this.id,
    required this.rawId,
    required this.playlistId,
    required String name,
    required this.group,
    required this.url,
    String? logoUrl,
    this.subtitleUrl,
    this.subtitles = const [],
    Map<String, String> httpHeaders = const {},
    this.playlistHeaders = const {},
    this.isFavorite = false,
    this.rating,
    this.addedAt,
    this.seriesId,
    this.seriesName,
    this.seriesCoverUrl,
    this.epgIdOverride,
    this.epgKey,
    this.tmdbId,
    this.releaseDate,
    this.providerYear,
    this.posterUrl,
    this.backdropUrl,
    this.providerPosterUrl,
    this.providerBackdropUrl,
    this.tmdbCheckedMs,
    this.transientPlayback = false,
    this.mediaFileInfo,
    this.onDemand = false,
    this.catchupDays = 0,
    this.catchupKind,
    this.catchupSource,
    this.streamId,
    this.imdbId,
    this.number,
  })  : sourceName = name,
        sourceLogoUrl = logoUrl,
        httpHeaders = playlistHeaders.isEmpty
            ? httpHeaders
            : httpHeaders.isEmpty
                ? playlistHeaders
                : {...playlistHeaders, ...httpHeaders};

  final String id;

  final String rawId;

  final bool onDemand;

  bool get isLive => !onDemand && isLiveId(rawId);

  final int catchupDays;

  final CatchupKind? catchupKind;

  final String? catchupSource;

  final String? streamId;

  final String? imdbId;

  final int? number;

  static int? numberFrom(Object? value) {
    final n = int.tryParse('${value ?? ''}'.trim());
    return n != null && n > 0 ? n : null;
  }

  bool get hasCatchup => isLive && catchupDays > 0 && catchupKind != null;

  final String playlistId;

  final String sourceName;

  String? nameOverride;

  String get name => nameOverride ?? sourceName;
  final String group;
  final String url;

  final bool transientPlayback;

  final MediaFileInfo? mediaFileInfo;

  factory Channel.trailer({required String title, required String url}) {
    final raw = 'arc_vod_trailer_${DateTime.now().microsecondsSinceEpoch}';
    return Channel(
        id: 'trailer::$raw',
        rawId: raw,
        playlistId: 'trailer',
        name: title,
        group: '',
        url: url,
        transientPlayback: true);
  }
  final String? sourceLogoUrl;

  String? logoOverride;

  String? get logoUrl => logoOverride ?? sourceLogoUrl;
  final String? subtitleUrl;

  final List<MediaSubtitle> subtitles;

  final Map<String, String> httpHeaders;

  final Map<String, String> playlistHeaders;
  bool isFavorite;

  final String? rating;

  final DateTime? addedAt;

  int? seriesId;
  String? seriesName;
  String? seriesCoverUrl;

  String? epgIdOverride;

  String? tmdbId;

  DateTime? releaseDate;

  String? posterUrl;

  String? backdropUrl;

  String? providerPosterUrl;

  String? providerBackdropUrl;

  int? tmdbCheckedMs;

  int? providerYear;

  int? get knownYear => providerYear ?? releaseDate?.year;

  String? get anyBackdropUrl {
    for (final u in [backdropUrl, providerBackdropUrl]) {
      if (u != null && u.isNotEmpty) return u;
    }
    return null;
  }

  String get epgId =>
      epgIdOverride ?? (epgKey != null && _ownGuide ? rawId : epgKey) ?? rawId;

  late final bool _ownGuide = isEventChannelName(sourceName);

  final String? epgKey;

  static List<Channel> withUniqueIds(List<Channel> channels) {
    final counts = <String, int>{};
    for (final c in channels) {
      counts[c.id] = (counts[c.id] ?? 0) + 1;
    }
    if (!counts.values.any((n) => n > 1)) return channels;
    final used = {
      for (final e in counts.entries)
        if (e.value == 1) e.key
    };
    return [
      for (final c in channels)
        if (counts[c.id] == 1) c else c._withUniqueRawId(used)
    ];
  }

  Channel _withUniqueRawId(Set<String> used) {
    final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
    var key = segments.isEmpty ? '' : segments.last;
    final dot = key.lastIndexOf('.');
    if (dot > 0) key = key.substring(0, dot);
    final base = key.isEmpty ? '$rawId#' : '$rawId#$key';
    var newRaw = base;
    for (var n = 2; used.contains('$playlistId::$newRaw'); n++) {
      newRaw = '$base~$n';
    }
    used.add('$playlistId::$newRaw');
    return copyWith(
        id: '$playlistId::$newRaw', rawId: newRaw, epgKey: epgKey ?? rawId);
  }

  Channel copyWith(
          {bool? isFavorite,
          String? id,
          String? rawId,
          String? epgKey,
          String? url,
          Map<String, String>? httpHeaders,
          MediaFileInfo? mediaFileInfo,
          bool? onDemand,
          int? catchupDays}) =>
      Channel(
        id: id ?? this.id,
        rawId: rawId ?? this.rawId,
        onDemand: onDemand ?? this.onDemand,
        epgKey: epgKey ?? this.epgKey,
        playlistId: playlistId,
        name: sourceName,
        group: group,
        url: url ?? this.url,
        logoUrl: sourceLogoUrl,
        subtitleUrl: subtitleUrl,
        subtitles: subtitles,

        httpHeaders: httpHeaders ??
            (identical(this.httpHeaders, playlistHeaders)
                ? const {}
                : this.httpHeaders),
        playlistHeaders: httpHeaders == null ? playlistHeaders : const {},
        isFavorite: isFavorite ?? this.isFavorite,
        rating: rating,
        addedAt: addedAt,
        seriesId: seriesId,
        seriesName: seriesName,
        seriesCoverUrl: seriesCoverUrl,
        epgIdOverride: epgIdOverride,
        tmdbId: tmdbId,
        releaseDate: releaseDate,
        providerYear: providerYear,
        posterUrl: posterUrl,
        backdropUrl: backdropUrl,
        providerPosterUrl: providerPosterUrl,
        tmdbCheckedMs: tmdbCheckedMs,
        providerBackdropUrl: providerBackdropUrl,
        transientPlayback: transientPlayback,
        mediaFileInfo: mediaFileInfo ?? this.mediaFileInfo,
        catchupDays: catchupDays ?? this.catchupDays,
        catchupKind: catchupKind,
        catchupSource: catchupSource,
        streamId: streamId,
        imdbId: imdbId,
        number: number,
      )
        ..nameOverride = nameOverride
        ..logoOverride = logoOverride;

  Map<String, dynamic> toJson() => {
        'id': id,
        'rawId': rawId,
        if (onDemand) 'onDemand': true,
        if (epgKey != null) 'epgKey': epgKey,
        'playlistId': playlistId,
        'name': sourceName,
        'group': group,
        'url': url,
        'logoUrl': sourceLogoUrl,
        'subtitleUrl': subtitleUrl,
        if (playlistHeaders.isNotEmpty) 'headers': playlistHeaders,
        'isFavorite': isFavorite,
        'rating': rating,
        'addedAt': addedAt?.millisecondsSinceEpoch,
        'seriesId': seriesId,
        'seriesName': seriesName,
        'seriesCoverUrl': seriesCoverUrl,
        'tmdbId': tmdbId,
        'releaseDate': releaseDate?.millisecondsSinceEpoch,
        if (providerYear != null) 'providerYear': providerYear,
        'posterUrl': posterUrl,
        'backdropUrl': backdropUrl,
        'providerPosterUrl': providerPosterUrl,
        'providerBackdropUrl': providerBackdropUrl,
        if (catchupDays > 0) 'catchupDays': catchupDays,
        if (catchupKind != null) 'catchupKind': catchupKind!.name,
        if (catchupSource != null) 'catchupSource': catchupSource,
        if (streamId != null) 'streamId': streamId,
        if (imdbId != null) 'imdbId': imdbId,
        if (number != null) 'number': number,
      };

  factory Channel.fromJson(Map<String, dynamic> json) => Channel(
        id: json['id'] as String,
        rawId: json['rawId'] as String? ?? json['id'] as String,
        epgKey: json['epgKey'] as String?,
        onDemand: json['onDemand'] as bool? ?? false,
        playlistId: json['playlistId'] as String? ?? 'migrated_default',
        name: json['name'] as String,
        group: json['group'] as String,
        url: json['url'] as String,
        logoUrl: json['logoUrl'] as String?,
        subtitleUrl: json['subtitleUrl'] as String?,
        playlistHeaders: json['headers'] is Map
            ? {
                for (final e in (json['headers'] as Map).entries)
                  '${e.key}': '${e.value}'
              }
            : const {},
        isFavorite: json['isFavorite'] as bool? ?? false,
        rating: json['rating'] as String?,
        addedAt: json['addedAt'] is int
            ? DateTime.fromMillisecondsSinceEpoch(json['addedAt'] as int)
            : null,
        seriesId: json['seriesId'] as int?,
        seriesName: json['seriesName'] as String?,
        seriesCoverUrl: json['seriesCoverUrl'] as String?,
        tmdbId: json['tmdbId'] as String?,
        releaseDate: json['releaseDate'] is int
            ? DateTime.fromMillisecondsSinceEpoch(json['releaseDate'] as int)
            : null,
        providerYear: json['providerYear'] as int?,
        posterUrl: json['posterUrl'] as String?,
        backdropUrl: json['backdropUrl'] as String?,
        providerPosterUrl: json['providerPosterUrl'] as String?,
        providerBackdropUrl: json['providerBackdropUrl'] as String?,
        catchupDays: json['catchupDays'] as int? ?? 0,
        catchupKind: _catchupKindByName[json['catchupKind']],
        catchupSource: json['catchupSource'] as String?,
        streamId: json['streamId'] as String?,
        imdbId: json['imdbId'] as String?,
        number: json['number'] as int?,
      );

  static final Map<String, CatchupKind> _catchupKindByName = {
    for (final k in CatchupKind.values) k.name: k
  };

  static bool isLiveId(String rawId) => !(rawId.startsWith('xt_vod_') ||
      rawId.startsWith('xt_ep_') ||
      isCatchupId(rawId) ||
      isArchiveId(rawId) ||
      isRecordingId(rawId));

  static bool isArchiveId(String rawId) =>
      rawId.startsWith('arc_vod_') || rawId.startsWith('arc_ep_');

  static bool isHubLiveId(String rawId) => rawId.startsWith('hublive_');

  static const recordingPrefix = 'rec_';
  static bool isRecordingId(String rawId) => rawId.startsWith(recordingPrefix);

  static const catchupPrefix = 'cu_';
  static bool isCatchupId(String rawId) => rawId.startsWith(catchupPrefix);
}
