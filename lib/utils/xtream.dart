import 'smart_add_parser.dart';

class XtreamHelper {
  static String buildEpgUrl({
    required String server,
    required String username,
    required String password,
  }) {
    final base = normalizeServer(server);
    final user = Uri.encodeQueryComponent(username);
    final pass = Uri.encodeQueryComponent(password);
    return '$base/xmltv.php?username=$user&password=$pass';
  }

  static ({String server, String username, String password})? fromM3uUrl(
      String url) {
    if (!RegExp(r'^https?://[^?#]+/get\.php(?:[?#]|$)', caseSensitive: false)
        .hasMatch(url.trim())) {
      return null;
    }
    final parsed = parseSmartAddText(url);
    if (parsed.serverCandidates.isEmpty ||
        parsed.username.isEmpty ||
        parsed.password.isEmpty) {
      return null;
    }
    return (
      server: parsed.serverCandidates.first,
      username: parsed.username,
      password: parsed.password,
    );
  }

  static String normalizeServer(String server) {
    var s = server.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.isNotEmpty &&
        !RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(s)) {
      s = 'http://$s';
    }
    return s;
  }
}
