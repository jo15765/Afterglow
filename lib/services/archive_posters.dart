class ArchivePosters {
  ArchivePosters._();

  static String pattern = '';

  static const placeholders = ['{imdb_id}', '{tmdb_id}', '{type}'];

  static String normalize(String pattern) => pattern.trim().replaceAllMapped(
      RegExp(r'%7B(imdb_id|tmdb_id|type)%7D', caseSensitive: false),
      (m) => '{${m[1]!.toLowerCase()}}');

  static String? apply(
      {required String? imdb, required String? tmdb, required String type}) {
    final p = normalize(pattern);
    if (p.isEmpty || !placeholders.any(p.contains)) return null;
    if (p.contains('{imdb_id}') && imdb == null) return null;
    if (p.contains('{tmdb_id}') && tmdb == null) return null;
    final url = p
        .replaceAll('{imdb_id}', imdb ?? '')
        .replaceAll('{tmdb_id}', tmdb ?? '')
        .replaceAll('{type}', type);
    final uri = Uri.tryParse(url);
    return uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty
        ? url
        : null;
  }
}
