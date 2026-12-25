import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/entry.dart';
import '../models/notation.dart';

/// Gli indici si riferiscono alla riga stampata, anche quando un verso va a capo.
typedef VocalRow = ({pw.Widget widget, List<int> chords});

List<VocalRow> vocalLine(List<Entry> entries, int start, int end,
    double available, pw.Widget Function(pw.Widget child, int index) mark,
    {required bool compact}) {
  final regular = pw.Font.courier();
  final bold = pw.Font.courierBold();
  final result = <VocalRow>[];
  const charWidth = 7.2;
  final columns = (available / charWidth).floor();
  final lyrics = StringBuffer(entries[start].leadIn ?? '');
  final positions = <(int, int)>[];
  for (var i = start; i < end; i++) {
    positions.add((lyrics.length, i));
    lyrics.write(entries[i].lyric);
  }
  final text = lyrics.toString();
  var offset = 0;
  var next = 0;
  while (offset < text.length || next < positions.length) {
    var stop = (offset + columns).clamp(0, text.length);
    if (stop < text.length) {
      final space = text.lastIndexOf(' ', stop - 1);
      if (space > offset) stop = space + 1;
    }
    final row = <(int, int)>[];
    var labelEnd = 0;
    while (next < positions.length) {
      final (at, index) = positions[next];
      if (at >= stop && stop < text.length) break;
      final width = entries[index].harmony!.length;
      final x = (at - offset).clamp(0, columns - width);
      final left = x < labelEnd ? labelEnd : x;
      if (left + width > columns) {
        stop = at;
        break;
      }
      row.add((left, index));
      labelEnd = left + width + 1;
      next++;
    }
    final part = text.substring(offset, stop);
    final verse = <pw.Widget>[];
    if (part.trim().isNotEmpty || (compact && row.isNotEmpty)) {
      verse.add(
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (row.isNotEmpty)
          pw.SizedBox(
              width: available,
              height: 15,
              child: pw.Stack(children: [
                for (final (x, i) in row)
                  pw.Positioned(
                      left: x * charWidth,
                      top: 0,
                      child: compact
                          ? mark(
                              pw.SizedBox(
                                  height: 15,
                                  width: entries[i].harmony!.length * charWidth,
                                  child: pw.Text(entries[i].harmony!,
                                      style: pw.TextStyle(
                                          font: bold, fontSize: 12))),
                              i)
                          : pw.Text(entries[i].harmony!,
                              style: pw.TextStyle(font: bold, fontSize: 12))),
              ])),
        if (part.isNotEmpty)
          pw.Text(part, style: pw.TextStyle(font: regular, fontSize: 12)),
        pw.SizedBox(height: compact ? 2 : 4),
      ]));
    }
    final chords = [for (final item in row) item.$2];
    if (!compact) verse.addAll(diagramRows(entries, chords, available, mark));
    if (verse.isNotEmpty) {
      result.add((
        chords: chords,
        widget: pw.Container(
            child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: verse))
      ));
    }
    offset = stop;
  }
  return result;
}

