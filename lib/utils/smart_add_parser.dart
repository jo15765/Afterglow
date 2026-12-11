library;

const _usernameLabels = 'username|user|login|un';
const _passwordLabels = 'password|pass|pwd|psw|pw';

const _labelWords =
    '$_usernameLabels|$_passwordLabels|url|dns|server|domain|type|exp|expiry|backup|m3u';

const _descriptorStopWords = r'smarttv|smarters|xtream|enigma|\bmag\b|m3u8?';

class SmartAddResult {
  const SmartAddResult(
      {required this.serverCandidates,
      required this.username,
      required this.password});

  final List<String> serverCandidates;
  final String username;
  final String password;

  bool get isEmpty =>
      serverCandidates.isEmpty && username.isEmpty && password.isEmpty;
}

String _stripTrailingPunctuation(String s) =>
    s.replaceFirst(RegExp(r'''[),.;:'"]+$'''), '');

String _normalizeProviderText(String raw) {
  var text = raw.replaceAll('：', ':').replaceAll('＝', '=');

  text = text.replaceAllMapped(
    RegExp(r'([^\s])(https?://)', caseSensitive: false),
    (m) => '${m[1]} ${m[2]}',
  );

  final labelRe =
      RegExp('([^\\s?&])(?=(?:$_labelWords)\\s*[:=])', caseSensitive: false);
  text = text.replaceAllMapped(labelRe, (m) => '${m[1]} ');
  return text;
}

bool _isStreamUrl(String u) {
  if (RegExp(r'[?&](username|user)=', caseSensitive: false).hasMatch(u)) {
    return true;
  }
  if (RegExp(r'get\.php|player_api\.php|panel_api\.php|xmltv\.php',
          caseSensitive: false)
      .hasMatch(u)) {
    return true;
  }
  return false;
}

String? _originOf(String url) {
  try {
    final parsed = Uri.parse(url);
    if (!parsed.hasScheme || parsed.host.isEmpty) return null;
    return parsed.origin;
  } catch (_) {
    return null;
  }
}

SmartAddResult parseSmartAddText(String raw) {
  final text = _normalizeProviderText(raw);

  final urlRegex = RegExp(r'''https?://[^\s"'<>]+''', caseSensitive: false);
  final foundUrls = urlRegex
      .allMatches(text)
      .map((m) => _stripTrailingPunctuation(m.group(0)!));
  final urls = foundUrls.toSet().toList();

  var username = '';
  var password = '';
  const stopLookahead = '(?=\\s|&|\$|$_descriptorStopWords)';

  const labelSeparator = '(?:\\s*[:=-]\\s*|\\s*\\n\\s*)';
  final userMatch = RegExp(
    '\\b(?:$_usernameLabels)\\b$labelSeparator([^\\s&]+?)$stopLookahead',
    caseSensitive: false,
  ).firstMatch(text);
  if (userMatch != null) {
    username = _stripTrailingPunctuation(userMatch.group(1)!);
  }
  final passMatch = RegExp(
    '\\b(?:$_passwordLabels)\\b$labelSeparator([^\\s&]+?)$stopLookahead',
    caseSensitive: false,
  ).firstMatch(text);
  if (passMatch != null) {
    password = _stripTrailingPunctuation(passMatch.group(1)!);
  }

  final streamUrls = urls.where(_isStreamUrl).toList();
  final plainUrls = urls.where((u) => !_isStreamUrl(u)).toList();

  if (streamUrls.isNotEmpty) {
    final parsed = Uri.tryParse(streamUrls.first);
    if (parsed != null) {
      final qUser =
          parsed.queryParameters['username'] ?? parsed.queryParameters['user'];
      final qPass =
          parsed.queryParameters['password'] ?? parsed.queryParameters['pass'];
      if (username.isEmpty && qUser != null) username = qUser;
      if (password.isEmpty && qPass != null) password = qPass;
    }
  }

  final origins = <String>[];
  for (final u in [...streamUrls, ...plainUrls]) {
    final origin = _originOf(u);
    if (origin != null && !origins.contains(origin)) origins.add(origin);
  }

  return SmartAddResult(
      serverCandidates: origins, username: username, password: password);
}
