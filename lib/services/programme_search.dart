// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/epg_program.dart';
import '../utils/title_search.dart';

// Search's programmes (Discord suggestion "Program search": "The ability to
// search for programs when doing a search like on Tivimate"): the TV guide's
// titles are read once (each title once, not each airing), folded off the UI
// isolate, and matched in Dart like channel names (case, accents and any
// script: SQLite's LIKE only ignores the case of ASCII letters), then only
// the matching titles' airings are read (EpgService.searchProgrammes).

/// Letters a title may carry with an accent the viewer doesn't type (é, ç,
/// ñ, š, Greek tonos...): in a LIKE pattern each is one `_` (any one letter).
const _accentable = 'aeiouycnszαεηιουωσ';

/// The query is asked as the viewer types from this many letters on.
const programmeSearchMinLetters = 3;

/// SQL patterns that every title [search] can match passes (a cheap
/// first sieve in the database; [rankProgrammeTitles] decides). Built from
/// the longest word: accentable letters become `_`, other letters stay
/// (SQLite's LIKE ignores the case of ASCII letters only, so a word with
/// other letters also comes as UPPER and Capitalized). A word that would
/// keep fewer than 2 letters (école, été, idée), or may be written with
/// œ / æ, comes as a GLOB pattern instead ([_globPatterns], a few times
/// slower than LIKE). Empty = nothing to ask. Missed by the sieve (the old
/// in-memory match found them): a word typed across the title's punctuation
/// ("spiderman" for "Spider-Man": [EpgService.searchProgrammes] asks again
/// with its start when nothing is found).
///
/// [starts]: titles that start with the query's first word (the best rank,
/// asked first so a common word's many other titles can't crowd them out of
/// the sieve).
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

/// [word] letter by letter, each with its accented and capital forms
/// (`[eEéÉ...]`), plus the same with œ / æ where the word spells them out.
/// A GLOB pattern starts with `*` or `[`, which no LIKE pattern here does:
/// that is how [EpgDatabase.titlesMatching] tells them apart. Words come
/// from [TitleSearch]: letters and digits only, nothing to escape.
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

/// [titles] folded for [rankProgrammeTitles] (an isolate's job: a guide has
/// tens of thousands of titles).
List<(String, FoldedTitle)> prepareProgrammeTitles(List<String> titles) =>
    [for (final t in titles) (t, TitleSearch.prepare(t))];

/// The titles holding every word of [search], best first: its rank (the
/// title starts with the words, then has them together, then apart), then
/// the shorter title, then A-Z. At most [max].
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

/// Whether [p] is on at [now] (OK plays its channel; a later one opens the
/// guide's programme menu).
bool programmeOnNow(EpgProgram p, DateTime now) =>
    !p.start.isAfter(now) && p.stop.isAfter(now);
