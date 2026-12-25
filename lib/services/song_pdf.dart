import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../chord_flow/arrangement.dart';
import '../models/entry.dart';
import '../models/notation.dart';
import 'song_pdf_key_maps.dart';
import 'song_pdf_bass.dart';
import 'song_pdf_vocal.dart';

/// Posizione effettiva sulla pagina PDF, in frazioni della pagina dall'alto.
typedef ScoreRegion = ({
  int page, int index, bool bass, double x, double y, double w, double h,
});

class _ScoreMark extends pw.Annotation {
  _ScoreMark(pw.Widget child, this.index, this.bass, this.regions)
      : super(child: child);
  final int index;
  final bool bass;
  final List<ScoreRegion> regions;

  @override
  void paint(pw.Context context) {
    super.paint(context);
    final rect = context.localToGlobal(box!);
    final page = PdfPageFormat.a4;
    regions.add((page: context.pageNumber - 1, index: index, bass: bass,
      x: rect.x / page.width, y: 1 - (rect.y + rect.height) / page.height,
      w: rect.width / page.width, h: rect.height / page.height));
  }
}

Future<Uint8List> buildSongPdf({
  required List<Entry> entries,
  required List<Entry> bassEntries,
  required String heading,
  required bool italian,
  required String language,
  List<ScoreRegion>? regions,
  List<ScoreRegion>? diagramRegions,
  // A differenza delle etichette dei bassi, l'indice identifica la voce
  // del cantato: il suggerimento può non avere ancora un appunto scritto.
  List<ScoreRegion>? bassDiagramRegions,
  VocalLayout vocalLayout = VocalLayout.detailed,
  BassGuide bassGuide = BassGuide.off,
}) {
  pw.Widget mark(pw.Widget child, int index, {bool bass = false}) =>
      regions == null ? child : _ScoreMark(child, index, bass, regions);
  final doc = pw.Document();
  final compact = vocalLayout != VocalLayout.detailed &&
      entries.any((e) => e.lyric != null && e.harmony != null);
  pw.Widget markDiagram(pw.Widget child, int index) => diagramRegions == null
      ? child : _ScoreMark(child, index, false, diagramRegions);
  final mono = pw.Font.courier();
  final monoBold = pw.Font.courierBold();

  pw.Widget token(String t) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: PdfColors.grey600, width: 0.5),
      borderRadius: pw.BorderRadius.circular(3),
    ),
    child: pw.Text(t, style: pw.TextStyle(font: mono, fontSize: 12)),
  );

  String giro(Entry a) =>
      formatBassPattern(a, italian: italian);

  // Layout a "sistemi": righe di voci; sotto le voci coperte da un appunto
  // di bassi, il giro in GRASSETTO allineato. La linea di copertura alterna
  // continua e tratteggiata fra appunti adiacenti: leggibile anche in
  // bianco e nero, pure quando il giro prosegue nella riga successiva.
  // Courier è monospaziato: larghezza carattere = 0.6 * corpo.
  const tokenFs = 12.0;
  const bassFs = 11.0;
  const gap = 6.0;
  double tokenW(String t) => t.length * tokenFs * 0.6 + 13;
  final avail = PdfPageFormat.a4.width - 64; // margini 32 + 32

  final anns = List.of(bassEntries)
    ..sort((a, b) => a.anchorStart.compareTo(b.anchorStart));
  final labelDone = <Entry>{};
  final shown = <Entry>{};
  ScoreBassGuides? guides;
  if (bassGuide != BassGuide.off && vocalLayout != VocalLayout.symbols) {
    final hints = <int, BassHint>{};
    for (final (index, entry) in entries.indexed) {
      final hint = vocalBassHint(entry, index, anns, bassGuide);
      if (hint == null) continue;
      hints[index] = hint;
      if (hint.written) shown.add(hint.pattern);
    }
    if (hints.isNotEmpty) {
      guides = ScoreBassGuides(hints, italian: italian, language: language,
          mark: (child, index) => bassDiagramRegions == null
              ? child : _ScoreMark(child, index, false, bassDiagramRegions));
    }
  }

  final body = <pw.Widget>[];
  var line = <(int, String, double)>[];
  var lineW = 0.0;

  pw.Widget lineWidget(List<(int, String, double)> line) {
    final xs = <double>[];
    var x = 0.0;
    for (final t in line) {
      xs.add(x);
      x += t.$3 + gap;
    }
    final segs = <pw.Widget>[];
    final labels = <(double, double, double)>[];
    var bassHeight = 1.5;
    for (final a in anns) {
      int? first;
      int? last;
      for (var k = 0; k < line.length; k++) {
        if (line[k].$1 >= a.anchorStart && line[k].$1 < a.anchorEnd) {
          first ??= k;
          last = k;
        }
      }
      if (first == null || last == null) continue;
      shown.add(a);
      final left = xs[first];
      final w = xs[last] + line[last].$3 - left;
      // Linea continua o tratteggiata, alternate fra appunti adiacenti.
      final dashedLine = anns.indexOf(a).isOdd;
      // Etichetta solo sul primo segmento; le continuazioni hanno la linea.
      final label = labelDone.contains(a) ? '' : giro(a);
      labelDone.add(a);
      segs.add(
        pw.Positioned(
          left: left,
          top: 0,
          child: dashedLine
              ? pw.Container(
                  width: w,
                  height: 1.5,
                  decoration: const pw.BoxDecoration(
                    border: pw.Border(
                      bottom: pw.BorderSide(
                        color: PdfColors.black,
                        width: 1.5,
                        style: pw.BorderStyle.dashed,
                      ),
                    ),
                  ),
                )
              : pw.Container(width: w, height: 1.5, color: PdfColors.black),
        ),
      );
      if (label.isNotEmpty) {
        const charWidth = bassFs * 0.6;
        final labelW = label.length * charWidth + 2;
        final width = (labelW > w ? labelW : w).clamp(0, avail).toDouble();
        final labelLeft = (left + (w - width) / 2)
            .clamp(0, avail - width)
            .toDouble();
        // Impagina i giri lunghi prima di misurare la corsia. Le etichette
        // di intervalli adiacenti possono occupare corsie diverse.
        final maxChars = ((width - 2) / charWidth + 0.0001).floor();
        final rows = <String>[];
        var row = '';
        for (final button in label.split(' ')) {
          if (row.isNotEmpty && row.length + 1 + button.length > maxChars) {
            rows.add(row);
            row = '';
          }
          row = row.isEmpty ? button : '$row $button';
        }
        rows.add(row);

        var top = 3.0;
        for (final (start, end, labelBottom) in labels) {
          if (start < labelLeft + width &&
              end > labelLeft &&
              labelBottom > top) {
            top = labelBottom + 2;
          }
        }
        final bottom = top + rows.length * bassFs * 1.3;
        labels.add((labelLeft, labelLeft + width, bottom));
        if (bottom > bassHeight) bassHeight = bottom;
        segs.add(
          pw.Positioned(
            left: labelLeft,
            top: top,
            child: mark(pw.SizedBox(
              width: width,
              child: pw.Text(
                rows.join('\n'),
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(font: monoBold, fontSize: bassFs),
              ),
            ), bassEntries.indexOf(a), bass: true),
          ),
        );
      }
    }
    final hasHarmony = line.any((t) => entries[t.$1].harmony != null);
    final melody = pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        for (var k = 0; k < line.length; k++)
          pw.Padding(
            padding: pw.EdgeInsets.only(right: k == line.length - 1 ? 0 : gap),
            child: mark(pw.SizedBox(width: line[k].$3,
              child: hasHarmony ? pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.SizedBox(height: 16, child: pw.Text(entries[line[k].$1].harmony ?? '',
                    style: pw.TextStyle(font: monoBold, fontSize: 12))),
                  token(line[k].$2),
                ]) : token(line[k].$2)), line[k].$1),
          ),
      ],
    );
    if (segs.isEmpty) {
      return pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 6),
        child: melody,
      );
    }
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 8),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          melody,
          pw.SizedBox(height: 2),
          pw.SizedBox(
            width: avail,
            height: bassHeight,
            child: pw.Stack(children: segs),
          ),
        ],
      ),
    );
  }

  void flushLine() {
    if (line.isEmpty) return;
    body.add(lineWidget(line));
    line = <(int, String, double)>[];
    lineW = 0;
  }

  final vocalRows = <pw.Widget, List<int>>{};
  final headings = <pw.Widget, String>{};

  for (var i = 0; i < entries.length; i++) {
    final e = entries[i];
    if (e.lyric != null && !e.isLineBreak) {
      flushLine();
      if (e.isText) {
        body.add(mark(pw.Padding(padding: pw.EdgeInsets.only(bottom: compact ? 3 : 6),
          child: pw.Text(e.label!, style: pw.TextStyle(font: mono, fontSize: 12))), i));
        vocalRows[body.last] = const [];
        continue;
      }
      if (e.harmony != null) {
        var end = i + 1;
        while (end < entries.length && entries[end].lyric != null &&
            entries[end].leadIn == null && entries[end].harmony != null) {
          end++;
        }
        for (final row in vocalLine(entries, i, end, avail, mark, compact: compact, guides: guides)) {
          body.add(row.widget);
          vocalRows[row.widget] = row.chords;
        }
        i = end - 1;
        continue;
      }
    }
    if (e.isLineBreak) {
      flushLine();
      final blank = i == entries.length - 1 || entries[i + 1].isLineBreak;
      body.add(mark(pw.SizedBox(width: 1, height: blank ? 18 : 0.5), i));
      vocalRows[body.last] = const [];
      continue;
    }
    if (e.isText) {
      flushLine();
      body.add(
        pw.Padding(
          padding: pw.EdgeInsets.only(top: body.isEmpty ? 0 : compact ? 8 : 14, bottom: compact ? 4 : 6),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              mark(pw.Text(
                e.label ?? '',
                style: pw.TextStyle(font: monoBold, fontSize: 14),
              ), i),
              pw.SizedBox(height: 2),
              pw.Container(height: 1, width: 110, color: PdfColors.grey700),
            ],
          ),
        ),
      );
      headings[body.last] = e.label ?? '';
      continue;
    }
    final text = e.isBass ? giro(e) : formatEntry(e, italian: italian);
    final estimatedWidth = tokenW((e.harmony?.length ?? 0) > text.length ? e.harmony! : text);
    final w = estimatedWidth > avail ? avail : estimatedWidth;
    if (line.isNotEmpty && lineW + gap + w > avail) flushLine();
    lineW = line.isEmpty ? w : lineW + gap + w;
    line.add((i, text, w));
  }
  flushLine();

  final leftover = anns.where((a) => !shown.contains(a)).toList();
  if (leftover.isNotEmpty) {
    body.add(
      pw.Padding(
        padding: const pw.EdgeInsets.only(top: 6),
        child: pw.Text(
          leftover.map(giro).join('   '),
          style: pw.TextStyle(font: monoBold, fontSize: bassFs),
        ),
      ),
    );
  }

  const footerHeight = 14.0;
  final contents = [
    pw.Text(heading, style: pw.TextStyle(font: monoBold, fontSize: 20)),
    pw.SizedBox(height: 10),
    if (!compact) ...[
      _legend(italian: italian, language: language),
      pw.SizedBox(height: 14),
    ],
    ...body,
  ];
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      maxPages: body.length + 2,
      footer: (context) => pw.Container(
        height: footerHeight, alignment: pw.Alignment.bottomRight,
        child: pw.Text('${context.pageNumber} / ${context.pagesCount}',
          style: pw.TextStyle(font: mono, fontSize: 9, color: PdfColors.grey700)),
      ),
      build: (context) => compact && vocalLayout != VocalLayout.symbols
          ? groupVocalPages(context:context, entries:entries, body:contents,
              pageOnly:vocalLayout == VocalLayout.pageChords,
              vocalRows:vocalRows, headings:headings, width:avail,
              height:PdfPageFormat.a4.height - 64 - footerHeight - 0.01,
              mark:markDiagram, guides: guides)
          : contents,
    ),
  );

  return doc.save();
}

