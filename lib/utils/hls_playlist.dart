// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

final _uriAttribute = RegExp(r'URI="([^"]*)"');

/// [text] (an HLS playlist fetched from [base]) with every link (variant
/// and segment lines, `URI="..."` of keys, init sections, media and I-frame
/// playlists) made absolute and handed to [wrap]; other schemes (`skd://`,
/// `data:`) stay as they are. A playlist's DNS relay (`PlaylistDnsRelay`)
/// and the V-Musik server (`MusicServer`) both pass a stream's pieces
/// through themselves this way.
String rewriteHlsPlaylist(
    String text, Uri base, String Function(Uri link) wrap) {
  String? relay(String link) {
    final trimmed = link.trim();
    if (trimmed.isEmpty) return null;
    final Uri resolved;
    try {
      resolved = base.resolve(trimmed);
    } catch (_) {
      return null;
    }
    if (!(resolved.isScheme('http') || resolved.isScheme('https'))) {
      return null;
    }
    return wrap(resolved);
  }

  final out = StringBuffer();
  for (final line in const LineSplitter().convert(text)) {
    final t = line.trim();
    if (t.isEmpty) {
      out.writeln(line);
    } else if (t.startsWith('#')) {
      out.writeln(line.replaceAllMapped(_uriAttribute, (m) {
        final r = relay(m[1]!);
        return r == null ? m[0]! : 'URI="$r"';
      }));
    } else {
      out.writeln(relay(t) ?? line);
    }
  }
  return out.toString();
}
