import 'dart:io';

enum ImageKind { poster, backdrop, still }

const _posterWidths = [154, 185, 342, 500, 780];
const _backdropWidths = [300, 780, 1280];
const _stillWidths = [185, 300];

final RegExp _tmdbImage = RegExp(
    r'^(?:https?:)?//(?:image\.tmdb\.org|(?:www\.)?themoviedb\.org)/t/p/([^/]+)(/[^/?#]+)$',
    caseSensitive: false);

String hdImageUrl(String url, ImageKind kind, int targetPx) {
  final match = _tmdbImage.firstMatch(url.trim());
  if (match == null) return url;
  final file = match.group(2)!;
  if (file.toLowerCase().endsWith('.svg')) return url;
  final widths = switch (kind) {
    ImageKind.poster => _posterWidths,
    ImageKind.backdrop => _backdropWidths,
    ImageKind.still => _stillWidths,
  };
  String size = 'w${widths.last}';
  var found = false;
  for (final w in widths) {
    if (w >= targetPx) {
      size = 'w$w';
      found = true;
      break;
    }
  }
  if (!found && !Platform.isAndroid) size = 'original';
  return 'https://image.tmdb.org/t/p/$size$file';
}

String? firstImageUrl(Iterable<String?> urls) {
  for (final u in urls) {
    if (u != null && u.trim().isNotEmpty) return u;
  }
  return null;
}
