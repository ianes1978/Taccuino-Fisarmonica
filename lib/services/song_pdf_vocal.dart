import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/entry.dart';
import '../models/notation.dart';

/// Una riga recita il testo senza interrompere le parole tra due sigle.
/// Le tastiere sotto la frase sono gli stessi bersagli cliccabili dello spartito.
List<pw.Widget> vocalLine(List<Entry> entries, int start, int end,
    double available, pw.Widget Function(pw.Widget child, int index) mark) {
  final regular = pw.Font.courier();
  final bold = pw.Font.courierBold();
  final result = <pw.Widget>[];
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
    if (part.trim().isNotEmpty) {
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
                      child: pw.Text(entries[i].harmony!,
                          style: pw.TextStyle(font: bold, fontSize: 12))),
              ])),
        pw.Text(part, style: pw.TextStyle(font: regular, fontSize: 12)),
        pw.SizedBox(height: 4),
      ]));
    }
    for (var j = 0; j < row.length; j += 4) {
      verse.add(pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 10),
          child: pw.Row(children: [
            for (final (_, i) in row.skip(j).take(4))
              pw.SizedBox(
                  width: available / 4,
                  child: pw.Align(
                      alignment: pw.Alignment.centerLeft,
                      child: mark(_diagram(entries[i]), i))),
          ])));
    }
    if (verse.isNotEmpty) {
      result.add(pw.Container(
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: verse)));
    }
    offset = stop;
  }
  return result;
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
