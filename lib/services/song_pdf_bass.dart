import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../chord_flow/arrangement.dart';
import '../models/notation.dart';

/// Le stesse dodici quinte di Taccuino, ruotate come nella vista
/// orizzontale di Chord Flow. La griglia non si sposta fra due accordi.
class ScoreBassGuides {
  ScoreBassGuides(this.hints,
      {required this.italian, required this.language, required this.mark});

  final Map<int, BassHint> hints;
  final bool italian;
  final String language;
  final pw.Widget Function(pw.Widget child, int index) mark;

  pw.Widget build(int index, {required bool faded}) {
    final grid = _grid(index, faded: faded);
    return hints.containsKey(index) ? mark(grid, index) : grid;
  }

  pw.Widget _grid(int index, {required bool faded}) {
    const width = 120.0;
    const gridHeight = 48.0;
    const pitch = 7.85;
    final hint = hints[index];
    if (hint == null) return pw.SizedBox(height: gridHeight + 18);
    final group = hint.pattern;
    final font = pw.Font.helveticaBold();
    final muted = faded ? PdfColors.grey500 : PdfColors.grey700;
    final ink = faded ? PdfColors.grey600 : PdfColors.grey900;
    final active = faded
        ? const PdfColor.fromInt(0xffe5c7bb)
        : const PdfColor.fromInt(0xff9b3826);
    final background = faded ? PdfColors.grey300 : PdfColors.grey400;
    final used = <int, int>{};
    for (final (i, code) in group.basses.indexed) {
      if (code >= 0 && code < 72) used.putIfAbsent(code, () => i + 1);
    }

    double x(int col, int row) => 14 + pitch * (col + (5 - row) * .36);
    double y(int row) => row * 8.0 + 4;
    final roots = kStradellaFifths.reversed.toList();
    final source = switch (language) {
      'it' => hint.written ? 'Scritto' : 'Suggerito',
      'pt' => hint.written ? 'Anotado' : 'Sugerido',
      _ => hint.written ? 'Written' : 'Suggested',
    };
    final pattern = [
      for (var i = 0; i < group.basses.length; i++)
        entryBassLabel(group, i, italian: italian)
    ].join('  ·  ');

    pw.Widget textAt(String label, double cx, double cy, PdfColor color) =>
        pw.Positioned(
            left: cx - 4,
            top: cy - 4,
            child: pw.Container(
                width: 8,
                height: 8,
                alignment: pw.Alignment.center,
                child: pw.FittedBox(
                    fit: pw.BoxFit.scaleDown,
                    child: pw.Text(label,
                        style: pw.TextStyle(
                            font: font, fontSize: 6, color: color)))));

    return pw.SizedBox(
        width: width,
        height: gridHeight + 18,
        child: pw.Column(
          children: [
            pw.SizedBox(
                width: width,
                height: gridHeight,
                child: pw.Stack(children: [
                  pw.CustomPaint(
                      size: const PdfPoint(width, gridHeight),
                      painter: (canvas, size) {
                        for (var col = 0; col < roots.length; col++) {
                          final pc = roots[col];
                          for (var row = 0;
                              row < kStradellaColumns.length;
                              row++) {
                            final down = used.containsKey(row * 12 + pc);
                            final ref =
                                row == 1 && (pc == 0 || pc == 4 || pc == 8);
                            final radius = down ? 3.75 : 2.0;
                            canvas
                              ..setFillColor(down ? active : background)
                              ..drawEllipse(
                                  x(col, row), size.y - y(row), radius, radius)
                              ..fillPath();
                            if (ref && !down) {
                              canvas
                                ..setStrokeColor(muted)
                                ..setLineWidth(.5)
                                ..drawEllipse(
                                    x(col, row), size.y - y(row), 2.9, 2.9)
                                ..strokePath();
                            }
                          }
                        }
                      }),
                  for (final (row, label) in kStradellaColumns.indexed)
                    textAt(label, 5, y(row), muted),
                  for (final step in used.entries)
                    textAt(
                        '${step.value}',
                        x(roots.indexOf(step.key % 12), step.key ~/ 12),
                        y(step.key ~/ 12),
                        faded ? ink : PdfColors.white),
                ])),
            pw.SizedBox(height: 2),
            pw.SizedBox(
                width: width,
                height: 14,
                child: pw.FittedBox(
                    fit: pw.BoxFit.scaleDown,
                    child:
                        pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
                      pw.Text(pattern,
                          style: pw.TextStyle(
                              font: font, fontSize: 8, color: ink)),
                      pw.Text(source,
                          style: pw.TextStyle(
                              font: font, fontSize: 6, color: muted)),
                    ]))),
          ],
        ));
  }
}
