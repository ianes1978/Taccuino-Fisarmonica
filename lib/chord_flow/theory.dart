// Adattato da ianes1978/Chord-Flow v1.2.2 (02f4680), lib/music/theory.dart.
// Manuale destro del Taccuino, con vincoli per i rivolti scelti a mano.
import '../models/notation.dart';

/// Modello di un accordo riconosciuto dal parser.
///
/// Lavoriamo sempre con i numeri MIDI (Do centrale C4 = 60); la *pitch class*
/// di una nota è `midi % 12`.
class Chord {
  /// Pitch class della fondamentale (0..11, dove 0 = C).
  final int root;

  /// Intervalli in semitoni dalla fondamentale (es. triade maggiore `[0,4,7]`).
  final List<int> intervals;

  /// Sigla originale così come scritta dall'utente (es. `Bm`, `Dmaj7`).
  final String symbol;
  final int? bass;

  const Chord({
    required this.root,
    required this.intervals,
    required this.symbol,
    this.bass,
  });

  /// Pitch class di tutte le note dell'accordo (fondamentale + intervalli).
  List<int> get pitchClasses =>
      intervals.map((i) => (root + i) % 12).toList(growable: false);
}

/// Lettera della nota → pitch class.
const Map<String, int> letterToPc = {
  'C': 0,
  'D': 2,
  'E': 4,
  'F': 5,
  'G': 7,
  'A': 9,
  'B': 11,
};

/// Qualità accordo → intervalli (semitoni dalla fondamentale).
///
/// Le chiavi sono normalizzate dal parser. Più varianti possono
/// puntare allo stesso set di intervalli.
const Map<String, List<int>> qualityToIntervals = {
  // Triadi
  '': [0, 4, 7],
  'maj': [0, 4, 7],
  'm': [0, 3, 7],
  'min': [0, 3, 7],
  '-': [0, 3, 7],
  'dim': [0, 3, 6],
  '°': [0, 3, 6],
  'o': [0, 3, 6],
  'aug': [0, 4, 8],
  '+': [0, 4, 8],
  // Settime
  '7': [0, 4, 7, 10],
  'maj7': [0, 4, 7, 11],
  'm7': [0, 3, 7, 10],
  'min7': [0, 3, 7, 10],
  'm7b5': [0, 3, 6, 10],
  'ø': [0, 3, 6, 10],
  'dim7': [0, 3, 6, 9],
  '°7': [0, 3, 6, 9],
  // Seste
  '6': [0, 4, 7, 9],
  'm6': [0, 3, 7, 9],
  // Sospese
  'sus4': [0, 5, 7],
  'sus': [0, 5, 7],
  'sus2': [0, 2, 7],
};

/// Nomi dei rivolti, indicizzati per posizione della fondamentale nel voicing.
const List<String> invNames = [
  'fondamentale',
  '1º rivolto',
  '2º rivolto',
  '3º rivolto',
];

final _root =
    RegExp(r'^(sol|do|re|mi|fa|la|si|[a-g])([#b]?)(.*)$', caseSensitive: false);
const _solfege = {
  'do': 'C',
  're': 'D',
  'mi': 'E',
  'fa': 'F',
  'sol': 'G',
  'la': 'A',
  'si': 'B'
};

Chord? parseChord(String raw) {
  final parts = raw.trim().replaceAll('♯', '#').replaceAll('♭', 'b').split('/');
  if (parts.length > 2) return null;
  final match = _root.firstMatch(parts.first);
  if (match == null) return null;
  final bass = parts.length == 2 ? parseChord(parts.last) : null;
  if (parts.length == 2 &&
      (bass == null || _root.firstMatch(parts.last.trim())![3]!.isNotEmpty)) {
    return null;
  }
  final name = match[1]!;
  final letter = _solfege[name.toLowerCase()] ?? name.toUpperCase();
  final accidental = match[2]!;
  final offset = accidental == '#'
      ? 1
      : accidental.isEmpty
          ? 0
          : -1;
  final quality = switch (match[3]!) {
    'M' => '',
    'M7' || '7M' => 'maj7',
    'd' => 'dim',
    'ø' => 'm7b5',
    '°' => 'dim',
    '°7' => 'dim7',
    final other => other.toLowerCase(),
  };
  final intervals = qualityToIntervals[quality];
  if (intervals == null) return null;
  final suffix = bass == null ? '' : '/${bass.symbol}';
  return Chord(
      root: (letterToPc[letter]! + offset) % 12,
      intervals: intervals,
      symbol: '$letter$accidental$quality$suffix',
      bass: bass?.root);
}