pw.Widget _legend({required bool italian, required String language}) {
  final (title, right, fingers, timing, left, buttons) = switch (language) {
    'it' => (
      'Come leggere il brano',
      'Destra: nome e ottava (4 = ottava del Do centrale). # = diesis.',
      'Dita: 1 = pollice, 5 = mignolo. (3-1) = passa dal dito 3 al dito 1.',
      '[...] insieme; {...} in rapida successione; -- prolunga la durata.',
      'Sinistra: il giro di bassi si legge da sinistra a destra. La linea indica le note da accompagnare.',
      'Maiuscolo: basso. Minuscolo: contrabbasso. M/m/7/d: maggiore, minore, settima, diminuito.',
    ),
    'pt' => (
      'Como ler a música',
      'Mão direita: nome e oitava (4 = oitava do dó central). # = sustenido.',
      'Dedos: 1 = polegar, 5 = mínimo. (3-1) = troque do dedo 3 para o 1.',
      '[...] juntos; {...} em sequência rápida; -- prolonga a duração.',
      'Mão esquerda: leia os baixos da esquerda para a direita. A linha sob as notas indica o trecho.',
      'Maiúscula: baixo. Minúscula: contrabaixo. M/m/7/d: maior, menor, sétima, diminuto.',
    ),
    _ => (
      'How to read the song',
      'Right hand: note name and octave (4 = middle C octave). # = sharp.',
      'Fingers: 1 = thumb, 5 = little finger. (3-1) = switch from finger 3 to 1.',
      '[...] together; {...} in quick succession; -- extends the duration.',
      'Left hand: read the bass pattern from left to right. The line under the notes marks its span.',
      'Uppercase: bass. Lowercase: counterbass. M/m/7/d: major, minor, seventh, diminished.',
    ),
  };

  final note = noteLabel(60, italian: italian);
  final sharp = noteLabel(61, italian: italian);
  final bass = bassLabel(12, italian: italian);
  final counterbass = bassLabel(0, italian: italian);
  final chords = [
    24,
    36,
    48,
    60,
  ].map((code) => bassLabel(code, italian: italian)).join('  ');
  final examples = '$bass  $counterbass  $chords';
  final bodyStyle = pw.TextStyle(font: pw.Font.helvetica(), fontSize: 9);
  return pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.all(8),
    decoration: pw.BoxDecoration(
      color: PdfColors.grey100,
      border: pw.Border.all(color: PdfColors.grey500, width: 0.5),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          title,
          style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 11),
        ),
        pw.SizedBox(height: 3),
        pw.Text('$right $note, $sharp(3)--', style: bodyStyle),
        pw.Text(fingers, style: bodyStyle),
        pw.Text(timing, style: bodyStyle),
        pw.SizedBox(height: 3),
        pw.Text(left, style: bodyStyle),
        pw.Text('$buttons  ($examples)', style: bodyStyle),
        pw.SizedBox(height: 8),
        songPdfKeyMaps(italian: italian, language: language),
      ],
    ),
  );
}
