library;

import 'sports_channel_matcher.dart' show sportsNormalize;

bool hasGreek(String s) {
  for (final r in s.runes) {
    if ((r >= 0x370 && r <= 0x3ff) || (r >= 0x1f00 && r <= 0x1fff)) {
      return true;
    }
  }
  return false;
}

String greekToLatin(String s) {
  final lower = s.toLowerCase();
  final out = StringBuffer();
  var i = 0;
  while (i < lower.length) {
    final two =
        i + 1 < lower.length ? _plain(lower[i]) + _plain(lower[i + 1]) : '';
    final digraph = _digraphs[two];
    if (digraph != null) {
      out.write(digraph);
      i += 2;
      continue;
    }
    out.write(_letters[lower[i]] ?? lower[i]);
    i++;
  }
  return out.toString();
}

String _plain(String ch) => _unaccented[ch] ?? ch;

const _unaccented = {
  'ά': 'α',
  'έ': 'ε',
  'ή': 'η',
  'ί': 'ι',
  'ό': 'ο',
  'ύ': 'υ',
  'ώ': 'ω',
  'ϊ': 'ι',
  'ΐ': 'ι',
  'ϋ': 'υ',
  'ΰ': 'υ',
};

const _digraphs = {
  'ου': 'ou',
  'ει': 'i',
  'οι': 'i',
  'αυ': 'av',
  'ευ': 'ev',
};

const _letters = {
  'α': 'a',
  'ά': 'a',
  'β': 'v',
  'γ': 'g',
  'δ': 'd',
  'ε': 'e',
  'έ': 'e',
  'ζ': 'z',
  'η': 'i',
  'ή': 'i',
  'θ': 'th',
  'ι': 'i',
  'ί': 'i',
  'ϊ': 'i',
  'ΐ': 'i',
  'κ': 'k',
  'λ': 'l',
  'μ': 'm',
  'ν': 'n',
  'ξ': 'x',
  'ο': 'o',
  'ό': 'o',
  'π': 'p',
  'ρ': 'r',
  'σ': 's',
  'ς': 's',
  'τ': 't',
  'υ': 'y',
  'ύ': 'y',
  'ϋ': 'y',
  'ΰ': 'y',
  'φ': 'f',
  'χ': 'ch',
  'ψ': 'ps',
  'ω': 'o',
  'ώ': 'o',
};

class GreekTeamName {
  const GreekTeamName(
      {required this.keys, this.phrases = const [], required this.stems});

  final List<String> keys;

  final List<String> phrases;

  final List<String> stems;
}