/// Chiude il gruppo di tastiere sia al cambio di sezione sia prima di
/// voltare pagina. Misura le righe con gli stessi caratteri del PDF finale.
List<pw.Widget> groupVocalPages({
  required pw.Context context,
  required List<Entry> entries,
  required List<pw.Widget> body,
  required Map<pw.Widget, List<int>> vocalRows,
  required Set<pw.Widget> headings,
  required double width,
  required double height,
  required pw.Widget Function(pw.Widget child, int index) mark,
}) {
  final constraints = pw.BoxConstraints(maxWidth: width);
  double measure(pw.Widget w) =>
      pw.Widget.measure(w, context: context, constraints: constraints).y;
  final heights = body.map(measure).toList();
  final result = <pw.Widget>[];
  final positions = <String, int>{};
  var free = height;
  double? rowHeight;

  Map<String, int> unique(List<int> indices) {
    final keys = <String, int>{};
    for (final i in indices) {
      final e = entries[i];
      final key = '${e.harmony} ${e.midis} ${e.midis.map(e.fingerOf)}';
      keys.putIfAbsent(key, () => i);
    }
    return keys;
  }

  double reserve(Map<String, int> chords) {
    if (chords.isEmpty) return 0;
    rowHeight ??=
        measure(diagramRows(entries, [chords.values.first], width, mark).first);
    return ((chords.length + 3) ~/ 4) * rowHeight!;
  }

  void closeGroup() {
    if (positions.isEmpty) return;
    result.addAll(diagramRows(entries, positions.values.toList(), width, mark));
    free -= reserve(positions);
    positions.clear();
  }

  for (var i = 0; i < body.length; i++) {
    final row = body[i];
    final indices = vocalRows[row];
    if (indices == null) closeGroup();
    final current = unique(indices ?? const []);
    var required = heights[i] + reserve({...positions, ...current});
    // Evita di lasciare il titolo da solo in fondo alla pagina.
    if (headings.contains(row) && i + 1 < body.length) {
      final next = vocalRows[body[i + 1]];
      required += heights[i + 1] + (next == null ? 0 : reserve(unique(next)));
    }
    if (required > free && free < height) {
      closeGroup();
      result.add(pw.NewPage());
      free = height;
    }
    result.add(row);
    free -= heights[i];
    current.forEach((key, index) => positions.putIfAbsent(key, () => index));
  }
  closeGroup();
  return result;
}

Iterable<pw.Widget> diagramRows(
    List<Entry> entries,
    List<int> indices,
    double available,
    pw.Widget Function(pw.Widget child, int index) mark) sync* {
  for (var j = 0; j < indices.length; j += 4) {
    yield pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 6),
        child: pw.Row(children: [
          for (final i in indices.skip(j).take(4))
            pw.SizedBox(
                width: available / 4,
                child: pw.Align(
                    alignment: pw.Alignment.centerLeft,
                    child: mark(_diagram(entries[i]), i))),
        ]));
  }
}

pw.Widget _diagram(Entry entry) {
  const keyWidth = 7.5;
  const height = 34.0;
  const active = PdfColor.fromInt(0xff086355);
  final font = pw.Font.helveticaBold();
  final keys = <pw.Widget>[];
  final blacks = <pw.Widget>[];
  var whites = 0;
  for (var midi = kLowMidi; midi <= kHighMidi; midi++) {
    final black = isBlackKey(midi);
    final pressed = entry.midis.contains(midi);
    final finger = entry.fingers[midi];
    final key = pw.Positioned(
      left: whites * keyWidth - (black ? 2.8 : 0),
      top: 0,
      child: pw.Container(
        width: black ? 5.6 : keyWidth,
        height: black ? 20 : height,
        alignment: pw.Alignment.bottomCenter,
        padding: const pw.EdgeInsets.only(bottom: 1.6),
        decoration: pw.BoxDecoration(
            color: pressed
                ? active
                : black
                    ? PdfColors.black
                    : PdfColors.white,
            border: pw.Border.all(
                width: 0.35,
                color: pressed && black ? PdfColors.white : PdfColors.grey700)),
        child: pressed
            ? pw.Text(finger?.toString() ?? '+',
                style: pw.TextStyle(
                    font: font, fontSize: 7, color: PdfColors.white))
            : null,
      ),
    );
    if (black) {
      blacks.add(key);
    } else {
      keys.add(key);
      whites++;
    }
  }
  return pw.SizedBox(
      width: whites * keyWidth,
      child: pw.Column(children: [
        pw.Text(entry.harmony!, style: pw.TextStyle(font: font, fontSize: 10)),
        pw.SizedBox(height: 2),
        pw.SizedBox(
            width: whites * keyWidth,
            height: height,
            child: pw.Stack(children: [...keys, ...blacks])),
        pw.SizedBox(
            height: 9,
            width: whites * keyWidth,
            child: pw.Stack(children: [
              for (final (x, label) in [(1, 'C4'), (8, 'C5')])
                pw.Positioned(
                    left: x * keyWidth,
                    top: 1,
                    child: pw.Text(label,
                        style: pw.TextStyle(font: font, fontSize: 6))),
            ])),
      ]));
}
