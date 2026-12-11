// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

final _uriAttribute = RegExp(r'URI="([^"]*)"');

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
