import 'archive_service.dart';
import '../models/media_file_info.dart';

int archiveStreamBytes(ArchiveStreamOption option) {
  final stream = option.stream;
  if (stream.sizeBytes case final bytes? when bytes > 0) return bytes;
  return archiveStreamLabelBytes(option);
}

int archiveStreamLabelBytes(ArchiveStreamOption option) {
  final stream = option.stream;
  final match = RegExp(
    r'(\d+(?:[.,]\d+)?)\s*(TiB|GiB|MiB|KiB|TB|GB|MB|KB)\b',
    caseSensitive: false,
  ).firstMatch('${stream.title ?? ''} ${stream.name ?? ''}');
  if (match == null) return 0;
  final number = double.tryParse(match[1]!.replaceAll(',', '.')) ?? 0;
  final unit = match[2]!.toUpperCase();
  final power = switch (unit[0]) {
    'T' => 4,
    'G' => 3,
    'M' => 2,
    _ => 1,
  };
  final base = unit.contains('I') ? 1024 : 1000;
  var bytes = number;
  for (var n = 0; n < power; n++) {
    bytes *= base;
  }
  return bytes.round();
}

MediaFileInfo archiveMediaFileInfo(ArchiveStreamOption option) {
  String label(String text) => text
      .replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  final name = label(option.stream.name ?? '');
  final fallback = label(option.source.name);
  final bytes = archiveStreamBytes(option);
  return MediaFileInfo(
    source: name.isNotEmpty
        ? name
        : (fallback.isEmpty ? 'Media Hub' : fallback),
    sizeBytes: bytes > 0 ? bytes : null,
    option: option,
  );
}

bool archiveStreamIsSeasonPack(ArchiveStreamOption option) {
  final stream = option.stream;
  final text = stream.fileName ?? '${stream.name ?? ''} ${stream.title ?? ''}';
  return !_singleEpisode.hasMatch(text) &&
      (_episodeRange.hasMatch(text) || _seasonOnly.hasMatch(text));
}

final _singleEpisode = RegExp(
  r's\d{1,2}[ ._-]?e\d{1,3}(?!\d)'
  r'(?![ ._-]*(?:-|~|to)[ ._-]*(?:s\d{1,2}[ ._-]?)?e?\d)'
  r'|(?<![a-z0-9])\d{1,2}x\d{2,3}(?!\d)'
  r'|(?<![a-z])ep(?:isode)?[ ._-]?\d{1,3}(?!\d)'
  r'|cap\.?\s?\d{3,4}',
  caseSensitive: false,
);
final _episodeRange = RegExp(
  r'e\d{1,3}[ ._-]*(?:-|~|to)[ ._-]*(?:s\d{1,2}[ ._-]?)?e?\d{1,3}(?!\d)',
  caseSensitive: false,
);
final _seasonOnly = RegExp(
  r'(?<![a-z0-9])s\d{1,2}(?![0-9]|[ ._-]?e\d)|season[ ._-]?\d|complete',
  caseSensitive: false,
);

ArchiveStreamOption? largestArchiveStream(List<ArchiveStreamOption> options) {
  ArchiveStreamOption? best, bestPack;
  var bytes = 0, packBytes = 0;
  for (final option in options) {
    if (option.stream.ytId != null) continue;
    final size = archiveStreamBytes(option);
    if (archiveStreamIsSeasonPack(option)) {
      if (size > packBytes) {
        bestPack = option;
        packBytes = size;
      }
    } else if (size > bytes) {
      best = option;
      bytes = size;
    }
  }
  return best ?? bestPack;
}

bool archiveProviderFailed(
  ArchiveStreamOption option,
  String finalUrl,
  int? servedBytes,
) {
  if (servedBytes == null || servedBytes > 5 * 1000 * 1000) return false;
  if (archiveStreamBytes(option) < 500 * 1000 * 1000) return false;
  final label = '${option.stream.name ?? ''} ${option.stream.title ?? ''}';
  final cached = label.contains('⚡') || label.contains('+]');
  final uncached =
      label.toLowerCase().contains('download') ||
      label.contains('⏳') ||
      finalUrl.toLowerCase().contains('download');
  return cached && !uncached;
}
