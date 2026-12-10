// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// What a highlight video is, in the order a game's list shows them.
enum HighlightKind { condensed, recap, play }

/// One highlight video of a finished game: Sports Trak > a game >
/// Highlights (owner, 2026-12-04, from Nuvio One's list). The leagues' and
/// ESPN's own videos, no key needed.
class GameHighlight {
  const GameHighlight({
    required this.id,
    required this.title,
    required this.kind,
    required this.source,
    this.url,
    this.brightcoveId,
    this.duration,
    this.thumbnail,
  });

  /// Unique within its game: `<source>:<the source's id>`.
  final String id;
  final String title;
  final HighlightKind kind;

  /// Who made it: 'ESPN', 'NHL', 'MLB'.
  final String source;

  /// An MP4 or HLS link; null for an NHL video, whose signed links are
  /// asked for when it plays ([brightcoveId]).
  final String? url;
  final String? brightcoveId;
  final Duration? duration;
  final String? thumbnail;

  GameHighlight withUrl(String url) => GameHighlight(
      id: id,
      title: title,
      kind: kind,
      source: source,
      url: url,
      brightcoveId: brightcoveId,
      duration: duration,
      thumbnail: thumbnail);

  @override
  String toString() => 'GameHighlight($id, $kind, $title)';
}

/// An ESPN summary's `videos` entry: its HLS link (adaptive), else the HD /
/// plain MP4. ESPN's country lists (`geoRestrictions`) are not applied
/// (owner, 2026-12-04: it served its NHL clips to Canada although the
/// lists leave Canada out). Null without a link.
GameHighlight? espnHighlight(Map v) {
  final links = v['links'];
  final source = links is Map ? links['source'] : null;
  String? href(Object? x) {
    final h = x is Map ? x['href']?.toString() : null;
    return h == null || h.isEmpty ? null : h;
  }

  final url = source is Map
      ? href(source['HLS']) ?? href(source['HD']) ?? href(source)
      : null;
  if (url == null) return null;
  final title = (v['headline'] ?? v['title'] ?? '').toString().trim();
  final seconds = v['duration'];
  final lower = title.toLowerCase();
  return GameHighlight(
    id: 'espn:${v['id']}',
    title: title,
    kind: lower.contains('highlights') || lower.contains('recap')
        ? HighlightKind.recap
        : HighlightKind.play,
    source: 'ESPN',
    url: url,
    duration: seconds is num && seconds > 0
        ? Duration(seconds: seconds.round())
        : null,
    thumbnail: v['thumbnail']?.toString(),
  );
}
