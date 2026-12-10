import 'package:flutter/widgets.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'de.dart';
import 'el.dart';
import 'es.dart';
import 'fr.dart';
import 'it.dart';
import 'pl.dart';
import 'pt.dart';
import 'uk.dart';
import '../utils/app_store.dart' show kAppStoreBinary;

/// App-wide UI language. English strings in the code are the keys
/// (`tr('Settings')`); [_dictionaries] maps them to each other language
/// ([kFr], [kEs], [kIt], [kEl], [kDe], [kPl], [kUk], [kPt]). A missing entry falls back to the English text, so
/// a forgotten string shows in English, never blank.
///
/// Deliberately not Flutter's gen-l10n: many strings live in services and
/// dialogs without a BuildContext, and English-as-key keeps the code readable.
/// The language is applied once at startup (before `runApp`) and again from
/// Settings > General, which remounts the UI so every screen rebuilds.
///
/// Adding a language: a dictionary file like fr.dart, an entry in
/// [_dictionaries] + [supportedLocales], a row in General settings'
/// `_languages`, and its words for [trSports] in [_sportsLanguages].
class L10n {
  L10n._();

  /// Kept for stored-settings compatibility. Afterglow TV is US-English
  /// only (see FORK.md), so this value is recorded but never changes the
  /// language actually used.
  static String setting = 'en_US';

  /// The language actually in use. This fork ships one language/dialect:
  /// US English, matching its Eastern-Time clock rule.
  static String code = 'en';

  static Locale get locale => const Locale('en', 'US');

  static const supportedLocales = [
    Locale('en', 'US'),
  ];

  /// Whatever the stored setting or the device says, this fork always
  /// resolves to US English. The other dictionaries are still compiled in
  /// (upstream strings, kept for credit and easy re-enable) but are never
  /// selected.
  static Future<void> apply(String newSetting) async {
    setting = newSetting;
    code = 'en';
    await initializeDateFormatting('en_US');
    Intl.defaultLocale = 'en_US';
  }
}

const Map<String, Map<String, String>> _dictionaries = {
  'fr': kFr,
  'es': kEs,
  'it': kIt,
  'el': kEl,
  'de': kDe,
  'pl': kPl,
  'uk': kUk,
  'pt': kPt,
};

/// Texts that name debrid / torrent / usenet / Stremio services
/// (`kFrStreams` etc.): read only when the build isn't an App Store one, so
/// those maps are left out of the iPhone / Apple TV binary.
const Map<String, Map<String, String>> _streamDictionaries = {
  'fr': kFrStreams,
  'es': kEsStreams,
  'it': kItStreams,
  'el': kElStreams,
  'de': kDeStreams,
  'pl': kPlStreams,
  'uk': kUkStreams,
  'pt': kPtStreams,
};

/// Translate [en] into the current language. `{name}` placeholders are filled
/// from [args], e.g. `tr('Version {version}', {'version': v})`.
String tr(String en, [Map<String, Object?> args = const {}]) {
  var s = _dictionaries[L10n.code]?[en] ??
      (kAppStoreBinary ? null : _streamDictionaries[L10n.code]?[en]) ??
      en;
  args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  return s;
}

/// Per-language words and ordinal style for [trSports].
class _SportsLanguage {
  const _SportsLanguage({
    required this.words,
    required this.ordinal,
    required this.overtime,
    required this.shootout,
  });

  final Map<String, String> words;

  /// "7" -> "7e" / "7.º" / "7º".
  final String Function(String n) ordinal;

  /// Word used after an ordinal: "2OT" -> "2e prol.", "2SO" -> "2e TB".
  final String overtime;
  final String shootout;
}

String _frOrdinal(String n) => n == '1' ? '1re' : '${n}e';
String _esOrdinal(String n) => '$n.º';
String _itOrdinal(String n) => '$nº';
// Neuter ("1ο ημίχρονο", "7ο – …"); the status words below are neuter too.
String _elOrdinal(String n) => '$nο';
String _deOrdinal(String n) => '$n.';
String _plOrdinal(String n) => '$n.';
String _ukOrdinal(String n) => '$n-й';
String _ptOrdinal(String n) => '$n.º';

