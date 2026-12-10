import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/fr.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/l10n/pl.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Polish covers every French key', () {
    expect(kFr.keys.where((k) => !kPl.containsKey(k)), isEmpty);
  });

  test('Polish keeps every {placeholder} of its English key', () {
    final re = RegExp(r'\{[a-zA-Z0-9_]+\}');
    // `{s}` after a letter is English's plural "s" ("day{s}"); Polish
    // rephrases those strings without it.
    final pluralS = RegExp(r'(?<=[a-z])\{s\}');
    for (final e in kPl.entries) {
      final key = e.key.replaceAll(RegExp(r'#few$'), '');
      final want = re
          .allMatches(key.replaceAll(pluralS, ''))
          .map((m) => m[0])
          .toList()
        ..sort();
      final got = re.allMatches(e.value).map((m) => m[0]).toList()..sort();
      expect(got, want, reason: e.key);
    }
  });

  test('picking Polish keeps the fork in US English', () async {
    // Afterglow TV fork: US English only (FORK.md).
    await L10n.apply('pl');
    expect(L10n.code, 'en');
    expect(tr('Settings'), 'Settings');
    expect(tr('Season {season}', {'season': 2}), 'Season 2');
    expect(trSports('Final'), 'Final');
    expect(trSports('2OT'), '2OT');
    await L10n.apply('en');
  });

  test('plurals use the US English one / other forms', () async {
    await L10n.apply('pl');
    String playlists(int n) => trPlural(n, '{n} playlist', '{n} playlists');
    expect(playlists(1), '1 playlist');
    expect(playlists(2), '2 playlists');
    expect(playlists(5), '5 playlists');
    expect(trPlural(1, '{n} day', '{n} days'), '1 day');
    expect(trPlural(3, '{n} day', '{n} days'), '3 days');
    await L10n.apply('en');
  });
}