const List<GreekTeamName> greekTeamNames = [
  GreekTeamName(
      keys: [' olympiacos ', ' olympiakos '],
      phrases: [' olympiakos ', ' olympiacos '],
      stems: ['Ολυμπιακ', 'ΟΛΥΜΠΙΑΚ']),
  GreekTeamName(
      keys: [' panathinaikos '],
      phrases: [' panathinaikos ', ' pao '],
      stems: ['Παναθηνα', 'ΠΑΝΑΘΗΝΑ', 'ΠΑΟ']),
  GreekTeamName(keys: [' paok '], phrases: [' paok '], stems: ['ΠΑΟΚ']),
  GreekTeamName(keys: [' aek '], phrases: [' aek '], stems: ['ΑΕΚ']),
  GreekTeamName(
      keys: [' aris '], phrases: [' aris '], stems: ['Άρη', 'Αρη', 'ΑΡΗ']),
  GreekTeamName(keys: [' ofi '], phrases: [' ofi '], stems: ['ΟΦΗ']),
  GreekTeamName(
      keys: [' asteras '],
      phrases: [' asteras '],
      stems: ['Αστέρα', 'Αστερα', 'ΑΣΤΕΡΑ']),
  GreekTeamName(
      keys: [' atromitos '],
      phrases: [' atromitos '],
      stems: ['Ατρόμητ', 'Ατρομητ', 'ΑΤΡΟΜΗΤ']),
  GreekTeamName(
      keys: [' levadiakos ', ' levadeiakos '],
      phrases: [' levadiakos '],
      stems: ['Λεβαδειακ', 'ΛΕΒΑΔΕΙΑΚ']),
  GreekTeamName(
      keys: [' volos '], phrases: [' volos '], stems: ['Βόλο', 'Βολο', 'ΒΟΛΟ']),
  GreekTeamName(
      keys: [' kifisia ', ' kifissia ', ' kifisias '],
      phrases: [' kifisia ', ' kifisias '],
      stems: ['Κηφισι', 'ΚΗΦΙΣΙ']),
  GreekTeamName(
      keys: [' panserraikos '],
      phrases: [' panserraikos '],
      stems: ['Πανσερρα', 'ΠΑΝΣΕΡΡΑ']),
  GreekTeamName(
      keys: [' panetolikos ', ' panaitolikos '],
      phrases: [' panaitolikos ', ' panetolikos '],
      stems: ['Παναιτωλικ', 'ΠΑΝΑΙΤΩΛΙΚ']),
  GreekTeamName(
      keys: [' ael ', ' larisa ', ' larissa '],
      phrases: [' ael ', ' larisa '],
      stems: ['ΑΕΛ', 'Λάρισ', 'Λαρισ', 'ΛΑΡΙΣ']),
  GreekTeamName(
      keys: [' iraklis '], phrases: [' iraklis '], stems: ['Ηρακλ', 'ΗΡΑΚΛ']),
  GreekTeamName(
      keys: [' peristeri '],
      phrases: [' peristeri '],
      stems: ['Περιστέρ', 'Περιστερ', 'ΠΕΡΙΣΤΕΡ']),
  GreekTeamName(
      keys: [' promitheas ', ' promethean '],
      phrases: [' promitheas '],
      stems: ['Προμηθ', 'ΠΡΟΜΗΘ']),
  GreekTeamName(
      keys: [' panionios '],
      phrases: [' panionios '],
      stems: ['Πανιών', 'Πανιων', 'ΠΑΝΙΩΝ']),
  GreekTeamName(
      keys: [' kolossos '],
      phrases: [' kolossos '],
      stems: ['Κολοσσ', 'ΚΟΛΟΣΣ']),
  GreekTeamName(
      keys: [' mykonos '],
      phrases: [' mykonos '],
      stems: ['Μύκον', 'Μυκον', 'ΜΥΚΟΝ']),
  GreekTeamName(
      keys: [' karditsa '],
      phrases: [' karditsa '],
      stems: ['Καρδίτσ', 'Καρδιτσ', 'ΚΑΡΔΙΤΣ']),
  GreekTeamName(
      keys: [' maroussi ', ' marousi '],
      phrases: [' marousi '],
      stems: ['Μαρούσ', 'Μαρουσ', 'ΜΑΡΟΥΣ']),
  GreekTeamName(
      keys: [' lavrio ', ' lavrion '],
      phrases: [' lavrio '],
      stems: ['Λαύρι', 'Λαυρι', 'ΛΑΥΡΙ']),
];

