import 'dart:math' as math;
import 'dart:ui';

import '../services/song_pdf.dart';

typedef ScoreGap = ({int index, Rect rect});

/// Coordinate normalizzate, come quelle dei blocchi disegnati nel PDF.
List<ScoreGap> scoreGaps(Iterable<ScoreRegion> page) {
  final notes = page.where((r) => !r.bass).toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  final gaps = <ScoreGap>[];
  bool sameLine(ScoreRegion a, ScoreRegion b) =>
      b.x >= a.x + a.w - 0.00001 &&
      math.min(a.y + a.h, b.y + b.h) > math.max(a.y, b.y);
  for (var i = 0; i < notes.length; i++) {
    final note = notes[i];
    final previous = i > 0 ? notes[i - 1] : null;
    final left = previous != null && sameLine(previous, note)
        ? previous.x + previous.w : math.max(0.0, note.x - .027);
    if (left < note.x) {
      gaps.add((index: note.index, rect: Rect.fromLTRB(left, note.y, note.x, note.y + note.h)));
    }
    if (i + 1 == notes.length || !sameLine(note, notes[i + 1])) {
      final right = note.x + note.w;
      if (right < 1) gaps.add((index: note.index + 1, rect: Rect.fromLTRB(
          right, note.y, math.min(1.0, right + .027), note.y + note.h)));
    }
  }
  return gaps;
}
