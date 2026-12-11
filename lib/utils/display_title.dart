library;

const _tagWords =
    r'(?:[A-Z]{2,3}|4K|8K|UHD|FHD|HDR|HDR10|HD|SD|HEVC|H265|H264|x265|x264|'
    r'MULTI|MULTISUB|MULTI-SUB|MULTI SUB|SUB|SUBS|DUB|VOST|VOSTFR|VF|VFF|VO|'
    r'NF|AMZN|DSNP|ATVP|HMAX|WEB|WEBDL|WEB-DL|NETFLIX|DOLBY VISION)';

final RegExp _leadingTag = RegExp(r'^\s*(?:(?:[\[\(|]\s*' +
    _tagWords +
    r'(?:[-_+ ]' +
    _tagWords +
    r')*\s*[\]\)|]\s*[-|•]?\s*)|(?:' +
    _tagWords +
    r'(?:[-_+]' +
    _tagWords +
    r')*\s*[-|•]\s+))');

final RegExp _leadingQualityColon =
    RegExp(r'^\s*(?:(?:4K|8K|UHD|FHD|HDR10\+?|HDR|HD|SDR|SD|DV|DoVi|HEVC|'
        r'H\.?26[45]|[xX]26[45]|2160p|1080p|720p|DOLBY[ -]?VISION)[-_ +]?)+'
        r'\s*:\s*');

final RegExp _bracketGroup = RegExp(r'\s*\[[^\]]*\]\s*');

final RegExp _parenTagOrYear = RegExp(
    r'\s*\(\s*(?:(?:19|20)\d{2}|' +
        _tagWords +
        r'(?:[-_ ]' +
        _tagWords +
        r')*)\s*\)\s*',
    caseSensitive: false);

final RegExp _trailingTag = RegExp(
    r'(?:\s*[-|•]?\s+(?:4K|8K|UHD|FHD|HDR|HDR10|HEVC|H265|MULTI|MULTISUB|'
    r'MULTI-SUB|VOSTFR|VOST|VFF|VF|DOLBY[ -]?VISION))+\s*$',
    caseSensitive: false);

final RegExp _edgeSeparators = RegExp(r'^[\s\-|•:·–—]+|[\s\-|•:·–—]+$');
final RegExp _spaces = RegExp(r'\s{2,}');

final RegExp _episodeCode = RegExp(
    r'\b(?:S\d{1,3}\s*[-.]?\s*E\d{1,4}(?:\s*-\s*E?\d{1,4})?|\d{1,2}x\d{1,3}|S\d{1,3}|E\d{1,4}|EP\.?\s*\d{1,4})\b',
    caseSensitive: false);

final RegExp _genericEpisode = RegExp(
    r'^(?:(?:episode|épisode|episodio|folge|aflevering|ep\.?)\s*)?\d{1,4}$',
    caseSensitive: false);

String cleanDisplayTitle(String raw) {
  var t = raw;
  for (var i = 0; i < 3; i++) {
    final next =
        t.replaceFirst(_leadingQualityColon, '').replaceFirst(_leadingTag, '');
    if (next == t) break;
    t = next;
  }
  t = t.replaceAll(_bracketGroup, ' ');
  t = t.replaceAll(_parenTagOrYear, ' ');
  t = t.replaceFirst(_trailingTag, '');
  t = t.replaceAll(_spaces, ' ').replaceAll(_edgeSeparators, '');
  t = stripReleaseTags(t);
  return t.isEmpty ? raw.trim() : t;
}

const _releaseTags = r'(?:NF|AMZN|DSNP|HMAX|ATVP|HULU|PCOK|PMTP|STAN|CRAV|'
    r'WEB-DL|WEBDL|WEB-Rip|WEBRip|WEBRIP|WEB|BluRay|BLURAY|BDRip|BRRip|'
    r'HDR10\+|HDR10|HDR|DoVi|DV|4K|8K|UHD|2160p|1080p|720p|576p|480p|FHD|HD|'
    r'SD|[xX]26[45]|[hH]\.?26[45]|HEVC|AVC|10bit|DDP?\s?[257]\.1|DD\+|EAC3|'
    r'AC3|AAC|ATMOS|Atmos|MULTI-SUB|MULTISUB|MULTI|VOSTFR|VOST|VFF|VFQ|VF|VO|'
    r'SUBS|SUB|DUB|REPACK|PROPER)';
const _tagSep = r'[\s\-|.•·_/]';

final RegExp _trailingRelease = RegExp(r'(?:^|' +
    _tagSep +
    r'+)(?:' +
    _releaseTags +
    r'|\[[^\]]*\])' +
    _tagSep +
    r'*$');
final RegExp _leadingRelease = RegExp(r'^' +
    _tagSep +
    r'*(?:' +
    _releaseTags +
    r'|\[[^\]]*\])(?=$|' +
    _tagSep +
    r')' +
    _tagSep +
    r'*');
final RegExp _edgeTagSeparators =
    RegExp(r'^[\s\-|•:·–—._/]+|[\s\-|•:·–—._/]+$');

String stripReleaseTags(String raw) {
  var t = raw;
  for (var i = 0; i < 12; i++) {
    final next =
        t.replaceFirst(_trailingRelease, '').replaceFirst(_leadingRelease, '');
    if (next == t) break;
    t = next;
  }
  return t.replaceAll(_edgeTagSeparators, '').replaceAll(_spaces, ' ').trim();
}

List<String> qualityTagsOf(String raw) {
  final tags = <String>[];
  if (RegExp(r'\b(?:4K|UHD|2160p)\b', caseSensitive: false).hasMatch(raw)) {
    tags.add('4K');
  }
  if (RegExp(r'\b(?:HDR10\+?|HDR|DV|DoVi)\b').hasMatch(raw)) tags.add('HDR');
  return tags;
}

int? yearFromTitle(String raw) {
  final match = RegExp(r'\((19|20)\d{2}\)').firstMatch(raw);
  if (match == null) return null;
  return int.tryParse(match.group(0)!.substring(1, 5));
}

String? episodeDisplayTitle(String rawTitle, String seriesName) {
  var t = rawTitle;

  t = t.replaceFirst(RegExp(r'^S\d+E[^\s]*\s+—\s+'), '');
  for (final name in {seriesName, cleanDisplayTitle(seriesName)}) {
    final n = name.trim();
    if (n.length < 2) continue;
    t = t.replaceAll(RegExp(RegExp.escape(n), caseSensitive: false), ' ');
  }
  t = t.replaceAll(_episodeCode, ' ');
  t = cleanDisplayTitle(t);

  final stripped = stripReleaseTags(t.replaceAll(_edgeSeparators, '').trim());
  if (stripped.isEmpty ||
      _genericEpisode.hasMatch(stripped) ||
      !RegExp(r'[A-Za-zÀ-ÿ0-9]').hasMatch(stripped)) {
    return null;
  }
  return stripped;
}
