import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/settings/epg_settings_screen.dart';
import 'package:nox_iptv/services/epg_database.dart';
import 'package:nox_iptv/services/playlist_edits.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/xmltv_parser.dart';
import 'package:nox_iptv/utils/name_cleanup_presets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-04, from Nuvio One's list: guide times can be moved for a
/// provider whose guide is off, and the playlist editor gets ready-made
/// clean-ups for channel names ("USA:", "HD", "24/7").
void main() {
  group('Guide times', () {
    String t(DateTime d) {
      String two(int v) => v.toString().padLeft(2, '0');
      final u = d.toUtc();
      return '${u.year}${two(u.month)}${two(u.day)}'
          '${two(u.hour)}${two(u.minute)}${two(u.second)} +0000';
    }

    // One clock for every parse: each read DateTime.now() on its own and
    // the guide's times are to the second, so a second ticking over between
    // two parses (a busy full test run) put them 1 s apart.
    final now = DateTime.utc(2026, 12, 7, 20, 0, 0, 500);

    Future<List<EpgRow>> parse(int shiftMinutes) async {
      final start = now.subtract(const Duration(minutes: 10));
      final stop = now.add(const Duration(minutes: 50));
      final xml = '<?xml version="1.0"?><tv>'
          '<programme start="${t(start)}" stop="${t(stop)}" channel="a.ca">'
          '<title>News</title></programme></tv>';
      final rows = <EpgRow>[];
      await parseXmltv(
          Stream.value(utf8.encode(xml)),
          XmltvParseSetup(
              sourceUrl: 'http://g/x.xml',
              now: now,
              noTitle: '-',
              shiftMinutes: shiftMinutes),
          onRows: (r) async => rows.addAll(r));
      return rows;
    }

    test('every programme of the guide moves by the shift', () async {
      final plain = (await parse(0)).single;
      final later = (await parse(90)).single;
      expect(later.startMs - plain.startMs, 90 * 60000);
      expect(later.stopMs - plain.stopMs, 90 * 60000);
      final earlier = (await parse(-60)).single;
      expect(plain.startMs - earlier.startMs, 60 * 60000);
    });

    test('saved per guide link; 0 removes it', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      expect(storage.getGuideShifts(), isEmpty);
      await storage.setGuideShift('http://a/x.xml', 60);
      await storage.setGuideShift('http://b/y.xml', -30);
      expect(storage.getGuideShifts(),
          {'http://a/x.xml': 60, 'http://b/y.xml': -30});
      await storage.setGuideShift('http://a/x.xml', 0);
      expect(storage.getGuideShifts(), {'http://b/y.xml': -30});
    });

    test('labels', () {
      expect(guideShiftLabel(0), "Guide's own times");
      expect(guideShiftLabel(60), '+1 h');
      expect(guideShiftLabel(-30), '−30 min');
      expect(guideShiftLabel(330), '+5 h 30 min');
      expect(guideShiftLabel(-720), '−12 h');
    });
  });

  group('Clean-up presets', () {
    Channel ch(String name, {String group = 'Group'}) => Channel(
        id: 'p::$name',
        rawId: name,
        playlistId: 'p',
        name: name,
        group: group,
        url: 'http://h/1.ts');

    // A playlist whose names / groups use these country tags.
    const names = [
      'US: CNN',
      'UK: BBC',
      'CA| CBC',
      'FR: TF1',
      'AM | US | X',
      'USA ▎ CNN',
      '🇺🇸 CNN'
    ];
    const groups = ['US | News', 'CA: Sports', 'UK | Kids'];

    String renamed(String presetId, String name) {
      final preset = NameCleanupPresets.all(names: names, groups: groups)
          .firstWhere((p) => p.id == presetId);
      final edits = PlaylistEdits(rules: [
        for (final r in preset.rules) EditRule.fromJson(r)!,
      ]);
      return edits.ruleName(ch(name));
    }

    String group(String title) {
      final preset = NameCleanupPresets.all(names: names, groups: groups)
          .firstWhere((p) => p.id == 'country_groups');
      final edits = PlaylistEdits(rules: [
        for (final r in preset.rules) EditRule.fromJson(r)!,
      ]);
      return edits.groupTitle(title);
    }

    test('country tags', () {
      for (final (from, to) in [
        ('US: CNN', 'CNN'),
        ('US| CNN', 'CNN'),
        ('|US| CNN', 'CNN'),
        ('[US] CNN', 'CNN'),
        ('(UK) BBC One', 'BBC One'),
        ('UK - Gold', 'Gold'),
        ('USA ▎ CNN', 'CNN'),
        ('AM | US | CNN', 'CNN'),
        ('FR: TF1 HD', 'TF1 HD'),
        ('🇺🇸 CNN', 'CNN'),
        // Not a country tag: kept.
        ('CBC | News', 'CBC | News'),
        ('UK Gold', 'UK Gold'),
        ('AT-X', 'AT-X'),
        ('ESPN: College', 'ESPN: College'),
        ('TV: Something', 'TV: Something'),
        ('USA Network', 'USA Network'),
      ]) {
        expect(renamed('country_names', from), to, reason: from);
      }
      expect(group('US | News'), 'News');
      expect(group('CA: Sports'), 'Sports');
      expect(group('Sports'), 'Sports');
    });

    test('quality tags', () {
      for (final (from, to) in [
        ('TSN 1 HD', 'TSN 1'),
        ('TSN 1 FHD', 'TSN 1'),
        ('Sky Sports UHD', 'Sky Sports'),
        ('Movie 4K', 'Movie'),
        ('ESPN (HD)', 'ESPN'),
        ('ESPN [FHD]', 'ESPN'),
        ('BBC One ᴴᴰ', 'BBC One'),
        ('Channel HEVC', 'Channel'),
        ('Channel H.265', 'Channel'),
        ('Nature HDR10+', 'Nature'),
        ('F1 50 FPS', 'F1'),
        // Inside a word: kept.
        ('HDTV Classics', 'HDTV Classics'),
        ('4Kids', '4Kids'),
        ('SDTV', 'SDTV'),
      ]) {
        expect(renamed('quality', from), to, reason: from);
      }
    });

    test('24/7 and decorations', () {
      expect(renamed('all_day', '24/7: Friends'), 'Friends');
      expect(renamed('all_day', 'Friends 24/7'), 'Friends');
      expect(renamed('all_day', 'Friends 24 / 7'), 'Friends');
      expect(renamed('all_day', 'Channel 247'), 'Channel 247');
      expect(renamed('decorations', '★ ESPN ★'), 'ESPN');
      expect(renamed('decorations', '● Live ▶ Sports'), 'Live Sports');
    });

    test('presets are ordinary regex rules, each within 300 characters', () {
      // A playlist with every country tag there is: the rule keeps the most
      // used ones that fit.
      final many = [
        for (final (i, w) in [
          'US',
          'UK',
          'CA',
          'FR',
          'DE',
          'ES',
          'IT',
          'PT',
          'BR',
          'MX',
          'AR',
          'NL',
          'BE',
          'CH',
          'AT',
          'PL',
          'RO',
          'GR',
          'TR',
          'SE',
          'NO',
          'DK',
          'FI',
          'IE',
          'IN',
          'PK',
          'AU',
          'NZ',
          'RU',
          'UA',
          'AL',
          'RS',
          'HR',
          'BA',
          'SI',
          'HU',
          'CZ',
          'SK',
          'BG',
          'IL',
          'EG',
          'MA',
          'DZ',
          'TN',
          'LATAM',
          'EXYU',
          'USA',
          'GER',
          'FRA',
          'ITA',
          'ESP',
          'POR',
          'POL',
          'TUR',
          'GRE',
          'IRL',
          'IND',
          'PAK',
          'AUS',
          'NZL',
          'ROU',
          'RUS',
        ].indexed)
          for (var n = 0; n < 70 - i; n++) '$w: Channel $n'
      ];
      final big = NameCleanupPresets.all(names: many)
          .firstWhere((p) => p.id == 'country_names');
      final find = big.rules.single['find'] as String;
      expect(find.length, lessThanOrEqualTo(300));
      expect(find, contains('US'), reason: 'the most used tag kept');
      expect(NameCleanupPresets.all().map((p) => p.id),
          isNot(contains('country_names')),
          reason: 'no country tags in the playlist: no country preset');
      for (final p in NameCleanupPresets.all(names: names, groups: groups)) {
        expect(p.rules, isNotEmpty);
        for (final r in p.rules) {
          final rule = EditRule.fromJson(r)!;
          expect(rule.regex, isTrue);
          expect(rule.pattern, isNotNull, reason: '${p.id}: ${r['find']}');
        }
      }
      expect(NameCleanupPresets.json(names: names).first['label'],
          contains('country'));
    });
  });
}
