import 'dart:convert';

import '../models/channel.dart';

class NetworkFile {
  const NetworkFile({
    required this.path,
    required this.name,
    required this.size,
    required this.modified,
    this.details,
  });

  final String path;
  final String name;
  final int size;
  final DateTime modified;

  final Map<String, dynamic>? details;

  static NetworkFile? fromJson(Map m) {
    final path = m['path'];
    final name = m['name'];
    if (path is! String || name is! String) return null;
    Map<String, dynamic>? details;
    if (m['details'] case final String raw) {
      try {
        final d = jsonDecode(raw);
        if (d is Map) details = Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return NetworkFile(
      path: path,
      name: name,
      size: (m['size'] as num?)?.toInt() ?? 0,
      modified: DateTime.fromMillisecondsSinceEpoch(
          (m['modified'] as num?)?.toInt() ?? 0),
      details: details,
    );
  }

  String? _s(String key) {
    final v = details?[key];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  String get title => _s('title') ?? titleFromName(name);

  String get group => _s('group') ?? '';

  String? get poster => _s('poster') ?? _s('logo');

  int get durationSec => (details?['durationSec'] as num?)?.toInt() ?? 0;

  String get extension {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? 'mkv' : name.substring(dot + 1).toLowerCase();
  }

  bool get savedByVesper => _vesperName.hasMatch(name);

  bool get ready => details != null || !savedByVesper;

  Channel toChannel() => Channel(
        id: '${Channel.recordingPrefix}net_${stableHash(path)}',
        rawId: '${Channel.recordingPrefix}net_${stableHash(path)}',
        playlistId: '',
        name: group.isEmpty ? title : '$group · $title',
        group: group,
        url: path,
        logoUrl: poster,
      );

  static final _vesperName = RegExp(
      r'^\d{4}-\d{2}-\d{2}_.+_(dl[0-9a-z]+_\d+|[0-9a-z]{8,14})\.[A-Za-z0-9]{2,4}$');

  static String titleFromName(String name) {
    var t = name;
    final dot = t.lastIndexOf('.');
    if (dot > 0) t = t.substring(0, dot);
    final m =
        RegExp(r'^\d{4}-\d{2}-\d{2}_(.+)_(dl[0-9a-z]+_\d+|[0-9a-z]{8,14})$')
            .firstMatch(t);
    if (m != null) t = m.group(1)!;
    t = t.replaceAll(RegExp(r'[._]+'), ' ').replaceAll(RegExp(r'\s+'), ' ');
    return t.trim().isEmpty ? name : t.trim();
  }

  static String stableHash(String s) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }
}

List<NetworkFile> networkFilesToShow(List<NetworkFile> all,
    {required Set<String> ownPaths, required Set<String> copiedFrom}) {
  final list = [
    for (final f in all)
      if (f.ready && !ownPaths.contains(f.path) && !copiedFrom.contains(f.path))
        f,
  ]..sort((a, b) => b.modified.compareTo(a.modified));
  return list;
}

String networkDetailsPath(String path) {
  final slash = path.lastIndexOf('/');
  return '${path.substring(0, slash)}/.vespertv/${path.substring(slash + 1)}.json';
}
