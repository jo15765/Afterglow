// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

enum HighlightKind { condensed, recap, play }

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

  final String id;
  final String title;
  final HighlightKind kind;

  final String source;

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
