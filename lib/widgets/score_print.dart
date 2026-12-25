import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../services/export_service.dart';

/// Le pagine A4 a 144 dpi dell'anteprima, ridotte ad A5, danno circa 204 dpi.
/// L'ultimo foglio dispari mantiene la stessa scala e il lato destro libero.
Future<Uint8List> pairedPages(List<Uint8List> pages) async {
  final doc = pw.Document();
  final format = PdfPageFormat.a4.landscape;
  for (var i = 0; i < pages.length; i += 2) {
    final pair = pages.skip(i).take(2).map(pw.MemoryImage.new).toList();
    doc.addPage(pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Row(children: [
              for (final page in pair)
                pw.SizedBox(
                    width: format.width / 2,
                    height: format.height,
                    child: pw.Image(page, fit: pw.BoxFit.contain)),
            ])));
  }
  return doc.save();
}

class ScorePrint extends StatefulWidget {
  const ScorePrint(
      {super.key,
      required this.pages,
      required this.bytes,
      required this.title,
      required this.language});

  final List<Uint8List> pages;
  final Uint8List bytes;
  final String title;
  final String language;

  @override
  State<ScorePrint> createState() => _ScorePrintState();
}

class _ScorePrintState extends State<ScorePrint> {
  bool _pair = false;
  bool _busy = false;
  String? _error;
  Uint8List? _landscape;

  String tr(String it, String en, String pt) => switch (widget.language) {
        'it' => it,
        'pt' => pt,
        _ => en,
      };

  Future<void> _output({required bool print}) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      if (_pair) _landscape ??= await compute(pairedPages, widget.pages);
      if (!mounted) return;
      final bytes = _pair ? _landscape! : widget.bytes;
      if (print) {
        await Printing.layoutPdf(
            name: widget.title,
            dynamicLayout: false,
            format: _pair ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
            onLayout: (_) async => bytes);
      } else {
        await ExportService.savePdf(
            bytes, _pair ? '${widget.title} - 2x1' : widget.title);
      }
    } catch (_) {
      if (mounted)
        setState(() => _error = tr(
            'Operazione non riuscita. Riprova.',
            'Operation failed. Please retry.',
            'Falha na operação. Tente novamente.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _pair ? (widget.pages.length + 1) ~/ 2 : widget.pages.length;
    return Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Row(children: [
                Expanded(
                    child: Text(widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge)),
                Text('A4   ·   ${tr("Fogli", "Sheets", "Folhas")}  $count'),
                IconButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close)),
              ]),
              Expanded(
                  child: ColoredBox(
                      color: const Color(0xff171416),
                      child: LayoutBuilder(
                          builder: (context, box) => ListView.builder(
                              key: ValueKey(_pair),
                              itemCount: count,
                              itemBuilder: (_, i) {
                                final height = (box.maxHeight - 20)
                                    .clamp(1.0, double.infinity);
                                final ratio = PdfPageFormat.a4.width /
                                    PdfPageFormat.a4.height;
                                return Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    child: SizedBox(
                                        height: height,
                                        child: FittedBox(
                                            fit: BoxFit.contain,
                                            child: ColoredBox(
                                                color: Colors.white,
                                                child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      for (final index in (_pair
                                                          ? [i * 2, i * 2 + 1]
                                                          : [i]))
                                                        SizedBox(
                                                            width:
                                                                height * ratio,
                                                            height: height,
                                                            child: index <
                                                                    widget.pages
                                                                        .length
                                                                ? Image.memory(
                                                                    widget.pages[
                                                                        index])
                                                                : null),
                                                    ])))));
                              })))),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) Text(_error!),
              const SizedBox(height: 12),
              Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  children: [
                    SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                              value: false,
                              icon: const Icon(Icons.crop_portrait),
                              label:
                                  Text(tr('1 pagina', '1 page', '1 página'))),
                          ButtonSegment(
                              value: true,
                              icon: const Icon(Icons.menu_book),
                              label: Text(tr('2 per foglio', '2 per sheet',
                                  '2 por folha'))),
                        ],
                        selected: {_pair},
                        onSelectionChanged: _busy
                            ? null
                            : (v) => setState(() => _pair = v.single)),
                    TextButton.icon(
                        icon: const Icon(Icons.picture_as_pdf_outlined),
                        onPressed: _busy ? null : () => _output(print: false),
                        label: Text(tr('Salva PDF', 'Save PDF', 'Salvar PDF'))),
                    FilledButton.icon(
                        icon: const Icon(Icons.print_outlined),
                        onPressed: _busy ? null : () => _output(print: true),
                        label: Text(tr('Stampa', 'Print', 'Imprimir'))),
                  ]),
            ])));
  }
}