const List<GreekTeamName> greekForeignTeamNames = [
  GreekTeamName(
      keys: [' hapoel '],
      phrases: [' chapoel '],
      stems: ['Χάποελ', 'Χαποελ', 'ΧΑΠΟΕΛ']),
  GreekTeamName(
      keys: [' maccabi '],
      phrases: [' makampi '],
      stems: ['Μακάμπι', 'Μακαμπι', 'ΜΑΚΑΜΠΙ']),
  GreekTeamName(
      keys: [' virtus '],
      phrases: [' virtous '],
      stems: ['Βίρτους', 'Βιρτους', 'ΒΙΡΤΟΥΣ']),
  GreekTeamName(
      keys: [' efes '], phrases: [' efes '], stems: ['Εφές', 'Εφες', 'ΕΦΕΣ']),
  GreekTeamName(
      keys: [' besiktas '],
      phrases: [' mpesiktas '],
      stems: ['Μπεσίκτα', 'Μπεσικτα', 'ΜΠΕΣΙΚΤΑ']),
  GreekTeamName(
      keys: [' real madrid '],
      phrases: [' real madritis '],
      stems: ['Ρεάλ', 'Ρεαλ', 'ΡΕΑΛ']),
  GreekTeamName(
      keys: [' baskonia '],
      phrases: [' mpaskonia '],
      stems: ['Μπασκόνια', 'Μπασκονια', 'ΜΠΑΣΚΟΝΙΑ']),
  GreekTeamName(
      keys: [' dubai '],
      phrases: [' ntoumpai '],
      stems: ['Ντουμπάι', 'Ντουμπαι', 'ΝΤΟΥΜΠΑΙ']),
  GreekTeamName(
      keys: [' bayern '],
      phrases: [' mpagern '],
      stems: ['Μπάγερν', 'Μπαγερν', 'ΜΠΑΓΕΡΝ']),
  GreekTeamName(
      keys: [' barcelona '],
      phrases: [' mpartselona '],
      stems: ['Μπαρτσελόν', 'Μπαρτσελον', 'ΜΠΑΡΤΣΕΛΟΝ']),
  GreekTeamName(
      keys: [' fenerbahce '],
      phrases: [' fenermpachtse '],
      stems: ['Φενέρμπαχτσ', 'Φενερμπαχτσ', 'ΦΕΝΕΡΜΠΑΧΤΣ']),
  GreekTeamName(
      keys: [' olimpia milano ', ' armani '],
      phrases: [' armani '],
      stems: ['Αρμάνι', 'Αρμανι', 'ΑΡΜΑΝΙ']),
  GreekTeamName(
      keys: [' partizan '],
      phrases: [' partizan '],
      stems: ['Παρτίζαν', 'Παρτιζαν', 'ΠΑΡΤΙΖΑΝ']),
  GreekTeamName(
      keys: [' crvena zvezda ', ' red star '],
      phrases: [' erythros asteras '],
      stems: ['Ερυθρ', 'ΕΡΥΘΡ']),
  GreekTeamName(
      keys: [' zalgiris '],
      phrases: [' zalgkiris '],
      stems: ['Ζάλγκιρ', 'Ζαλγκιρ', 'ΖΑΛΓΚΙΡ']),
  GreekTeamName(keys: [
    ' valencia '
  ], phrases: [
    ' valenthia ',
    ' valensia '
  ], stems: [
    'Βαλένθι',
    'Βαλενθι',
    'ΒΑΛΕΝΘΙ',
    'Βαλένσι',
    'Βαλενσι',
    'ΒΑΛΕΝΣΙ'
  ]),
  GreekTeamName(
      keys: [' asvel ', ' villeurbanne '],
      phrases: [' vilermpan ', ' asvel '],
      stems: ['Βιλερμπ', 'ΒΙΛΕΡΜΠ', 'Άσβελ', 'Ασβελ', 'ΑΣΒΕΛ']),
  GreekTeamName(keys: [' paris '], phrases: [' pari '], stems: ['Παρί']),
  GreekTeamName(
      keys: [' monaco '],
      phrases: [' monako '],
      stems: ['Μονακό', 'Μονακο', 'ΜΟΝΑΚΟ']),
];

