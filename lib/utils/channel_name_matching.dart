library;

const Set<String> _qualityTokens = {
  'HD',
  'HEVC',
  'UHD',
  'FHD',
  'SD',
  'HDR',
  'H265',
  'H264',
  'RAW',
};

String _stripLeadingTag(String name) {
  var bestIndex = -1;
  var bestSepLength = 0;
  for (final sep in const ['|', ':', ' - ']) {
    final idx = name.indexOf(sep);
    if (idx > 0 && (bestIndex == -1 || idx < bestIndex)) {
      bestIndex = idx;
      bestSepLength = sep.length;
    }
  }
  if (bestIndex == -1) return name;
  return name.substring(bestIndex + bestSepLength);
}

Set<String> normalizedChannelTokens(String name) {
  final withoutTag = _stripLeadingTag(name);
  final cleaned = withoutTag.toUpperCase().replaceAll(_punctuation, ' ');
  return cleaned
      .split(_spaces)
      .where((t) => t.isNotEmpty && !_qualityTokens.contains(t))
      .toSet();
}

bool channelNamesMatch(String a, String b) =>
    canonicalChannelKey(a).isNotEmpty &&
    canonicalChannelKey(a) == canonicalChannelKey(b);

String canonicalChannelKey(String name) {
  final tokens = normalizedChannelTokens(name).toList()..sort();
  return tokens.join('\u0000');
}

final _lettersThenDigits = RegExp(r'^([A-Z]+)(\d+)$');

final _punctuation = RegExp(r'[^\w+]');
final _spaces = RegExp(r'\s+');

const Set<String> _copyTokens = {
  ..._qualityTokens,
  '4K',
  '8K',
  '2160P',
  '1080P',
  '720P',
  '50FPS',
  '60FPS',
};

const Map<String, String> _sameRegion = {
  'QC': 'CA',
  'QUEBEC': 'CA',
  'CAFR': 'CA',
  'FRCA': 'CA',
  'CAEN': 'CA',
  'USA': 'US',
  'GB': 'UK',
};

const Map<int, String> _plainLetter = {
  0xC0: 'A', 0xC1: 'A', 0xC2: 'A', 0xC3: 'A', 0xC4: 'A', 0xC5: 'A',
  0xC7: 'C',
  0xC8: 'E', 0xC9: 'E', 0xCA: 'E', 0xCB: 'E',
  0xCC: 'I', 0xCD: 'I', 0xCE: 'I', 0xCF: 'I',
  0xD1: 'N',
  0xD2: 'O', 0xD3: 'O', 0xD4: 'O', 0xD5: 'O', 0xD6: 'O', 0xD8: 'O',
  0xD9: 'U', 0xDA: 'U', 0xDB: 'U', 0xDC: 'U',
  0xDD: 'Y',
};

String _plainUpper(String text) {
  final upper = text.toUpperCase();
  if (upper.codeUnits.every((c) => c < 128)) return upper;
  final out = StringBuffer();
  for (final c in upper.codeUnits) {
    final plain = _plainLetter[c];
    plain == null ? out.writeCharCode(c) : out.write(plain);
  }
  return out.toString();
}

String channelCopyKey(String name) {
  final hit = _copyKeys[name];
  if (hit != null) return hit;
  final key = _channelCopyKey(name);
  if (_copyKeys.length >= _copyKeysMax) _copyKeys.clear();
  _copyKeys[name] = key;
  return key;
}

final _copyKeys = <String, String>{};

const _copyKeysMax = 120000;

Map<String, String> channelCopyKeysOf(Iterable<String> names) =>
    {for (final n in names) n: _channelCopyKey(n)};

void rememberChannelCopyKeys(Map<String, String> keys) {
  if (_copyKeys.length + keys.length > _copyKeysMax) _copyKeys.clear();
  if (keys.length <= _copyKeysMax) _copyKeys.addAll(keys);
}

String _channelCopyKey(String name) {
  final rest = _stripLeadingTag(name);
  final rawTag = _plainUpper(name.substring(0, name.length - rest.length))
      .replaceAll(_punctuation, '');
  final tag = _sameRegion[rawTag] ?? rawTag;
  final tokens = _plainUpper(rest)
      .replaceAll(_punctuation, ' ')
      .split(_spaces)
      .where((t) => t.isNotEmpty && !_copyTokens.contains(t))

      .expand((t) => switch (_lettersThenDigits.firstMatch(t)) {
            final m? => [m[1]!, m[2]!],
            null => [t],
          })
      .toList()
    ..sort();
  return tokens.isEmpty ? '' : '$tag|${tokens.join(' ')}';
}

bool channelCopyMayMatch(String name, String probe) {
  if (probe.isEmpty) return true;
  final upper = name.toUpperCase();
  return upper.contains(probe) || upper.codeUnits.any((c) => c >= 128);
}

String channelCopyProbe(String key) {
  final words = key.substring(key.indexOf('|') + 1).split(' ');
  return words.fold('', (a, b) => b.length > a.length ? b : a);
}
