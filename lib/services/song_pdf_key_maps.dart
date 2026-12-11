import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/notation.dart';

pw.Widget songPdfKeyMaps({required bool italian, required String language}) {
  final (keyboardTitle, bassTitle) = switch (language) {
    'it' => ('Tastiera destra', 'Bottoniera sinistra · Stradella 72'),
    'pt' => ('Teclado direito', 'Botões da mão esquerda · Stradella 72'),
    _ => ('Right-hand keyboard', 'Left-hand buttons · 72-bass Stradella'),
  };
  final heading = pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 9);
  return pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(keyboardTitle, style: heading),
          pw.SizedBox(height: 5),
          _keyboard(kLowMidi, 71, italian: italian),
          pw.SizedBox(height: 5),
          _keyboard(72, kHighMidi, italian: italian),
        ],
      ),
      pw.SizedBox(width: 14),
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(bassTitle, style: heading),
          pw.SizedBox(height: 4),
          _stradella(italian: italian),
        ],
      ),
    ],
  );
}

pw.Widget _keyboard(int start, int end, {required bool italian}) {
  const whiteWidth = 30.0;
  const whiteHeight = 42.0;
  const blackWidth = 22.0;
  final font = pw.Font.helvetica();
  final whites = <pw.Widget>[];
  final blacks = <pw.Widget>[];

  for (var midi = start; midi <= end; midi++) {
    final label = noteLabel(midi, italian: italian);
    if (isBlackKey(midi)) {
      blacks.add(
        pw.Positioned(
          left: whites.length * whiteWidth - blackWidth / 2,
          top: 0,
          child: pw.Container(
            width: blackWidth,
            height: 24,
            color: PdfColors.grey900,
            alignment: pw.Alignment.center,
            child: pw.Text(
              label,
              style: pw.TextStyle(
                font: font,
                fontSize: 7,
                color: PdfColors.white,
              ),
            ),
          ),
        ),
      );
    } else {
      whites.add(
        pw.Container(
          width: whiteWidth,
          height: whiteHeight,
          padding: const pw.EdgeInsets.only(bottom: 4),
          alignment: pw.Alignment.bottomCenter,
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            border: pw.Border.all(color: PdfColors.grey700, width: 0.4),
          ),
          child: pw.Text(label, style: pw.TextStyle(font: font, fontSize: 8)),
        ),
      );
    }
  }

  return pw.SizedBox(
    width: whites.length * whiteWidth,
    height: whiteHeight,
    child: pw.Stack(
      children: [
        pw.Row(mainAxisSize: pw.MainAxisSize.min, children: whites),
        ...blacks,
      ],
    ),
  );
}

pw.Widget _stradella({required bool italian}) {
  const columnWidth = 39.0;
  const rowHeight = 10.0;
  const stagger = 2.0;
  final font = pw.Font.helvetica();
  final bold = pw.Font.helveticaBold();
  final buttons = <pw.Widget>[];
  for (final (row, pc) in kStradellaFifths.indexed) {
    for (final (column, _) in kStradellaColumns.indexed) {
      final marked = column == 1 && (pc == 0 || pc == 4 || pc == 8);
      buttons.add(
        pw.Positioned(
          left: column * columnWidth + 3,
          top:
              row * rowHeight +
              (kStradellaColumns.length - 1 - column) * stagger,
          child: pw.Container(
            width: columnWidth - 6,
            height: rowHeight - 1,
            alignment: pw.Alignment.center,
            decoration: pw.BoxDecoration(
              color: marked ? PdfColors.grey400 : PdfColors.white,
              border: pw.Border.all(color: PdfColors.grey600, width: 0.4),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text(
              bassLabel(column * 12 + pc, italian: italian),
              style: pw.TextStyle(font: marked ? bold : font, fontSize: 7),
            ),
          ),
        ),
      );
    }
  }

  return pw.Column(
    children: [
      pw.Row(
        children: [
          for (final label in kStradellaColumns)
            pw.SizedBox(
              width: columnWidth,
              child: pw.Text(
                label,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(font: bold, fontSize: 8),
              ),
            ),
        ],
      ),
      pw.SizedBox(height: 3),
      pw.SizedBox(
        width: columnWidth * kStradellaColumns.length,
        height:
            rowHeight * kStradellaFifths.length +
            stagger * (kStradellaColumns.length - 1),
        child: pw.Stack(children: buttons),
      ),
    ],
  );
}
