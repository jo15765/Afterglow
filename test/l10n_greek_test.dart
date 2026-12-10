import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/el.dart';
import 'package:nox_iptv/l10n/fr.dart';
import 'package:nox_iptv/l10n/l10n.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Greek covers every French key', () {
    expect(kFr.keys.where((k) => !kEl.containsKey(k)), isEmpty);
  });

  test('picking Greek keeps the fork in US English', () async {
    // Afterglow TV fork: US English only (FORK.md). The Greek
    // dictionary is still compiled in (see the coverage test above) but
    // is never selected.
    await L10n.apply('el');
    expect(L10n.code, 'en');
    expect(L10n.locale.toString(), 'en_US');
    expect(tr('Settings'), 'Settings');
    expect(tr('Season {season}', {'season': 2}), 'Season 2');
    expect(trSports('Final'), 'Final');
    await L10n.apply('en');
  });
}