const List<(List<String>, List<String>)> greekBroadcastNames = [
  ([' arsenal '], ['Άρσεναλ']),
  ([' aston villa '], ['Άστον Βίλα']),
  ([' everton '], ['Έβερτον']),
  ([' ipswich '], ['Ίπσουιτς']),
  ([' liverpool '], ['Λίβερπουλ']),
  (
    [' manchester united ', ' man united ', ' man utd '],
    ['Μάντσεστερ Γιουνάιτεντ', 'Μάντσεστερ Γ.']
  ),
  ([' manchester city ', ' man city '], ['Μάντσεστερ Σίτι']),
  ([' west ham '], ['Γουέστ Χαμ']),
  ([' wolverhampton ', ' wolves '], ['Γουλβς']),
  ([' watford '], ['Γουότφορντ']),
  ([' crystal palace '], ['Κρίσταλ Πάλας']),
  ([' coventry '], ['Κόβεντρι']),
  ([' leeds '], ['Λιντς']),
  ([' luton '], ['Λούτον']),
  ([' middlesbrough '], ['Μίντλεσμπρο']),
  ([' burnley '], ['Μπέρνλι']),
  ([' brighton '], ['Μπράιτον']),
  ([' brentford '], ['Μπρέντφορντ']),
  ([' bolton '], ['Μπόλτον']),
  ([' bournemouth '], ['Μπόρνμουθ']),
  ([' newcastle '], ['Νιούκαστλ']),
  ([' norwich '], ['Νόριτς']),
  ([' nottingham forest ', ' nott m forest '], ['Νότιγχαμ Φόρεστ']),
  ([' portsmouth '], ['Πόρτσμουθ']),
  ([' sunderland '], ['Σάντερλαντ']),
  (
    [' sheffield united ', ' sheffield utd '],
    ['Σέφιλντ Γιουνάιτεντ', 'Σέφιλντ Γ.']
  ),
  ([' charlton '], ['Τσάρλτον']),
  ([' chelsea '], ['Τσέλσι']),
  ([' tottenham '], ['Τότεναμ']),
  ([' fulham '], ['Φούλαμ']),
  ([' hull '], ['Χαλ']),
  ([' alaves '], ['Αλαβές']),
  ([' atletico madrid ', ' atletico de madrid '], ['Ατλέτικο Μαδρίτης']),
  ([' villarreal '], ['Βιγιαρεάλ']),
  ([' elche '], ['Έλτσε']),
  ([' espanyol '], ['Εσπανιόλ']),
  ([' celta '], ['Θέλτα']),
  ([' levante '], ['Λεβάντε']),
  ([' malaga '], ['Μάλαγα']),
  ([' betis '], ['Μπέτις']),
  ([' athletic club ', ' athletic bilbao '], ['Μπιλμπάο']),
  ([' burgos '], ['Μπούργκος', 'Μπούργος']),
  ([' deportivo '], ['Ντεπορτίβο']),
  ([' zaragoza '], ['Σαραγόσα']),
  ([' getafe '], ['Χετάφε']),
  ([' rayo vallecano '], ['Ράγιο Βαγιεκάνο']),
  ([' tenerife '], ['Τενερίφη']),
  ([' badalona ', ' joventut '], ['Μπανταλόνα']),
  ([' internazionale ', ' inter milan '], ['Ίντερ']),
  ([' ac milan '], ['Μίλαν']),
  ([' juventus '], ['Γιουβέντους']),
  ([' atalanta '], ['Αταλάντα']),
  ([' venezia '], ['Βενέτσια']),
  ([' verona '], ['Ελλάς Βερόνα']),
  ([' cagliari '], ['Κάλιαρι']),
  ([' cremonese '], ['Κρεμονέζε']),
  ([' como '], ['Κόμο']),
  ([' lazio '], ['Λάτσιο']),
  ([' lecce '], ['Λέτσε']),
  ([' monza '], ['Μόντσα']),
  ([' napoli '], ['Νάπολι']),
  ([' bologna '], ['Μπολόνια']),
  ([' udinese '], ['Ουντινέζε']),
  ([' parma '], ['Πάρμα']),
  ([' pisa '], ['Πίζα']),
  ([' roma '], ['Ρόμα']),
  ([' sassuolo '], ['Σασουόλο']),
  ([' genoa '], ['Τζένοα']),
  ([' torino '], ['Τορίνο']),
  ([' fiorentina '], ['Φιορεντίνα']),
  ([' frosinone '], ['Φροζινόνε']),
  ([' sudtirol '], ['Σουντιρόλ']),
  ([' trento '], ['Τρέντο']),
  ([' tortona ', ' dertona '], ['Ντερτόνα']),
  ([' varese '], ['Βαρέζε']),
  ([' eintracht frankfurt '], ['Άιντραχτ Φρανκφούρτης']),
  ([' augsburg '], ['Άουγκσμπουργκ']),
  ([' elversberg '], ['Έλβερσμπεργκ']),
  ([' osnabruck '], ['Όσναμπρικ']),
  ([' hamburg ', ' hamburger '], ['Αμβούργο']),
  ([' hannover '], ['Ανόβερο']),
  ([' bielefeld '], ['Αρμίνια Μπίλεφελντ']),
  ([' werder bremen '], ['Βέρντερ Βρέμης']),
  ([' wolfsburg '], ['Βόλφσμπουργκ']),
  ([' monchengladbach ', ' gladbach '], ['Γκλάντμπαχ']),
  ([' st pauli '], ['Ζανκτ Πάουλι']),
  ([' karlsruhe ', ' karlsruher '], ['Καρλσρούη']),
  ([' kaiserslautern '], ['Καϊζερσλάουτερν']),
  ([' koln ', ' cologne '], ['Κολωνία']),
  ([' leverkusen '], ['Λεβερκούζεν']),
  ([' leipzig '], ['Λειψία']),
  ([' mainz '], ['Μάιντς']),
  ([' magdeburg '], ['Μαγδεβούργο', 'Μαγδεμβούργο']),
  ([' bochum '], ['Μπόχουμ']),
  ([' darmstadt '], ['Ντάρμσταντ']),
  ([' dynamo dresden '], ['Ντινάμο Δρέσδης', 'Ντιναμό Δρέσδης']),
  ([' dortmund '], ['Ντόρτμουντ']),
  ([' nurnberg ', ' nuremberg '], ['Νυρεμβέργη']),
  ([' union berlin '], ['Ουνιόν Βερολίνου']),
  ([' paderborn '], ['Πάντερμπορν']),
  ([' schalke '], ['Σάλκε']),
  ([' stuttgart '], ['Στουτγκάρδη']),
  ([' dusseldorf '], ['Φορτούνα Ντίσελντορφ']),
  ([' freiburg '], ['Φράιμπουργκ']),
  ([' hertha '], ['Χέρτα Βερολίνου']),
  ([' hoffenheim '], ['Χόφενχαϊμ']),
  ([' ulm '], ['Ουλμ']),
  ([' rostock '], ['Ροστόκ']),
  ([' lens '], ['Λανς']),
  ([' le mans '], ['Λε Μαν']),
  ([' lille '], ['Λιλ']),
  ([' lyon '], ['Λιόν']),
  ([' marseille '], ['Μαρσέιγ']),
  ([' rennes '], ['Ρεν']),
  ([' ajax '], ['Άγιαξ']),
  ([' alkmaar '], ['Άλκμααρ']),
  ([' psv '], ['Αϊντχόφεν']),
  ([' groningen '], ['Γκρόνινγκεν', 'Χρόνινγκεν']),
  ([' excelsior '], ['Εξέλσιορ']),
  ([' nijmegen ', ' nec '], ['Ναϊμέγκεν']),
  ([' den haag ', ' ado '], ['Ντεν Χάαγκ', 'Ντεν Χάαχ']),
  ([' utrecht '], ['Ουτρέχτη']),
  ([' telstar '], ['Τέλσταρ']),
  ([' twente '], ['Τβέντε']),
  ([' feyenoord '], ['Φέγενορντ']),
  ([' heerenveen '], ['Χέρενφεν']),
  ([' cambuur '], ['Καμπούρ']),
  ([' alverca '], ['Αλβέρκα']),
  ([' guimaraes '], ['Βιτόρια Γκιμαράες']),
  ([' gil vicente '], ['Ζιλ Βισέντε']),
  ([' casa pia '], ['Κάζα Πία']),
  ([' maritimo '], ['Μαρίτιμο']),
  ([' benfica '], ['Μπενφίκα']),
  ([' braga '], ['Μπράγκα']),
  ([' porto '], ['Πόρτο']),
  ([' santa clara '], ['Σάντα Κλάρα']),
  (
    [' sporting cp ', ' sporting lisbon ', ' sporting clube '],
    ['Σπόρτινγκ Λισαβόνας']
  ),
  ([' famalicao '], ['Φαμαλικάο']),
  ([' aberdeen '], ['Αμπερντίν']),
  ([' kilmarnock '], ['Κιλμάρνοκ']),
  ([' dundee '], ['Νταντί']),
  ([' rangers '], ['Ρέιντζερς']),
  ([' celtic '], ['Σέλτικ']),
  ([' hearts ', ' heart of midlothian '], ['Χαρτς']),
  ([' bodo glimt '], ['Μπόντο Γκλιμτ']),
  ([' brugge '], ['Κλαμπ Μπριζ']),
  ([' kairat '], ['Καϊράτ Αλμάτι']),
  ([' copenhagen ', ' kobenhavn '], ['Κοπεγχάγη']),
  ([' lech poznan '], ['Λεχ Πόζναν']),
  ([' sabah '], ['Σαμπάχ']),
  ([' shakhtar '], ['Σαχτάρ Ντόνετσκ']),
  ([' slavia '], ['Σλάβια Πράγας']),
  ([' sparta prague ', ' sparta praha '], ['Σπάρτα Πράγας']),
  ([' slovan '], ['Σλόβαν Μπρατισλάβας']),
  ([' sturm graz '], ['Στουρμ Γκρατς']),
  ([' dinamo zagreb '], ['Ντινάμο Ζάγκρεμπ']),
  ([' galatasaray '], ['Γαλατασαράι']),
  ([' viking '], ['Βίκινγκ']),
  ([' riga '], ['Ρίγα']),
  ([' pafos '], ['Πάφος']),
  ([' apoel '], ['ΑΠΟΕΛ']),
  ([' omonia '], ['Ομόνοια']),
  ([' anorthosis '], ['Ανόρθωση']),
  ([' boca juniors '], ['Μπόκα Τζούνιορς']),
  ([' tofas '], ['Τόφας']),
  ([' manresa '], ['Μανρέσα']),
  ([' cedevita '], ['Τσεντεβίτα Ολιμπία', 'Τσεντεβίτα Ολίμπια']),
  ([' buducnost '], ['Μπουντούτσνοστ']),
  ([' rytas '], ['Ρίτας Βίλνιους']),
  ([' neptunas '], ['Νεπτούνας']),
  ([' lietkabelis '], ['Λιετκαμπέλις']),
  ([' bahcesehir '], ['Μπαχτσεσεχίρ']),
  ([' bosna '], ['Μπόσνα']),
  ([' antwerp '], ['Άντβερπ Τζάιαντς']),
  ([' petkim '], ['Πετκίμ']),
  ([' london lions '], ['Λόντον Λάιονς']),
  ([' warriors '], ['Γκόλντεν Στέιτ Ουόριορς']),
  ([' lakers '], ['Λος Άντζελες Λέικερς']),
  ([' miami heat '], ['Μαϊάμι Χιτ']),
  ([' timberwolves '], ['Μινεσότα Τίμπεργουλβς']),
  ([' knicks '], ['Νιου Γιορκ Νικς']),
  ([' 76ers '], ['Φιλαδέλφεια 76ερς']),
  ([' pistons '], ['Ντιτρόιτ Πίστονς']),
  ([' celtics '], ['Μπόστον Σέλτικς']),
  ([' spurs '], ['Σαν Αντόνιο Σπερς']),
  ([' thunder '], ['Οκλαχόμα Σίτι Θάντερ']),
  ([' cavaliers '], ['Κλίβελαντ Καβαλίερς']),
  ([' atlanta dream '], ['Ατλάντα Ντριμ']),
  ([' valkyries '], ['Γκόλντεν Στέιτ Βάλκιραϊς']),
  ([' packers '], ['Γκριν Μπέι Πάκερς']),
  ([' cowboys '], ['Ντάλας Κάουμποϊς']),
  ([' 49ers '], ['Σαν Φρανσίσκο 49ερς']),
  ([' commanders '], ['Ουάσινγκτον Κομάντερς']),
  ([' bears '], ['Σικάγο Μπέαρς']),
  ([' patriots '], ['Νιου Ίνγκλαντ Πάτριοτς']),
  ([' ravens '], ['Μπάλτιμορ Ρέιβενς']),
  ([' chargers '], ['Λος Άντζελες Τσάρτζερς']),
];

final List<GreekTeamName> _broadcastTeams = [
  for (final (keys, greek) in greekBroadcastNames)
    GreekTeamName(
      keys: keys,
      phrases: [for (final g in greek) sportsNormalize(g)],
      stems: {for (final g in greek) _stemOf(g)}.toList(),
    ),
];

String _stemOf(String greek) {
  final words = greek
      .split(' ')
      .map((w) => w.replaceAll('.', ''))
      .where((w) => w.length >= 4)
      .toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  return words.isEmpty ? greek : words.first;
}

final List<GreekTeamName> _allTeams = [
  ...greekTeamNames,
  ...greekForeignTeamNames,
  ..._broadcastTeams,
];

GreekTeamName? greekTeamFor(String normalizedName) {
  for (final t in _allTeams) {
    if (t.keys.any(normalizedName.contains)) return t;
  }
  return null;
}
