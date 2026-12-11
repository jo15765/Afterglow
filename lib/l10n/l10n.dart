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

class L10n {
  L10n._();

  static String setting = 'en_US';

  static String code = 'en';

  static Locale get locale => const Locale('en', 'US');

  static const supportedLocales = [
    Locale('en', 'US'),
  ];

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

String tr(String en, [Map<String, Object?> args = const {}]) {
  var s = _dictionaries[L10n.code]?[en] ??
      (kAppStoreBinary ? null : _streamDictionaries[L10n.code]?[en]) ??
      en;
  args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  return s;
}

class _SportsLanguage {
  const _SportsLanguage({
    required this.words,
    required this.ordinal,
    required this.overtime,
    required this.shootout,
  });

  final Map<String, String> words;

  final String Function(String n) ordinal;

  final String overtime;
  final String shootout;
}

String _frOrdinal(String n) => n == '1' ? '1re' : '${n}e';
String _esOrdinal(String n) => '$n.º';
String _itOrdinal(String n) => '$nº';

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

String trSports(String s) {

  final translated = tr(s);
  if (translated != s) return translated;
  final lang = _sportsLanguages[L10n.code];
  if (lang == null || s.isEmpty) return s;

  var out = s.replaceFirstMapped(RegExp(r'^(T-)?(\d+)(st|nd|rd|th) in (the )?'),
      (m) => '${m[1] ?? ''}${m[2]}th – ');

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
