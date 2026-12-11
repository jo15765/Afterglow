class VodDetails {
  const VodDetails({
    this.plot,
    this.posterUrl,
    this.backdropUrls = const [],
    this.trailers = const [],
    this.genre,
    this.cast,
    this.director,
    this.releaseDate,
    this.durationSeconds,
    this.rating,
  });

  static const empty = VodDetails();

  final String? plot;

  final String? posterUrl;

  final List<String> backdropUrls;
  final List<String> trailers;
  final String? genre;
  final String? cast;
  final String? director;

  final String? releaseDate;

  final int? durationSeconds;

  final String? rating;

  String? get backdropUrl => backdropUrls.isEmpty ? null : backdropUrls.first;

  int? get year {
    final raw = releaseDate;
    if (raw == null) return null;
    final match = RegExp(r'(19|20)\d{2}').firstMatch(raw);
    return match == null ? null : int.tryParse(match.group(0)!);
  }
}