const Map<String, _SportsLanguage> _sportsLanguages = {
  'fr': _SportsLanguage(
    ordinal: _frOrdinal,
    overtime: 'prol.',
    shootout: 'TB',
    words: {
      'Final': 'Fin',
      'Halftime': 'Mi-temps',
      'Half': 'demie',
      'Delayed': 'Retardé',
      'Rain Delay': 'Retard (pluie)',
      'Postponed': 'Reporté',
      'Canceled': 'Annulé',
      'Cancelled': 'Annulé',
      'Suspended': 'Suspendu',
      'Forfeit': 'Forfait',
      'End of': 'Fin',
      'End': 'Fin',
      'Top': 'Haut',
      'Bot': 'Bas',
      'Bottom': 'Bas',
      'Mid': 'Mil.',
      'Middle': 'Mil.',
      'OT': 'Prol.',
      'SO': 'TB',
      'FT': 'Fin',
      'HT': 'Mi-temps',
      'AET': 'Prol.',
      'Pens': 'TAB',
      'Intermission': 'Entracte',
      'Quarter': 'quart',
      'Period': 'période',
      'Inning': 'manche',
      // Golf / racing.
      'Round': 'Ronde',
      'Race': 'Course',
      'Qualifying': 'Qualifications',
      'Complete': 'Terminé',
      'In Progress': 'En cours',
      'Play Complete': 'Ronde terminée',
      'Scheduled': 'Prévu',
      'Lap': 'Tour',
    },
  ),
  'es': _SportsLanguage(
    ordinal: _esOrdinal,
    overtime: 'TE',
    shootout: 'pen.',
    words: {
      'Final': 'Final',
      'Halftime': 'Descanso',
      'Half': 'tiempo',
      'Delayed': 'Retrasado',
      'Rain Delay': 'Retraso (lluvia)',
      'Postponed': 'Aplazado',
      'Canceled': 'Cancelado',
      'Cancelled': 'Cancelado',
      'Suspended': 'Suspendido',
      'Forfeit': 'Abandono',
      'End of': 'Fin',
      'End': 'Fin',
      'Top': 'Alta',
      'Bot': 'Baja',
      'Bottom': 'Baja',
      'Mid': 'Mitad',
      'Middle': 'Mitad',
      'OT': 'TE',
      'SO': 'Pen.',
      'FT': 'Final',
      'HT': 'Descanso',
      'AET': 'Prórr.',
      'Pens': 'Pen.',
      'Intermission': 'Intermedio',
      'Quarter': 'cuarto',
      'Period': 'periodo',
      'Inning': 'entrada',
      // Golf / racing.
      'Round': 'Ronda',
      'Race': 'Carrera',
      'Qualifying': 'Clasificación',
      'Complete': 'Terminado',
      'In Progress': 'En curso',
      'Play Complete': 'Ronda terminada',
      'Scheduled': 'Programado',
      'Lap': 'Vuelta',
    },
  ),
  'pt': _SportsLanguage(
    ordinal: _ptOrdinal,
    overtime: 'prol.',
    shootout: 'pen.',
    words: {
      'Final': 'Final',
      'Halftime': 'Intervalo',
      'Half': 'tempo',
      'Delayed': 'Atrasado',
      'Rain Delay': 'Atraso (chuva)',
      'Postponed': 'Adiado',
      'Canceled': 'Cancelado',
      'Cancelled': 'Cancelado',
      'Suspended': 'Suspenso',
      'Forfeit': 'Desistência',
      'End of': 'Fim',
      'End': 'Fim',
      'Top': 'Topo',
      'Bot': 'Fundo',
      'Bottom': 'Fundo',
      'Mid': 'Meio',
      'Middle': 'Meio',
      'OT': 'Prol.',
      'SO': 'Pen.',
      'FT': 'Final',
      'HT': 'Intervalo',
      'AET': 'Após prol.',
      'Pens': 'Pen.',
      'Intermission': 'Intervalo',
      'Quarter': 'período',
      'Period': 'período',
      'Inning': 'entrada',
      // Golf / racing.
      'Round': 'Ronda',
      'Race': 'Corrida',
      'Qualifying': 'Qualificação',
      'Complete': 'Terminado',
      'In Progress': 'A decorrer',
      'Play Complete': 'Ronda terminada',
      'Scheduled': 'Agendado',
      'Lap': 'Volta',
    },
  ),
  'it': _SportsLanguage(
    ordinal: _itOrdinal,
    overtime: 'suppl.',
    shootout: 'rig.',
    words: {
      'Final': 'Finale',
      'Halftime': 'Intervallo',
      'Half': 'tempo',
      'Delayed': 'Ritardata',
      'Rain Delay': 'Ritardo (pioggia)',
      'Postponed': 'Rinviata',
      'Canceled': 'Annullata',
      'Cancelled': 'Annullata',
      'Suspended': 'Sospesa',
      'Forfeit': 'Forfait',
      'End of': 'Fine',
      'End': 'Fine',
      'Top': 'Alto',
      'Bot': 'Basso',
      'Bottom': 'Basso',
      'Mid': 'Metà',
      'Middle': 'Metà',
      'OT': 'Suppl.',
      'SO': 'Rig.',
      'FT': 'Finale',
      'HT': 'Intervallo',
      'AET': 'd.t.s.',
      'Pens': 'Rig.',
      'Intermission': 'Intervallo',
      'Quarter': 'quarto',
      'Period': 'periodo',
      'Inning': 'inning',
      // Golf / racing.
      'Round': 'Giro',
      'Race': 'Gara',
      'Qualifying': 'Qualifiche',
      'Complete': 'Concluso',
      'In Progress': 'In corso',
      'Play Complete': 'Giro concluso',
      'Scheduled': 'In programma',
      'Lap': 'Giro',
    },
  ),
  'el': _SportsLanguage(
    ordinal: _elOrdinal,
    overtime: 'παρ.',
    shootout: 'πέν.',
    words: {
      'Final': 'Τελικό',
      'Halftime': 'Ημίχρονο',
      'Half': 'ημίχρονο',
      'Delayed': 'Καθυστέρηση',
      'Rain Delay': 'Καθυστέρηση (βροχή)',
      'Postponed': 'Αναβλήθηκε',
      'Canceled': 'Ακυρώθηκε',
      'Cancelled': 'Ακυρώθηκε',
      'Suspended': 'Διακόπηκε',
      'Forfeit': 'Μηδενισμός',
      'End of': 'Τέλος',
      'End': 'Τέλος',
      'Top': 'Πάνω',
      'Bot': 'Κάτω',
      'Bottom': 'Κάτω',
      'Mid': 'Μέση',
      'Middle': 'Μέση',
      'OT': 'Παρ.',
      'SO': 'Πέν.',
      'FT': 'Τελικό',
      'HT': 'Ημίχρονο',
      'AET': 'Παρ.',
      'Pens': 'Πέν.',
      'Intermission': 'Διάλειμμα',
      'Quarter': 'δεκάλεπτο',
      'Period': 'μέρος',
      'Inning': 'inning',
      // Golf / racing.
      'Round': 'Γύρος',
      'Race': 'Αγώνας',
      'Qualifying': 'Κατατακτήριες',
      'Complete': 'Ολοκληρώθηκε',
      'In Progress': 'Σε εξέλιξη',
      'Play Complete': 'Ο γύρος ολοκληρώθηκε',
      'Scheduled': 'Προγραμματισμένο',
      'Lap': 'Γύρος',
    },
  ),
  'de': _SportsLanguage(
    ordinal: _deOrdinal,
    overtime: 'Verl.',
    shootout: 'n. P.',
    words: {
      'Final': 'Endstand',
      'Halftime': 'Halbzeit',
      'Half': 'Halbzeit',
      'Delayed': 'Verzögert',
      'Rain Delay': 'Regenpause',
      'Postponed': 'Verschoben',
      'Canceled': 'Abgesagt',
      'Cancelled': 'Abgesagt',
      'Suspended': 'Unterbrochen',
      'Forfeit': 'Forfait',
      'End of': 'Ende',
      'End': 'Ende',
      'Top': 'Oben',
      'Bot': 'Unten',
      'Bottom': 'Unten',
      'Mid': 'Mitte',
      'Middle': 'Mitte',
      'OT': 'Verl.',
      'SO': 'n. P.',
      'FT': 'Endstand',
      'HT': 'Halbzeit',
      'AET': 'n. V.',
      'Pens': 'Elfm.',
      'Intermission': 'Pause',
      'Quarter': 'Viertel',
      'Period': 'Drittel',
      'Inning': 'Inning',
      // Golf / racing.
      'Round': 'Runde',
      'Race': 'Rennen',
      'Qualifying': 'Qualifying',
      'Complete': 'Beendet',
      'In Progress': 'Läuft',
      'Play Complete': 'Runde beendet',
      'Scheduled': 'Angesetzt',
      'Lap': 'Runde',
    },
  ),
  'pl': _SportsLanguage(
    ordinal: _plOrdinal,
    overtime: 'dogr.',
    shootout: 'karne',
    words: {
      'Final': 'Koniec',
      'Halftime': 'Przerwa',
      'Half': 'połowa',
      'Delayed': 'Opóźniony',
      'Rain Delay': 'Opóźnienie (deszcz)',
      'Postponed': 'Przełożony',
      'Canceled': 'Odwołany',
      'Cancelled': 'Odwołany',
      'Suspended': 'Przerwany',
      'Forfeit': 'Walkower',
      'End of': 'Koniec',
      'End': 'Koniec',
      'Top': 'Góra',
      'Bot': 'Dół',
      'Bottom': 'Dół',
      'Mid': 'Środek',
      'Middle': 'Środek',
      'OT': 'Dogr.',
      'SO': 'Karne',
      'FT': 'Koniec',
      'HT': 'Przerwa',
      'AET': 'po dogr.',
      'Pens': 'Karne',
      'Intermission': 'Przerwa',
      'Quarter': 'kwarta',
      'Period': 'tercja',
      'Inning': 'inning',
      // Golf / racing.
      'Round': 'Runda',
      'Race': 'Wyścig',
      'Qualifying': 'Kwalifikacje',
      'Complete': 'Zakończone',
      'In Progress': 'W trakcie',
      'Play Complete': 'Runda zakończona',
      'Scheduled': 'Zaplanowany',
      'Lap': 'Okrążenie',
    },
  ),
  'uk': _SportsLanguage(
    ordinal: _ukOrdinal,
    overtime: 'ОТ',
    shootout: 'бул.',
    words: {
      'Final': 'Завершено',
      'Halftime': 'Перерва',
      'Half': 'тайм',
      'Delayed': 'Затримано',
      'Rain Delay': 'Затримка (дощ)',
      'Postponed': 'Перенесено',
      'Canceled': 'Скасовано',
      'Cancelled': 'Скасовано',
      'Suspended': 'Призупинено',
      'Forfeit': 'Технічна поразка',
      'End of': 'Кінець',
      'End': 'Кінець',
      'Top': 'Верх',
      'Bot': 'Низ',
      'Bottom': 'Низ',
      'Mid': 'Середина',
      'Middle': 'Середина',
      'OT': 'ОТ',
      'SO': 'Бул.',
      'FT': 'Завершено',
      'HT': 'Перерва',
      'AET': 'Після ОТ',
      'Pens': 'Пен.',
      'Intermission': 'Перерва',
      'Quarter': 'чверть',
      'Period': 'період',
      'Inning': 'іннінг',
      // Golf / racing.
      'Round': 'Раунд',
      'Race': 'Гонка',
      'Qualifying': 'Кваліфікація',
      'Complete': 'Завершено',
      'In Progress': 'Триває',
      'Play Complete': 'Раунд завершено',
      'Scheduled': 'Заплановано',
      'Lap': 'Коло',
    },
  ),
};

