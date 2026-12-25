import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/entry.dart';
import '../models/notation.dart';
import 'song_pdf_bass.dart';

/// Gli indici si riferiscono alla riga stampata, anche quando un verso va a capo.
typedef VocalRow = ({pw.Widget widget, List<int> chords});

List<VocalRow> vocalLine(List<Entry> entries, int start, int end,
    double available, pw.Widget Function(pw.Widget child, int index) mark,
    {required bool compact, ScoreBassGuides? guides}) {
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
      // In vista per verso le due mani occupano più spazio verticale.
      // Spezza anche i giri senza testo prima di superare l'altezza A4.
      if (left + width > columns ||
          (!compact && guides != null && row.length == 16)) {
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
              height: compact ? 14 : 15,
              child: pw.Stack(children: [
                for (final (x, i) in row)
                  pw.Positioned(
                      left: x * charWidth,
                      top: 0,
                      child: compact
                          ? mark(
                              pw.SizedBox(
                                  height: 14,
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
    if (!compact) {
      verse.addAll(
          diagramRows(entries, chords, available, mark, guides: guides));
    }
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

/// Abbrevia solo i giri che si ripetono davvero, conservando la coda.
String _sequence(List<String> names) {
  for (var period = 1; period * 2 <= names.length && period <= 80; period++) {
    var i = period;
    while (i < names.length && names[i] == names[i % period]) {
      i++;
    }
    final cycles = i ~/ period;
    if (cycles < 2 || cycles * period < names.length - 1) continue;
    final tail = names.skip(cycles * period);
    final loop = names.take(period).join('  ');
    return '[ $loop ] x$cycles${tail.isEmpty ? '' : '   |   ${tail.single}'}';
  }
  return names.join('  ');
}

/// Prima raccoglie il giro dell'intero blocco. Poi riserva lo spazio per
/// lo stesso riepilogo in ogni pagina in cui compare una parte del blocco.
List<pw.Widget> groupVocalPages({
  required pw.Context context,
  required List<Entry> entries,
  required bool pageOnly,
  ScoreBassGuides? guides,
  required List<pw.Widget> body,
  required Map<pw.Widget, List<int>> vocalRows,
  required Map<pw.Widget, String> headings,
  required double width,
  required double height,
  required pw.Widget Function(pw.Widget child, int index) mark,
}) {
  final constraints = pw.BoxConstraints(maxWidth: width);
  double measure(pw.Widget w) =>
      pw.Widget.measure(w, context: context, constraints: constraints).y;
  final heights = body.map(measure).toList();
  final result = <pw.Widget>[];
  var free = height;

  void newPage() {
    result.add(pw.NewPage());
    free = height;
  }

  String position(int i) {
    final e = entries[i];
    return '${e.harmony} ${e.midis} ${e.midis.map(e.fingerOf)} ${guides?.key(i)}';
  }

  var i = 0;
  while (i < body.length) {
    final title = headings[body[i]];
    final start = title == null ? i : i + 1;
    var end = start;
    final positions = <String, int>{};
    final symbols = <String>[];
    while (end < body.length && vocalRows.containsKey(body[end])) {
      for (final index in vocalRows[body[end]]!) {
        positions.putIfAbsent(position(index), () => index);
        symbols.add(entries[index].harmony!);
      }
      end++;
    }
    if (positions.isEmpty) {
      final nextHeight =
          title != null && start < body.length ? heights[start] : 0;
      if (free < height && heights[i] + nextHeight > free) newPage();
      result.add(body[i]);
      free -= heights[i++];
      continue;
    }

    // Non allungare una pagina per centinaia di sigle: sono già tutte
    // indicate nel testo. Conserva sempre le tastiere di ogni posizione.
    final sequence = pageOnly ? '' : _sequence(symbols);
    final caption = [
      if (title != null) title,
      if (sequence.isNotEmpty && sequence.length <= 240) sequence,
    ].join('    |    ');
    final local = <String, int>{};
    pw.Widget summary(Map<String, int> onPage) {
      // Per il clic privilegia l'occorrenza su questo foglio. Gli accordi
      // anticipati rinviano alla loro prima occorrenza nel blocco.
      final indices = pageOnly
          ? onPage.values.toList()
          : [
              for (final p in positions.entries) onPage[p.key] ?? p.value,
            ];
      // Considera solo questo frammento del blocco. Un'altra sezione
      // sullo stesso foglio può usare lo stesso accordo.
      final faded = <int>{
        if (!pageOnly)
          for (final p in positions.entries)
            if (!onPage.containsKey(p.key)) p.value,
      };
      var columns = 4;
      while (((indices.length + columns - 1) ~/ columns) * 4 > 5 * columns) {
        columns++;
      }
      final naturalWidth = width * columns / 4;
      final keyboards = pw.SizedBox(
        width: naturalWidth,
        child: pw.Column(
            children: diagramRows(entries, indices, naturalWidth, mark,
                    columns: columns, faded: faded, guides: guides)
                .toList()),
      );
      return pw.Container(
          width: width,
          child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                // Il nome della sezione orienta anche chi riprende a metà
                // del blocco e visualizza solo le tastiere di questa pagina.
                if (caption.isNotEmpty && symbols.length > positions.length)
                  pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 1, bottom: 1),
                      child: pw.Text(caption,
                          style: pw.TextStyle(
                              font: pw.Font.courierBold(),
                              fontSize: 10,
                              color: const PdfColor.fromInt(0xff086355)))),
                if (columns == 4)
                  keyboards
                else
                  pw.FittedBox(fit: pw.BoxFit.scaleDown, child: keyboards),
              ]));
    }

    // Le righe della griglia hanno altezza fissa. In modalità pagina
    // misuriamo nuovamente solo se cambia il numero di posizioni.
    final sizes = <int, double>{};
    double reserve(Map<String, int> onPage) {
      final count = pageOnly ? onPage.length : positions.length;
      return count == 0
          ? 0
          : sizes.putIfAbsent(count, () => measure(summary(onPage)));
    }

    void closePart() {
      if (pageOnly && local.isEmpty) return;
      result.add(summary(local));
      free -= reserve(local);
      local.clear();
    }

    final headingHeight = title == null ? 0.0 : heights[i];
    i = start;
    while (i < end) {
      final row = body[i];
      final current = <String, int>{};
      for (final index in vocalRows[row]!) {
        current.putIfAbsent(position(index), () => index);
      }
      final required = heights[i] +
          (i == start ? headingHeight : 0) +
          reserve({...local, ...current});
      if (free < height && required > free) {
        if (i > start) closePart();
        newPage();
      }
      if (i == start && title != null) {
        result.add(body[start - 1]);
        free -= headingHeight;
      }
      result.add(row);
      current.forEach((key, index) => local.putIfAbsent(key, () => index));
      free -= heights[i++];
    }
    closePart();
  }
  return result;
}

Iterable<pw.Widget> diagramRows(List<Entry> entries, List<int> indices,
    double available, pw.Widget Function(pw.Widget child, int index) mark,
    {int columns = 4,
    Set<int> faded = const {},
    ScoreBassGuides? guides}) sync* {
  for (var j = 0; j < indices.length; j += columns) {
    yield pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 4),
        child: pw.Row(children: [
          for (final i in indices.skip(j).take(columns))
            pw.SizedBox(
                width: available / columns,
                child: pw.Align(
                    alignment: pw.Alignment.centerLeft,
                    child: mark(
                        _diagram(entries[i],
                            faded: faded.contains(i),
                            bass: guides?.build(i, faded: faded.contains(i))),
                        i))),
        ]));
  }
}

pw.Widget _diagram(Entry entry, {required bool faded, pw.Widget? bass}) {
  const keyWidth = 7.5;
  const height = 34.0;
  // Colori pieni per la stampa, con le dita scure sui tasti chiari.
  final active = faded
      ? const PdfColor.fromInt(0xffb0d5cb)
      : const PdfColor.fromInt(0xff086355);
  final blackKey = faded ? const PdfColor.fromInt(0xff919795) : PdfColors.black;
  final outline =
      faded ? const PdfColor.fromInt(0xffa9b0ae) : PdfColors.grey700;
  final labelColor =
      faded ? const PdfColor.fromInt(0xff6b7270) : PdfColors.black;
  final fingerColor =
      faded ? const PdfColor.fromInt(0xff294b42) : PdfColors.white;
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
                    ? blackKey
                    : PdfColors.white,
            border: pw.Border.all(
                width: 0.35,
                color: pressed && black ? PdfColors.white : outline)),
        child: pressed
            ? pw.Text(finger?.toString() ?? '+',
                style:
                    pw.TextStyle(font: font, fontSize: 7, color: fingerColor))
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
        pw.Text(entry.harmony!,
            style: pw.TextStyle(font: font, fontSize: 10, color: labelColor)),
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
                        style: pw.TextStyle(
                            font: font, fontSize: 6, color: labelColor))),
            ])),
        if (bass != null) bass,
      ]));
}
