// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/search_sort.dart';
import 'package:nox_iptv/services/search_title_groups.dart';
import 'package:nox_iptv/utils/catalog_year_filter.dart';
import 'package:nox_iptv/utils/display_title.dart';

class _Copy {
  const _Copy(this.name, [this.year]);
  final String name;
  final int? year;
  @override
  String toString() => name;
}

List<SearchTitleGroup<_Copy>> _group(List<_Copy> items) =>
    groupSearchTitles(items, nameOf: (c) => c.name, yearOf: (c) => c.year);

List<List<String>> _names(List<SearchTitleGroup<_Copy>> groups) => [
      for (final g in groups) [for (final c in g.copies) c.name]
    ];

void main() {
  group('titleQualityOf', () {
    test('reads the provider markers, best one wins', () {
      final cases = {
        '4KDV: You Can See Everything (2026)': TitleQuality.dv,
        '4K-DV: Dune': TitleQuality.dv,
        'Dune (2021) DOLBY VISION': TitleQuality.dv,
        'Dune [Dolby Vision]': TitleQuality.dv,
        'Dune 4K DV HDR': TitleQuality.dv,
        '4K: You Can See Everything (2026)': TitleQuality.uhd,
        'UHD: Dune': TitleQuality.uhd,
        'Dune 2160p': TitleQuality.uhd,
        '[4K] Dune': TitleQuality.uhd,
        'UHD HDR: Dune': TitleQuality.uhdHdr,
        'Dune [4K HDR10+]': TitleQuality.uhdHdr,
        'HDR: Dune': TitleQuality.hdr,
        'Dune HDR10': TitleQuality.hdr,
        'FHD | Dune': TitleQuality.fhd,
        'Dune 1080p': TitleQuality.fhd,
        'Dune (Full HD)': TitleQuality.fhd,
        'HD: Dune': TitleQuality.hd,
        'Dune - 720p': TitleQuality.hd,
        'SD - Dune': TitleQuality.sd,
        'You Can See Everything (2026)': TitleQuality.none,
        // Tokens inside words aren't markers.
        'Shadows of the HDTV Age': TitleQuality.none,
        'The DVD Club': TitleQuality.none,
        'Uhdina': TitleQuality.none,
      };
      for (final MapEntry(key: name, value: quality) in cases.entries) {
        expect(titleQualityOf(name), quality, reason: name);
      }
    });

    test('labels are the gold tags', () {
      expect(TitleQuality.dv.label, '4K DV');
      expect(TitleQuality.uhd.label, '4K');
      expect(TitleQuality.uhdHdr.label, '4K HDR');
      expect(TitleQuality.hdr.label, 'HDR');
      expect(TitleQuality.fhd.label, 'FHD');
      expect(TitleQuality.hd.label, 'HD');
      expect(TitleQuality.sd.label, 'SD');
      expect(TitleQuality.none.label, isNull);
    });
  });

  group('searchTitleKey', () {
    test('every quality / format marker shape gives the same key', () {
      const shapes = [
        'You Can See Everything (2026)',
        '4K: You Can See Everything (2026)',
        '4KDV: You Can See Everything (2026)',
        '4K DV: You Can See Everything',
        'UHD: You Can See Everything',
        'FHD: You Can See Everything',
        'HD: You Can See Everything',
        'SD: You Can See Everything',
        'HDR10+: You Can See Everything',
        '[4K] You Can See Everything',
        '| 4K | You Can See Everything',
        '4K - You Can See Everything',
        '4K – You Can See Everything',
        'You Can See Everything 4K',
        'You Can See Everything (2026) 4K',
        'You Can See Everything [4K HDR]',
        'You Can See Everything - HEVC',
        'You Can See Everything H265',
        'You Can See Everything DV',
        'You Can See Everything HDR10',
        'You can see everything (2026) [DOLBY VISION]',
        'You Can See Everything Dolby Vision',
        'YOU CAN SEE EVERYTHING',
        'You Can See Everything!',
        'You Can See Everything - 2026',
      ];
      for (final name in shapes) {
        expect(searchTitleKey(name), 'youcanseeeverything', reason: name);
      }
    });

    test('a real title keeps its colon, numbers and words', () {
      expect(searchTitleKey('CSI: Miami'), 'csimiami');
      expect(searchTitleKey('Blade Runner 2049'), 'bladerunner2049');
      expect(searchTitleKey('1917 (2019)'), '1917');
      expect(searchTitleKey('Spider-Man'), searchTitleKey('Spiderman'));
      expect(searchTitleKey('Amélie'), searchTitleKey('Amelie'));
    });

    test('year from brackets or a separated year at the end', () {
      expect(searchTitleParts('Dune (2021)'), (title: 'Dune', year: 2021));
      expect(searchTitleParts('Dune [2021] 4K'), (title: 'Dune', year: 2021));
      expect(searchTitleParts('Dune - 2021'), (title: 'Dune', year: 2021));
      expect(searchTitleParts('4K: Dune - 2021'), (title: 'Dune', year: 2021));
      expect(searchTitleParts('Blade Runner 2049'),
          (title: 'Blade Runner 2049', year: null));
      expect(searchTitleParts('1917 (2019)'), (title: '1917', year: 2019));
      expect(searchTitleParts('2012'), (title: '2012', year: null));
    });

    test('HD: and SD: prefixes now clean like 4K: (display title too)', () {
      expect(cleanDisplayTitle('HD: Dune (2021)'), 'Dune');
      expect(cleanDisplayTitle('SD: Dune'), 'Dune');
      expect(cleanDisplayTitle('1080p: Dune'), 'Dune');
      expect(cleanDisplayTitle('DOLBY VISION: Dune'), 'Dune');
      expect(cleanDisplayTitle('Dune Dolby Vision'), 'Dune');
      expect(cleanDisplayTitle('CSI: Miami'), 'CSI: Miami');
    });
  });

  group('groupSearchTitles', () {
    test("the Discord report: three copies, one result, best picture first",
        () {
      final groups = _group(const [
        _Copy('4K: You Can See Everything (2026)'),
        _Copy('4KDV: You Can See Everything (2026)'),
        _Copy('Some Other Film'),
        _Copy('You Can See Everything (2026)'),
      ]);
      expect(_names(groups), [
        [
          '4KDV: You Can See Everything (2026)',
          '4K: You Can See Everything (2026)',
          'You Can See Everything (2026)',
        ],
        ['Some Other Film'],
      ]);
      final first = groups.first;
      expect(first.hasCopies, isTrue);
      expect(first.title, 'You Can See Everything');
      expect(first.year, 2026);
      expect(first.displayTitle, 'You Can See Everything (2026)');
      expect(first.best, TitleQuality.dv);
      expect([for (final q in first.qualities) q.label], ['4K DV', '4K', null]);
      expect(groups.last.hasCopies, isFalse);
      expect(groups.last.displayTitle, 'Some Other Film');
    });

    test('quality order DV > 4K > HDR > FHD > HD > SD > none', () {
      final groups = _group(const [
        _Copy('Dune'),
        _Copy('SD: Dune'),
        _Copy('HD: Dune'),
        _Copy('FHD: Dune'),
        _Copy('HDR: Dune'),
        _Copy('UHD: Dune'),
        _Copy('4KDV: Dune'),
      ]);
      expect(groups, hasLength(1));
      expect([for (final q in groups.single.qualities) q.label],
          ['4K DV', '4K', 'HDR', 'FHD', 'HD', 'SD', null]);
    });

    test('different years stay apart; a copy with no year then too', () {
      final groups = _group(const [
        _Copy('Dune (1984)'),
        _Copy('4K: Dune (2021)'),
        _Copy('Dune'),
        _Copy('Dune (2021)'),
      ]);
      expect(_names(groups), [
        ['Dune (1984)'],
        ['4K: Dune (2021)', 'Dune (2021)'],
        ['Dune'],
      ]);
      expect([for (final g in groups) g.year], [1984, 2021, null]);
    });

    test('a copy with no year stays apart from dated copies', () {
      final groups = _group(const [
        _Copy('4K: Avatar'),
        _Copy('Avatar (2009)'),
      ]);
      expect(_names(groups), [
        ['4K: Avatar'],
        ['Avatar (2009)'],
      ]);
      expect([for (final g in groups) g.displayTitle],
          ['Avatar', 'Avatar (2009)']);
    });

    test('...and joins when its catalog year is the same', () {
      final groups = _group(const [
        _Copy('4K: You Can See Everything (2026)'),
        _Copy('You Can See Everything', 2026),
      ]);
      expect(_names(groups), [
        ['4K: You Can See Everything (2026)', 'You Can See Everything'],
      ]);
      expect(groups.single.displayTitle, 'You Can See Everything (2026)');
    });

    test('copies with no year at all still group', () {
      final groups = _group(const [_Copy('4K: Avatar'), _Copy('Avatar')]);
      expect(_names(groups), [
        ['4K: Avatar', 'Avatar'],
      ]);
      expect(groups.single.year, isNull);
    });

    group("cillfog's WAR (LOG-D536X5)", () {
      // TV Shows: the 2026 Sky anthology (no year in its name) and a
      // 1983 movie the provider also lists as a show.
      List<_Copy> shows(int? warYear) => [
            _Copy('WAR', warYear),
            const _Copy('4K: War (1983)'),
          ];
      int? yearOf(_Copy c) => searchTitleYear(c.name) ?? c.year;

      List<SearchTitleGroup<_Copy>> refine(
          List<_Copy> items, CatalogYearFilter? year, SearchSort sort) {
        final kept =
            keepCatalogYear(items, [for (final c in items) yearOf(c)], year);
        return _group(
            sortSearchResults(kept, sort, name: (c) => c.name, year: yearOf));
      }

      for (final warYear in [null, 2026]) {
        test('two cards, never "War (1983) · 2 sources" (WAR year $warYear)',
            () {
          final groups = refine(shows(warYear), null, SearchSort.best);
          expect(_names(groups), [
            ['WAR'],
            ['4K: War (1983)'],
          ]);
          expect([for (final g in groups) g.year], [warYear, 1983]);
        });

        test('Year 1980s: only the 1983 copy, as its own card', () {
          final groups = refine(shows(warYear),
              const CatalogYearFilter.decade(1980), SearchSort.best);
          expect(_names(groups), [
            ['4K: War (1983)'],
          ]);
          expect(groups.single.displayTitle, 'War (1983)');
        });

        test('Sort oldest: each card keeps its own year', () {
          final groups = refine(shows(warYear), null, SearchSort.oldest);
          expect(groups, hasLength(2));
          final byName = {for (final g in groups) g.first.name: g.year};
          expect(byName, {'WAR': warYear, '4K: War (1983)': 1983});
        });
      }

      test('Year 2020s keeps the 2026 show when its year is known', () {
        final groups = refine(
            shows(2026), const CatalogYearFilter.decade(2020), SearchSort.best);
        expect(_names(groups), [
          ['WAR'],
        ]);
        expect(groups.single.displayTitle, 'WAR (2026)');
      });
    });

    test("the catalog's release year counts when the name has none", () {
      final groups = _group(const [
        _Copy('Halloween', 1978),
        _Copy('4K: Halloween', 2018),
        _Copy('Halloween (2018)'),
      ]);
      expect(_names(groups), [
        ['Halloween'],
        ['4K: Halloween', 'Halloween (2018)'],
      ]);
    });

    test('other titles never join, search order kept between results', () {
      final groups = _group(const [
        _Copy('Alien (1979)'),
        _Copy('Aliens (1986)'),
        _Copy('4K: Alien (1979)'),
        _Copy('Alien: Romulus (2024)'),
      ]);
      expect(_names(groups), [
        ['4K: Alien (1979)', 'Alien (1979)'],
        ['Aliens (1986)'],
        ['Alien: Romulus (2024)'],
      ]);
    });

    test('language-tagged copies are copies too (full name on each row)', () {
      final groups = _group(const [
        _Copy('EN - Dune (2021)'),
        _Copy('FR - Dune (2021)'),
      ]);
      expect(groups, hasLength(1));
      expect(groups.single.title, 'Dune');
    });

    test('a name that is only markers is its own result', () {
      final groups = _group(const [_Copy('!!!'), _Copy('???')]);
      expect(groups, hasLength(2));
    });

    test('lastPlayedFirst moves the most recent copy (and its tag) first', () {
      final group = _group(const [
        _Copy('Dune (2021)'),
        _Copy('4K: Dune (2021)'),
        _Copy('FHD: Dune (2021)'),
      ]).single;
      final ranks = {'FHD: Dune (2021)': 3, 'Dune (2021)': 7};
      final ordered = group.lastPlayedFirst((c) => ranks[c.name]);
      expect([for (final c in ordered.copies) c.name],
          ['FHD: Dune (2021)', '4K: Dune (2021)', 'Dune (2021)']);
      expect([for (final q in ordered.qualities) q.label], ['FHD', '4K', null]);
      // Never played: as it was.
      expect(identical(group.lastPlayedFirst((_) => null), group), isTrue);
    });
  });
}
