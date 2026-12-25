import 'entry.dart';

enum VocalLayout { detailed, grouped, pageChords, symbols }

/// Guida visiva facoltativa per il cantato, separata dai bassi del brano.
enum BassGuide { off, pair, fifth, waltz }

/// Range della tastiera: Si3 (B3, MIDI 59) .. Do6 (C6, MIDI 84).
/// Vista fisarmonica: la più grave (B3) è in cima, la più acuta (C6) in fondo.
const int kLowMidi = 59;
const int kHighMidi = 84;

/// Righe per quinte e colonne della bottoniera Stradella dell'app.
const kStradellaFifths = [6, 11, 4, 9, 2, 7, 0, 5, 10, 3, 8, 1];
const kStradellaColumns = ['3ª', 'B', 'M', 'm', '7', 'd'];

/// Massimo numero di trattini di durata.
const int kMaxLen = 8;

const List<String> _italian = [
  'Do', 'Do#', 'Re', 'Re#', 'Mi', 'Fa', 'Fa#', 'Sol', 'Sol#', 'La', 'La#', 'Si'
];
const List<String> _english = [
  'C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'
];

/// Ottava scientific pitch: Do4 = Do centrale (MIDI 60).
int octaveOf(int midi) => (midi ~/ 12) - 1;

int pitchClass(int midi) => midi % 12;

bool isBlackKey(int midi) {
  const black = {1, 3, 6, 8, 10};
  return black.contains(pitchClass(midi));
}

/// Solo il nome della nota (senza ottava).
const _flatItalian = ['Do','Reb','Re','Mib','Mi','Fa','Solb','Sol','Lab','La','Sib','Si'];
const _flatEnglish = ['C','Db','D','Eb','E','F','Gb','G','Ab','A','Bb','B'];

String noteName(int midi, {required bool italian, bool flat = false}) =>
    (flat ? (italian ? _flatItalian : _flatEnglish) : (italian ? _italian : _english))[pitchClass(midi)];

/// Nome + ottava, es. "La4", "Sol#5".
String noteLabel(int midi, {required bool italian, bool flat = false}) =>
    '${noteName(midi, italian: italian, flat: flat)}${octaveOf(midi)}';

String _dashes(int len) => '-' * len;

/// Nota con eventuale diteggiatura, es. `La4`, `La4(3)` o — con
/// sostituzione del dito — `La4(3-1)`.
String _noteWithFinger(Entry e, int i, {required bool italian}) {
  final midi = e.midis[i];
  final base = noteLabel(midi, italian: italian, flat: e.flats.contains(i));
  final f = e.fingerOf(midi);
  if (f == null) return base;
  final f2 = e.finger2Of(midi);
  return f2 == null ? '$base($f)' : '$base($f-$f2)';
}

/// Formatta una voce nel formato di notazione.
///  - singola: `La4(3)--`
///  - accordo (verticale): `[Do4(1) Mi4(3) Sol4(5)]--`
///  - abbellimento (orizzontale): `{Do4 Re4 Mi4}--`
/// Etichetta di un bottone dei bassi (Stradella).
/// Codice = tipo*12 + nota. Contrabbasso: nome della TERZA reale in
/// minuscolo (do); basso: nome (Do); accordi: DoM, Dom, Do7, Dod.
String bassLabel(int code, {required bool italian, bool flat = false}) {
  if (code < 0) return '_'; // pausa (dati vecchi)
  final pc = code % 12;
  final type = code ~/ 12;
  switch (type) {
    case 0:
      return noteName((pc + 4) % 12, italian: italian, flat: flat).toLowerCase();
    case 1:
      return noteName(pc, italian: italian, flat: flat);
    case 2:
      return '${noteName(pc, italian: italian, flat: flat)}M';
    case 3:
      return '${noteName(pc, italian: italian, flat: flat)}m';
    case 4:
      return '${noteName(pc, italian: italian, flat: flat)}7';
    default:
      return '${noteName(pc, italian: italian, flat: flat)}d';
  }
}

final _bassCodesByLabel = <String, int>{
  for (final italian in [true, false])
    for (final flat in [true,false])
      for (var code = 0; code < 72; code++) bassLabel(code, italian: italian, flat: flat): code,
};

String entryBassLabel(Entry entry, int i, {required bool italian}) =>
    bassLabel(entry.basses[i], italian: italian, flat: entry.flats.contains(i));

String formatBassPattern(Entry entry, {required bool italian}) =>
    [for (var i = 0; i < entry.basses.length; i++) entryBassLabel(entry, i, italian: italian)].join(' ');

({List<int> codes, Set<int> flats})? parseBassPattern(String text) {
  final codes = <int>[];
  final flats = <int>{};
  for (final label in text.trim().split(RegExp(r'\s+'))) {
    final spelling = label.replaceAll('♯', '#').replaceAll('♭', 'b');
    final code = _bassCodesByLabel[spelling];
    if (code == null) return null;
    if (spelling != bassLabel(code, italian: true) && spelling != bassLabel(code, italian: false)) {
      flats.add(codes.length);
    }
    codes.add(code);
  }
  return (codes: codes, flats: flats);
}