/// ESPN's English game statuses and standing lines ("Final/OT", "End of 2nd",
/// "Top 5th", "7th in Pacific Division") in the current language. Pattern
/// based, so an unknown status passes through untouched.
String trSports(String s) {
  // Exact app-defined source statuses, before ESPN's phrase patterns.
  final translated = tr(s);
  if (translated != s) return translated;
  final lang = _sportsLanguages[L10n.code];
  if (lang == null || s.isEmpty) return s;
  // "7th in Pacific Division" -> "7e – Pacific Division" (ties: "T-3rd in").
  var out = s.replaceFirstMapped(RegExp(r'^(T-)?(\d+)(st|nd|rd|th) in (the )?'),
      (m) => '${m[1] ?? ''}${m[2]}th – ');
  // "2OT" / "Final/2OT" -> "2e prol.", "2SO" -> "2e TB".
  out = out.replaceAllMapped(
      RegExp(r'\b(\d)(OT|SO)\b'),
      (m) => '${lang.ordinal(m[1]!)} '
          '${m[2] == 'OT' ? lang.overtime : lang.shootout}');
  out = out.replaceAllMapped(
      RegExp(r'\b(\d+)(st|nd|rd|th)\b'), (m) => lang.ordinal(m[1]!));
  out = out.replaceAllMapped(
      RegExp(r'\b(Rain Delay|End of|In Progress|Play Complete|'
          r'[A-Z][a-z]+|OT|SO|FT|HT|AET)\b'),
      (m) => lang.words[m[0]] ?? m[0]!);
  return out;
}

