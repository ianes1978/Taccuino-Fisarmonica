import '../models/entry.dart';
import '../models/notation.dart';
import 'theory.dart';

/// Un giro inserisce blocchi nuovi. Un'armonizzazione ha una voce per
/// ciascun blocco di partenza e conserva la posizione di tutti gli appunti.
class Arrangement {
  final int start;
  final bool insert;
  final List<Entry> melody;
  final List<Entry> bass;

  Arrangement(
      {required this.start,
      required this.insert,
      required this.melody,
      required this.bass});
}

bool _flatRoot(Chord chord) => chord.symbol.startsWith(RegExp(r'^[A-G]b'));

/// La grafia delle alterazioni dipende dal grado, ad esempio Bb in C7
/// e F# in D. Per le enarmonie si usano le grafie disponibili in Taccuino.
bool _flatNote(Chord chord, int midi) {
  if (!isBlackKey(midi)) return false;
  final interval = (midi - chord.root) % 12;
  if (interval == 0) return _flatRoot(chord);
  final degree = switch (interval) {
    2 => 1,
    3 || 4 => 2,
    5 => 3,
    6 || 7 || 8 => 4,
    9 when chord.intervals.contains(6) => 6,
    9 => 5,
    _ => 6,
  };
  const letters = 'CDEFGAB';
  final letter = letters[(letters.indexOf(chord.symbol[0]) + degree) % 7];
  return noteName(midi, italian: false, flat: true).startsWith(letter);
}

Entry voicedEntry(Chord chord, List<int> notes, {Entry? melody}) {
  final entry =
      Entry(midis: List.of(notes), len: melody?.len ?? 0, bracketed: true);
  for (var i = 0; i < notes.length; i++) {
    final held = melody != null && i == notes.length - 1;
    if (held ? melody.flats.contains(0) : _flatNote(chord, notes[i])) {
      entry.flats.add(i);
    }
  }
  final top = notes.last;
  final finger = melody?.fingers[top] ?? 5;
  final replacement = melody?.fingers2[top];
  final suggested = fingersFor(notes.length);
  // Una diteggiatura già scritta ha la precedenza, anche in caso di
  // sostituzione. Evita di assegnare due volte lo stesso dito.
  final limit =
      replacement != null && replacement < finger ? replacement : finger;
  if (limit >= notes.length) {
    for (var i = 0; i < notes.length - 1; i++) {
      entry.fingers[notes[i]] =
          suggested[i].clamp(1, limit - (notes.length - 1 - i));
    }
  }
  entry.fingers[top] = finger;
  if (replacement != null) entry.fingers2[top] = replacement;
  return entry;
}

/// Solo una posizione chiusa completa con la nota originale al canto.
/// Le note di passaggio, i gruppi esistenti e gli abbellimenti restano liberi.
Entry? harmonizedNote(Entry original, Chord chord) {
  if (original.run || original.midis.length != 1) return null;
  final voicing = candidates(chord)
      .where((v) => v.last == original.midis.single)
      .firstOrNull;
  return voicing == null ? null : voicedEntry(chord, voicing, melody: original);
}

/// Adattamento Stradella da Chord Flow. Per sospesi e aumentati la terza
/// o la quinta del bottone maggiore sarebbe in conflitto: solo fondamentale.
Entry bassSuggestion(Chord chord, int start, {int span = 1}) {
  final type = switch (chord.intervals) {
    [0, 4, 7, 10] => 4,
    [0, 4, 7, ...] => 2,
    [0, 3, 7, ...] => 3,
    [0, 3, 6, ...] => 5,
    _ => null,
  };
  final entry = Entry.bass([
    12 + (chord.bass ?? chord.root),
    if (type != null) type * 12 + chord.root
  ], anchorStart: start, anchorSpan: span);
  if (chord.bass == null ? _flatRoot(chord) : chord.symbol.endsWith('b')) {
    entry.flats.add(0);
  }
  if (_flatRoot(chord) && type != null) entry.flats.add(1);
  return entry;
}

typedef BassHint = ({Entry pattern, bool written});

// Stessa identità nel PDF e nell'editor. I giri condivisi fra più voci
// sono singole annotazioni e non vanno fusi con altre dello stesso tipo.
String vocalPositionKey(Entry entry, BassHint? hint) {
  final right =
      '${entry.harmony} ${entry.midis} ${entry.midis.map(entry.fingerOf)}';
  if (hint == null) return right;
  final pattern = hint.pattern;
  final anchor = pattern.anchorSpan > 1 ? pattern.anchorStart : '';
  return '$right ${hint.written} $anchor ${formatBassPattern(pattern, italian: false)}';
}

/// Le annotazioni della mano sinistra prevalgono su ogni accompagnamento
/// suggerito. La guida non inserisce né modifica voci nella sequenza.
BassHint? vocalBassHint(
    Entry entry, int index, List<Entry> groups, BassGuide guide) {
  if (guide == BassGuide.off || entry.lyric == null || entry.harmony == null) {
    return null;
  }
  for (final group in groups) {
    if (group.anchorStart <= index && index < group.anchorEnd && group.isBass) {
      return (pattern: group, written: true);
    }
  }
  final chord = parseChord(entry.harmony!);
  if (chord == null) return null;
  final pattern = bassSuggestion(chord, index);
  if (pattern.basses.length == 2) {
    final button = pattern.basses.last;
    if (guide == BassGuide.fifth) {
      final fifth = (chord.root + 7) % 12;
      // Se il basso indicato dopo la barra è la quinta, alterna con la tonica.
      final alternate = chord.bass == fifth ? chord.root : fifth;
      if (_flatNote(chord, alternate)) pattern.flats.add(2);
      pattern.basses.add(12 + alternate);
    }
    if (guide == BassGuide.fifth || guide == BassGuide.waltz) {
      if (pattern.flats.contains(1)) pattern.flats.add(pattern.basses.length);
      pattern.basses.add(button);
    }
  }
  return (pattern: pattern, written: false);
}

/// Confronta le dita reali, anche quando si passa da una triade a una settima.
Map<int, bool> stationaryFingers(Entry previous, Entry current) {
  if (!previous.isChord || !current.isChord) return const {};
  return {
    for (final note in current.fingers.entries)
      note.key: (previous.fingers2[note.key] ?? previous.fingers[note.key]) ==
          note.value,
  };
}

List<Chord> chordsForNote(int midi) {
  final choices = <Chord>[];
  for (final suffix in ['', 'm', '7']) {
    for (var root = 0; root < 12; root++) {
      final chord = parseChord(
          '${noteName(root, italian: false, flat: root != 6)}$suffix')!;
      if (chord.pitchClasses.contains(midi % 12)) choices.add(chord);
    }
  }
  choices.sort((a, b) {
    int rank(Chord chord) =>
        (candidates(chord).any((v) => v.last == midi) ? 0 : 4) +
        (chord.intervals.length == 4 ? 2 : 0);
    return rank(a).compareTo(rank(b));
  });
  return choices;
}