List<String> bassCompletions(String prefix, {required bool italian}) {
  if (prefix.isEmpty) return const [];
  final query = prefix.replaceAll('♯', '#').replaceAll('♭', 'b');
  for (final exactCase in [true, false]) {
    for (final language in [italian, !italian]) {
      final labels = {for (final flat in [false, true])
          for (var i = 0; i < 72; i++) bassLabel(i, italian: language, flat: flat)}
          .where((s) => exactCase ? s.startsWith(query) :
              s.toLowerCase().startsWith(query.toLowerCase())).toList();
      if (labels.isEmpty) continue;
      int rank(String s) => s == query ? 0 : s.contains('#') && !query.contains('#') ? 2 : 1;
      labels.sort((a, b) {
        final byRoot = rank(a).compareTo(rank(b));
        return byRoot == 0 ? a.length.compareTo(b.length) : byRoot;
      });
      return labels.take(6).toList();
    }
  }
  return const [];
}

String formatEntry(Entry e, {required bool italian}) {
  if (e.isLineBreak) return '↵';
  if (e.isText) return '«${e.label}»';
  if (e.isBass) {
    // Appunto di bassi: solo le etichette del giro (niente durate).
    final pattern = formatBassPattern(e, italian: italian);
    return e.basses.length == 1 ? pattern : '⟨$pattern⟩';
  }
  final tail = _dashes(e.len);
  final inside =
      [for (var i = 0; i < e.midis.length; i++) _noteWithFinger(e, i, italian: italian)].join(' ');
  if (e.run) return '{$inside}$tail';
  if (e.midis.length == 1 && !e.bracketed) {
    return '${_noteWithFinger(e, 0, italian: italian)}$tail';
  }
  return '[$inside]$tail';
}

/// Riga completa: voci separate da spazio.
String formatSequence(List<Entry> seq, {required bool italian}) =>
    seq.map((e) => e.isLineBreak ? '\n' : formatEntry(e, italian: italian))
        .join(' ').replaceAll(RegExp(r' *\n *'), '\n');

final _typedNote = RegExp(r'^(do|re|mi|fa|sol|la|si|[a-g])([#b]?)([0-9])?(?:\(([1-5])(?:-([1-5]))?\))?$', caseSensitive: false);

Entry? parseScoreEntry(String input) {
  var body = input.trim();
  if (body.startsWith('# ') && body.substring(2).trim().isNotEmpty) {
    return Entry.text(body.substring(2).trim());
  }
  final tail = RegExp(r'-+$').firstMatch(body);
  final length = tail?.group(0)?.length ?? 0;
  if (length > kMaxLen) return null;
  if (tail != null) body = body.substring(0, tail.start).trimRight();
  final chord = body.startsWith('[');
  final run = body.startsWith('{');
  if (chord || run) {
    if (!body.endsWith(chord ? ']' : '}')) return null;
    body = body.substring(1, body.length - 1).trim();
  }
  final tokens = body.split(RegExp(r'\s+'));
  if (!chord && !run && tokens.length != 1) return null;
  final notes = <int>[];
  final flats = <int>{};
  final fingers = <int, int>{};
  final substitutions = <int, int>{};
  for (final token in tokens) {
    final match = _typedNote.firstMatch(token.replaceAll('♭', 'b').replaceAll('♯', '#'));
    if (match == null) return null;
    final name = '${match[1]}${match[2]}'.toLowerCase();
    final flat = match[2]?.toLowerCase() == 'b';
    var pc = (flat ? _flatEnglish : _english).indexWhere((n) => n.toLowerCase() == name);
    if (pc < 0) pc = (flat ? _flatItalian : _italian).indexWhere((n) => n.toLowerCase() == name);
    if (pc < 0) return null;
    final midi = 12 * (1 + int.parse(match[3] ?? '4')) + pc;
    if (midi < kLowMidi || midi > kHighMidi || (chord && notes.contains(midi))) return null;
    if (flat) flats.add(notes.length);
    notes.add(midi);
    final finger = int.tryParse(match[4] ?? '');
    final second = int.tryParse(match[5] ?? '');
    if (finger != null) {
      if (fingers.containsKey(midi) && (fingers[midi] != finger || substitutions[midi] != second)) return null;
      fingers[midi] = finger;
      if (second != null) substitutions[midi] = second;
    }
  }
  final flatPitches = {for (final i in flats) notes[i]};
  final entry = Entry(midis: notes, len: length, run: run, bracketed: chord,
      fingers: fingers, fingers2: substitutions);
  entry.flats = run ? flats : {for (var i = 0; i < notes.length; i++) if (flatPitches.contains(notes[i])) i};
  return entry;
}