/// Picks the singular or plural English form by [n] (French treats 0 as
/// singular; Spanish and Italian, like English, only 1), then translates it.
/// `{n}` is filled with [n]. Polish has a third form for 2-4 (also 22-24 ...,
/// not 12-14): a Polish or Ukrainian dictionary may hold it under
/// `"$other#few"`. Ukrainian also says 21, 31, ... (not 11) like 1: its
/// dictionary may hold that form under `"$other#one"`.
String trPlural(int n, String one, String other,
    [Map<String, Object?> args = const {}]) {
  final singular = L10n.code == 'fr' ? n.abs() < 2 : n == 1;
  var key = singular ? one : other;
  final code = L10n.code;
  if (!singular && (code == 'pl' || code == 'uk')) {
    final dictionary = _dictionaries[code];
    final few = '$other#few';
    final oneLike = '$other#one';
    if (_isPolishFew(n) && (dictionary?.containsKey(few) ?? false)) {
      key = few;
    } else if (code == 'uk' &&
        n.abs() % 10 == 1 &&
        n.abs() % 100 != 11 &&
        (dictionary?.containsKey(oneLike) ?? false)) {
      key = oneLike;
    }
  }
  return tr(key, {'n': n, ...args});
}

bool _isPolishFew(int n) {
  final last = n.abs() % 10, last2 = n.abs() % 100;
  return last >= 2 && last <= 4 && (last2 < 12 || last2 > 14);
}
