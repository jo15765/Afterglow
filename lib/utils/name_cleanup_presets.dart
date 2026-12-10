// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'group_regions.dart';

/// One ready-made clean-up in the playlist editor's Rules (owner,
/// 2026-12-04, from Nuvio One's list: "channel name cleanup to strip tags
/// like USA:, HD and 24/7"): a label and the plain replace rules it adds.
/// They are ordinary regex rules (`EditRule`), so the viewer sees them in
/// the list, can Preview, change or delete them, and older versions read
/// them like any rule.
class NameCleanupPreset {
  const NameCleanupPreset(this.id, this.label, this.rules);

  final String id;

  /// English, like the rest of the editor page.
  final String label;

  /// `EditRule.toJson` shapes: type replace, regex, field name / group.
  final List<Map<String, Object>> rules;

  Map<String, Object> toJson() => {'id': id, 'label': label, 'rules': rules};
}

class NameCleanupPresets {
  NameCleanupPresets._();

  /// A separator after a tag: bars, colons and the like, or a dash with a
  /// space after it ("UK - Gold", never the "AT-X" in "AT-X").
  static const _sep = r'(?:[|:▎┃│⎪•»]+|[-–—](?=\s))';

  /// A flag emoji (two regional indicators).
  static const _flag = r'(?:[\u{1F1E6}-\u{1F1FF}]{2})';

  /// The rule engine keeps 300 characters of a rule (`EditRule.fromJson`):
  /// the country rule lists only the tags the playlist uses, most used
  /// first, while it fits.
  static const maxFind = 300;

  /// The country tags at the start of [titles] (`GroupRegions.keyOf` reads
  /// them: "US:", "|UK|", "[CA]", "USA ▎", "AM | US -"), as the words the
  /// titles really use, most used first; [flags] = some start with a flag.
  static ({List<String> words, bool flags}) countryTagsIn(
      Iterable<String> titles) {
    final count = <String, int>{};
    var flags = false;
    final known = GroupRegions.countryTagWords;
    final flag = RegExp(_flag, unicode: true);
    final word = RegExp(r'[A-Za-z]{2,}');
    for (final title in titles) {
      final found = GroupRegions.keyOf(title);
      if (found == null || !found.country) continue;
      final variant = found.variant;
      if (flag.hasMatch(variant)) flags = true;
      for (final m in word.allMatches(variant)) {
        final w = m[0]!.toUpperCase();
        if (known.contains(w)) count[w] = (count[w] ?? 0) + 1;
      }
    }
    final words = count.keys.toList()
      ..sort((a, b) => count[b]!.compareTo(count[a]!));
    return (words: words, flags: flags);
  }

  /// "US: CNN", "US| CNN", "|US| CNN", "[US] CNN", "(UK) BBC One",
  /// "UK - Gold", "USA ▎ CNN", "AM | US | CNN", "🇺🇸 CNN" -> the rest, for
  /// the tags in [words] (and flags). Only with a separator or brackets
  /// after them, so "UK Gold" stays; tags the playlist doesn't use ("CBC |
  /// News") are never in the list. Null = nothing to remove.
  static String? countryTagPattern(List<String> words, {bool flags = false}) {
    String build(List<String> list) {
      final longestFirst = [...list]
        ..sort((a, b) => b.length.compareTo(a.length));
      final alt = longestFirst.map(RegExp.escape).join('|');
      final code = list.isEmpty
          ? null
          : '[\\[(]?\\s*(?:$alt)\\s*(?:[\\])]\\s*(?:[|:▎┃│⎪•»]+)?|$_sep)';
      final one = [if (flags) _flag, if (code != null) code].join('|');
      return '^(?:\\s*[|▎┃│⎪]?\\s*(?:$one))+\\s*';
    }

    if (words.isEmpty && !flags) return null;
    var kept = [...words];
    var pattern = build(kept);
    while (pattern.length > maxFind && kept.isNotEmpty) {
      kept = kept.sublist(0, kept.length - 1);
      pattern = build(kept);
    }
    if (kept.isEmpty && !flags) return null;
    return pattern;
  }

  /// Quality labels: HD, FHD, UHD, 4K, 8K, SD, QHD, HEVC, H.265 / H.264,
  /// HDR, HDR10(+), 50 / 60 FPS, with their brackets, and the small raised
  /// letters some lists use (ᴴᴰ, ᶠᴴᴰ, ᵁᴴᴰ, ᴿᴬᵂ, ⁴ᴷ). Never inside a word
  /// ("HDTV", "4Kids" stay).
  static const qualityPattern = r'\s*[\[(]?(?<![\w])(?:UHD|FHD|QHD|HD|SD|4K|'
      r'8K|HEVC|H\.?26[45]|HDR10\+|HDR10|HDR|(?:50|60)\s?FPS)(?![\w+])[\])]?'
      r'|[ᵁᶠᴴᴰˢᴿᴬᵂ⁴ᴷᴱᵛᶜ]{2,}';

  /// "24/7", "24/7:", "24 / 7 |".
  static const allDayPattern = r'(?<![\w])24\s*/\s*7(?![\w])\s*(?:[|:\-–]\s*)?';

  /// Stars, dots, arrows and similar decorations.
  static const decorationPattern = r'[★☆✪✦✧◉●○◆◇■□▶►▷⭐❤♥✿❖🔴🔵🟢⚽🏀🏈⚾🎬📺]+';

  /// Brackets left empty by the others: "( )", "[]".
  static const emptyBracketsPattern = r'\(\s*\)|\[\s*\]';

  static Map<String, Object> _rule(String find,
          {String field = 'name', String replace = ''}) =>
      {
        'type': 'replace',
        'find': find,
        if (replace.isNotEmpty) 'replace': replace,
        'regex': true,
        if (field != 'name') 'field': field,
      };

  /// The editor's preset menu, in its order. The country ones only when
  /// the playlist's channel [names] / live group [groups] start with
  /// country tags.
  static List<NameCleanupPreset> all(
      {Iterable<String> names = const [], Iterable<String> groups = const []}) {
    final inNames = countryTagsIn(names);
    final inGroups = countryTagsIn(groups);
    final namePattern = countryTagPattern(inNames.words, flags: inNames.flags);
    final groupPattern =
        countryTagPattern(inGroups.words, flags: inGroups.flags);
    return [
      if (namePattern != null)
        NameCleanupPreset('country_names',
            'Remove country tags from channel names (US: CNN → CNN)', [
          _rule(namePattern),
        ]),
      if (groupPattern != null)
        NameCleanupPreset('country_groups',
            'Remove country tags from group names (US | News → News)', [
          _rule(groupPattern, field: 'group'),
        ]),
      NameCleanupPreset('quality', 'Remove quality tags (HD, FHD, 4K, HEVC…)', [
        _rule(qualityPattern),
        _rule(emptyBracketsPattern),
      ]),
      NameCleanupPreset('all_day', 'Remove 24/7', [
        _rule(allDayPattern),
      ]),
      NameCleanupPreset('decorations', 'Remove decorations (★ ● ▶ …)', [
        _rule(decorationPattern, replace: ' '),
      ]),
    ];
  }

  static List<Map<String, Object>> json(
          {Iterable<String> names = const [],
          Iterable<String> groups = const []}) =>
      [for (final p in all(names: names, groups: groups)) p.toJson()];
}
