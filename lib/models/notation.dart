import 'entry.dart';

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
String noteName(int midi, {required bool italian}) =>
    (italian ? _italian : _english)[pitchClass(midi)];

/// Nome + ottava, es. "La4", "Sol#5".
String noteLabel(int midi, {required bool italian}) =>
    '${noteName(midi, italian: italian)}${octaveOf(midi)}';

String _dashes(int len) => '-' * len;

/// Nota con eventuale diteggiatura, es. `La4`, `La4(3)` o — con
/// sostituzione del dito — `La4(3-1)`.
String _noteWithFinger(Entry e, int midi, {required bool italian}) {
  final base = noteLabel(midi, italian: italian);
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
String bassLabel(int code, {required bool italian}) {
  if (code < 0) return '_'; // pausa (dati vecchi)
  final pc = code % 12;
  final type = code ~/ 12;
  switch (type) {
    case 0:
      return noteName((pc + 4) % 12, italian: italian).toLowerCase();
    case 1:
      return noteName(pc, italian: italian);
    case 2:
      return '${noteName(pc, italian: italian)}M';
    case 3:
      return '${noteName(pc, italian: italian)}m';
    case 4:
      return '${noteName(pc, italian: italian)}7';
    default:
      return '${noteName(pc, italian: italian)}d';
  }
}

final _bassCodesByLabel = <String, int>{
  for (final italian in [true, false])
    for (var code = 0; code < 72; code++) bassLabel(code, italian: italian): code,
};

List<int>? parseBassPattern(String text) {
  final codes = <int>[];
  for (final label in text.trim().split(RegExp(r'\s+'))) {
    final code = _bassCodesByLabel[label.replaceAll('♯', '#')];
    if (code == null) return null;
    codes.add(code);
  }
  return codes;
}

String formatEntry(Entry e, {required bool italian}) {
  if (e.isLineBreak) return '↵';
  if (e.isText) return '«${e.label}»';
  if (e.isBass) {
    // Appunto di bassi: solo le etichette del giro (niente durate).
    final labels =
        e.basses.map((c) => bassLabel(c, italian: italian)).toList();
    return labels.length == 1 ? labels.first : '⟨${labels.join(' ')}⟩';
  }
  final tail = _dashes(e.len);
  final inside =
      e.midis.map((m) => _noteWithFinger(e, m, italian: italian)).join(' ');
  if (e.run) return '{$inside}$tail';
  if (e.midis.length == 1 && !e.bracketed) {
    return '${_noteWithFinger(e, e.midis.first, italian: italian)}$tail';
  }
  return '[$inside]$tail';
}

/// Riga completa: voci separate da spazio.
String formatSequence(List<Entry> seq, {required bool italian}) =>
    seq.map((e) => e.isLineBreak ? '\n' : formatEntry(e, italian: italian))
        .join(' ').replaceAll(RegExp(r' *\n *'), '\n');

final _typedNote = RegExp(r'^(do|re|mi|fa|sol|la|si|[a-g])(#?)([0-9])?(?:\(([1-5])(?:-([1-5]))?\))?$', caseSensitive: false);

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
  final fingers = <int, int>{};
  final substitutions = <int, int>{};
  for (final token in tokens) {
    final match = _typedNote.firstMatch(token);
    if (match == null) return null;
    final name = '${match[1]}${match[2]}'.toLowerCase();
    var pc = _english.indexWhere((n) => n.toLowerCase() == name);
    if (pc < 0) pc = _italian.indexWhere((n) => n.toLowerCase() == name);
    if (pc < 0) return null;
    final midi = 12 * (1 + int.parse(match[3] ?? '4')) + pc;
    if (midi < kLowMidi || midi > kHighMidi || (chord && notes.contains(midi))) return null;
    notes.add(midi);
    final finger = int.tryParse(match[4] ?? '');
    final second = int.tryParse(match[5] ?? '');
    if (finger != null) {
      if (fingers.containsKey(midi) && (fingers[midi] != finger || substitutions[midi] != second)) return null;
      fingers[midi] = finger;
      if (second != null) substitutions[midi] = second;
    }
  }
  return Entry(midis: notes, len: length, run: run, bracketed: chord,
      fingers: fingers, fingers2: substitutions);
}
