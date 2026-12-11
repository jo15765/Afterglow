// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'group_regions.dart';

class NameCleanupPreset {
  const NameCleanupPreset(this.id, this.label, this.rules);

  final String id;

  final String label;

  final List<Map<String, Object>> rules;

  Map<String, Object> toJson() => {'id': id, 'label': label, 'rules': rules};
}

class NameCleanupPresets {
  NameCleanupPresets._();

  static const _sep = r'(?:[|:▎┃│⎪•»]+|[-–—](?=\s))';

  static const _flag = r'(?:[\u{1F1E6}-\u{1F1FF}]{2})';

  static const maxFind = 300;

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

  static const qualityPattern = r'\s*[\[(]?(?<![\w])(?:UHD|FHD|QHD|HD|SD|4K|'
      r'8K|HEVC|H\.?26[45]|HDR10\+|HDR10|HDR|(?:50|60)\s?FPS)(?![\w+])[\])]?'
      r'|[ᵁᶠᴴᴰˢᴿᴬᵂ⁴ᴷᴱᵛᶜ]{2,}';

  static const allDayPattern = r'(?<![\w])24\s*/\s*7(?![\w])\s*(?:[|:\-–]\s*)?';

  static const decorationPattern = r'[★☆✪✦✧◉●○◆◇■□▶►▷⭐❤♥✿❖🔴🔵🟢⚽🏀🏈⚾🎬📺]+';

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
