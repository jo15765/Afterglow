import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/fr.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/l10n/pt.dart';

/// European Portuguese (pt-PT): Ricardo Simões' translation (PR #19), the
/// strings added after it started filled in the same style.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Portuguese covers every French key', () {
    expect(kFr.keys.where((k) => !kPt.containsKey(k)), isEmpty);
  });

  test('Portuguese keeps every {placeholder} of its English key', () {
    final re = RegExp(r'\{[a-zA-Z0-9_]+\}');
    // `{s}` after a letter is English's plural "s" ("day{s}"); Portuguese
    // rephrases those strings without it.
    final pluralS = RegExp(r'(?<=[a-z])\{s\}');
    for (final e in kPt.entries) {
      final want = re
          .allMatches(e.key.replaceAll(pluralS, ''))
          .map((m) => m[0])
          .toList()
        ..sort();
      final got = re.allMatches(e.value).map((m) => m[0]).toList()..sort();
      expect(got, want, reason: e.key);
    }
  });

  test('picking Portuguese keeps the fork in US English', () async {
    // Afterglow TV fork: US English only (FORK.md). The Portuguese
    // dictionary is still compiled in (see the coverage test above) but
    // is never selected.
    await L10n.apply('pt');
    expect(L10n.code, 'en');
    expect(L10n.locale.toString(), 'en_US');
    expect(tr('Settings'), 'Settings');
    expect(tr('Season {season}', {'season': 2}), 'Season 2');
    expect(trSports('Final'), 'Final');
    expect(trSports('Halftime'), 'Halftime');
    expect(trSports('2OT'), '2OT');
    await L10n.apply('en');
  });
}
