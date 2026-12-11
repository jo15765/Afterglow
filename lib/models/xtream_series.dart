class XtreamSeries {
  XtreamSeries({
    required this.seriesId,
    required this.playlistId,
    required this.name,
    required this.categoryId,
    this.coverUrl,
    this.isFavorite = false,
    this.rating,
    this.addedAt,
    this.tmdbId,
    this.releaseDate,
    this.providerYear,
    this.posterUrl,
    this.backdropUrl,
    this.providerBackdropUrl,
    this.tmdbCheckedMs,
  }) : id = '$playlistId::series_$seriesId';

  final int seriesId;

  final String playlistId;

  final String id;
  final String name;
  final String categoryId;
  final String? coverUrl;

  final String? rating;

  final DateTime? addedAt;

  String? tmdbId;

  DateTime? releaseDate;

  String? posterUrl;

  String? backdropUrl;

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

  bool isFavorite;

  Map<String, dynamic> toJson() => {
        'seriesId': seriesId,
        'playlistId': playlistId,
        'name': name,
        'categoryId': categoryId,
        'coverUrl': coverUrl,
        'isFavorite': isFavorite,
        'rating': rating,
        'addedAt': addedAt?.millisecondsSinceEpoch,
        'tmdbId': tmdbId,
        'releaseDate': releaseDate?.millisecondsSinceEpoch,
        if (providerYear != null) 'providerYear': providerYear,
        'posterUrl': posterUrl,
        'backdropUrl': backdropUrl,
        'providerBackdropUrl': providerBackdropUrl,
      };

  factory XtreamSeries.fromJson(Map<String, dynamic> json) => XtreamSeries(
        seriesId: json['seriesId'] as int,
        playlistId: json['playlistId'] as String? ?? 'migrated_default',
        name: json['name'] as String,
        categoryId: json['categoryId'] as String,
        coverUrl: json['coverUrl'] as String?,
        isFavorite: json['isFavorite'] as bool? ?? false,
        rating: json['rating'] as String?,
        addedAt: json['addedAt'] is int
            ? DateTime.fromMillisecondsSinceEpoch(json['addedAt'] as int)
            : null,
        tmdbId: json['tmdbId'] as String?,
        releaseDate: json['releaseDate'] is int
            ? DateTime.fromMillisecondsSinceEpoch(json['releaseDate'] as int)
            : null,
        providerYear: json['providerYear'] as int?,
        posterUrl: json['posterUrl'] as String?,
        backdropUrl: json['backdropUrl'] as String?,
        providerBackdropUrl: json['providerBackdropUrl'] as String?,
      );
}