/// Genera tutti i rivolti in posizione chiusa di [c], su più ottave.
///
/// Il basso deve essere una nota dell'accordo; le altre note salgono in
/// posizione chiusa restando entro l'ottava (span ≤ 12) e sotto [kHighMidi].
List<List<int>> candidates(Chord c) {
  final pcs = c.pitchClasses;
  final result = <List<int>>[];

  for (int bottom = kLowMidi; bottom <= kHighMidi; bottom++) {
    final bpc = bottom % 12;
    if (!pcs.contains(bpc)) continue;

    // Le altre note, ordinate per distanza ascendente dal basso.
    final altre = pcs.where((p) => p != bpc).toList()
      ..sort((a, b) => ((a - bpc + 12) % 12).compareTo((b - bpc + 12) % 12));

    final notes = <int>[bottom];
    int prev = bottom;
    for (final p in altre) {
      int cand = prev + 1;
      while (cand % 12 != p) {
        cand++;
      }
      notes.add(cand);
      prev = cand;
    }

    final span = notes.last - notes.first;
    if (span > 12) continue; // resta entro l'ottava (posizione chiusa)
    if (notes.last > kHighMidi) continue;

    result.add(notes);
  }

  return result;
}

// ---------------------------------------------------------------------------
// Funzioni di costo
// ---------------------------------------------------------------------------

/// Centroide (media dei MIDI) di un voicing.
double centroid(List<int> v) {
  if (v.isEmpty) return 0;
  var sum = 0;
  for (final n in v) {
    sum += n;
  }
  return sum / v.length;
}

double pen(List<int> v) =>
    (centroid(v) - (kLowMidi + kHighMidi) / 2).abs() * 0.4;

/// Costo di transizione tra due voicing: somma degli spostamenti voce per voce,
/// più una penalità se cambia il numero di voci.
double trans(List<int> a, List<int> b) {
  final n = a.length < b.length ? a.length : b.length;
  var cost = 0.0;
  for (int i = 0; i < n; i++) {
    cost += (a[i] - b[i]).abs();
  }
  cost += (a.length - b.length).abs() * 2.5;
  return cost;
}

/// Ogni riga contiene i rivolti possibili oppure il solo rivolto bloccato.
/// Prova tutte le partenze e include il ritorno dall'ultimo accordo al primo.
List<List<int>> optimize(List<List<List<int>>> cands) {
  final n = cands.length;
  if (n == 0) return [];
  double best = double.infinity;
  List<List<int>>? bestSeq;

  // Proviamo a fissare ogni possibile voicing di partenza del 1º accordo.
  for (int s = 0; s < cands[0].length; s++) {
    // dp[k][i] = costo minimo per arrivare al candidato i dell'accordo k.
    final dp = List.generate(
        n, (k) => List<double>.filled(cands[k].length, double.infinity));
    // parent[k][i] = indice del candidato scelto al livello k-1.
    final parent =
        List.generate(n, (k) => List<int>.filled(cands[k].length, -1));

    for (int i = 0; i < cands[0].length; i++) {
      dp[0][i] = (i == s) ? pen(cands[0][i]) : double.infinity;
    }

    for (int k = 1; k < n; k++) {
      for (int j = 0; j < cands[k].length; j++) {
        double bestPrev = double.infinity;
        int bestI = -1;
        for (int i = 0; i < cands[k - 1].length; i++) {
          if (dp[k - 1][i] == double.infinity) continue;
          final cost = dp[k - 1][i] + trans(cands[k - 1][i], cands[k][j]);
          if (cost < bestPrev) {
            bestPrev = cost;
            bestI = i;
          }
        }
        dp[k][j] = bestPrev + pen(cands[k][j]) * 0.18;
        parent[k][j] = bestI;
      }
    }

    // Chiudiamo il giro: rientro dall'ultimo accordo al voicing di partenza.
    for (int i = 0; i < cands[n - 1].length; i++) {
      if (dp[n - 1][i] == double.infinity) continue;
      final total = dp[n - 1][i] + trans(cands[n - 1][i], cands[0][s]);
      if (total < best) {
        best = total;
        // Backtracking per ricostruire la sequenza.
        final seq = List<List<int>>.filled(n, const []);
        int cur = i;
        for (int k = n - 1; k >= 0; k--) {
          seq[k] = cands[k][cur];
          if (k > 0) cur = parent[k][cur];
        }
        bestSeq = seq;
      }
    }
  }

  return bestSeq!;
}

/// Nome del rivolto dato l'accordo e il voicing scelto.
///
/// Trova in `chord.intervals` l'indice dell'intervallo la cui pitch class
/// coincide con quella del basso del voicing, e lo usa come indice in
/// [invNames] (0 = fondamentale, 1 = 1º rivolto, …).
String invName(Chord chord, List<int> voicing) {
  final bassPc = voicing.first % 12;
  for (int i = 0; i < chord.intervals.length; i++) {
    if ((chord.root + chord.intervals[i]) % 12 == bassPc) {
      return i < invNames.length ? invNames[i] : '$iº rivolto';
    }
  }
  return invNames.first;
}

/// Diteggiatura per un voicing di [n] note.
///
/// 2→`[1,5]`, 3→`[1,3,5]`, 4→`[1,2,3,5]`, altrimenti `[1,2,3,4,5]`.
/// Il dito all'indice k è assegnato alla k-esima nota dal basso
/// (1 = pollice … 5 = mignolo).
List<int> fingersFor(int n) {
  switch (n) {
    case 2:
      return const [1, 5];
    case 3:
      return const [1, 3, 5];
    case 4:
      return const [1, 2, 3, 5];
    default:
      return const [1, 2, 3, 4, 5];
  }
}
