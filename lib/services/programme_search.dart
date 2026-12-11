// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/epg_program.dart';
import '../utils/title_search.dart';

const _accentable = 'aeiouycnszαεηιουωσ';

const programmeSearchMinLetters = 3;

List<String> programmeSievePatterns(TitleSearch search, {bool starts = false}) {
  if (search.compact.runes.length < programmeSearchMinLetters) return const [];
  var word = '';
  for (final t in search.terms) {
    if (starts) {
      word = t;
      break;
    }
    if (t.runes.length > word.runes.length) word = t;
  }
  if (word.isEmpty) return const [];
  final loose = StringBuffer();
  var kept = 0;
  for (final r in word.runes) {
    final ch = String.fromCharCode(r);
    if (_accentable.contains(ch)) {
      loose.write('_');
    } else {
      loose.write(ch);
      kept++;
    }
  }
  if (kept < 2 || word.contains('oe') || word.contains('ae')) {
    return _globPatterns(word, starts);
  }
  final base = loose.toString();
  final ascii = base.codeUnits.every((c) => c < 128);
  final forms = <String>{
    base,
    if (!ascii) base.toUpperCase(),
    if (!ascii) base.substring(0, 1).toUpperCase() + base.substring(1),
  };
  return [for (final f in forms) starts ? '$f%' : '%$f%'];
}

List<String> _globPatterns(String word, bool starts) {
  String of(String w) => [
        for (final r in w.runes)
          switch (String.fromCharCode(r)) {
            'œ' => '[œŒ]',
            'æ' => '[æÆ]',
            final ch => '[${TitleSearch.formsOf(ch)}]',
          }
      ].join();
  final spellings = <String>{
    word,
    word.replaceAll('oe', 'œ'),
    word.replaceAll('ae', 'æ'),
  };
  return [for (final s in spellings) starts ? '${of(s)}*' : '*${of(s)}*'];
}

List<(String, FoldedTitle)> prepareProgrammeTitles(List<String> titles) =>
    [for (final t in titles) (t, TitleSearch.prepare(t))];

List<String> rankProgrammeTitles(
    TitleSearch search, List<(String, FoldedTitle)> titles,
    {int max = 60}) {
  final hits = <(int, String)>[
    for (final (title, folded) in titles)
      if (search.rankFolded(folded) case final rank?) (rank, title)
  ]..sort((a, b) {
      if (a.$1 != b.$1) return a.$1 - b.$1;
      if (a.$2.length != b.$2.length) return a.$2.length - b.$2.length;
      return a.$2.compareTo(b.$2);
    });
  return [for (final h in hits.take(max)) h.$2];
}

bool programmeOnNow(EpgProgram p, DateTime now) =>
    !p.start.isAfter(now) && p.stop.isAfter(now);
