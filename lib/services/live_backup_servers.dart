import '../models/playlist_profile.dart';

class LiveBackupServers {
  LiveBackupServers._();

  static String originOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.hasPort
        ? '${uri.scheme}://${uri.host}:${uri.port}'
        : '${uri.scheme}://${uri.host}';
  }

  static String swapOrigin(String url, String server) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    var base = server.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final query = uri.hasQuery ? '?${uri.query}' : '';
    return '$base${uri.path}$query';
  }

  static List<String> candidatesFor(
      PlaylistProfile? profile, String failedUrl) {
    if (profile == null || !profile.isXtream) return const [];
    final currentOrigin = originOf(failedUrl);
    return profile.serverCandidates
        .where((s) => originOf(s) != currentOrigin)
        .toList();
  }
}

class BackupServerWalk {
  List<String>? _servers;
  int _next = 0;

  List<String> _listFor(PlaylistProfile? profile, String failedUrl) =>
      _servers ??= LiveBackupServers.candidatesFor(profile, failedUrl);

  bool hasNext(PlaylistProfile? profile, String failedUrl) =>
      _next < _listFor(profile, failedUrl).length;

  String? next(PlaylistProfile? profile, String failedUrl) {
    final list = _listFor(profile, failedUrl);
    return _next < list.length ? list[_next++] : null;
  }

  int get tried => _next;

  int get total => _servers?.length ?? 0;

  void reset() {
    _servers = null;
    _next = 0;
  }
}
