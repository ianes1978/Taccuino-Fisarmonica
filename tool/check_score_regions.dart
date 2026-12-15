import '../lib/models/entry.dart';
import '../lib/services/song_pdf.dart';

Future<void> main() async {
  final entries = [Entry.text('A'), Entry.single(60), Entry.text(''), Entry.single(62),
    for (var i = 0; i < 600; i++) Entry.single(60)];
  final regions = <ScoreRegion>[];
  await buildSongPdf(entries: entries, bassEntries: [Entry.bass([12], anchorStart: 1)],
      heading: 'Test', italian: true, language: 'it', regions: regions);
  final notes = regions.where((r) => !r.bass).toList();
  if (notes.length != entries.length || notes.last.page == 0 ||
      notes.map((r) => r.index).toSet().length != entries.length) {
    throw StateError('Missing or duplicate score targets across pages');
  }
  for (final r in regions) {
    if (r.w <= 0 || r.h <= 0 || r.x < 0 || r.y < 0 ||
        r.x + r.w > 1 || r.y + r.h > 1) throw StateError('Invalid target: $r');
  }
  final bass = regions.singleWhere((r) => r.bass);
  final note = notes.singleWhere((r) => r.index == 1);
  final nextLine = notes.singleWhere((r) => r.index == 3);
  if (nextLine.y <= note.y + note.h || (nextLine.x - note.x).abs() > .001) {
    throw StateError('Explicit line break did not restart the printed row');
  }
  if (bass.page != note.page || bass.y <= note.y || (bass.x - note.x).abs() > .01) {
    throw StateError('Bass target is not aligned with its melody');
  }
}
