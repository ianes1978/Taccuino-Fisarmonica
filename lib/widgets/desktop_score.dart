import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../l10n/strings.dart';
import '../models/entry.dart';
import '../services/song_pdf.dart';
import '../state/app_state.dart';
import '../theme.dart';

typedef _Document = ({
  List<Entry> melody, List<Entry> bass, String title, bool italian, String language
});

Future<Uint8List> _render(_Document song) => buildSongPdf(
  entries: song.melody, bassEntries: song.bass, heading: song.title,
  italian: song.italian, language: song.language,
);

class DesktopScore extends StatefulWidget {
  final Widget editor;
  final AppState state;
  final int revision;
  final String title;
  const DesktopScore({super.key, required this.editor, required this.state,
    required this.revision, required this.title});

  @override
  State<DesktopScore> createState() => _DesktopScoreState();
}

class _DesktopScoreState extends State<DesktopScore> {
  double _editorFraction = .46;
  Timer? _refresh;
  late LayoutCallback _document;

  LayoutCallback _snapshot() {
    final state = widget.state;
    final song = (melody: state.sequence, bass: state.bassSeq,
      title: widget.title, italian: state.italian,
      language: resolveLanguageCode(state.uiLang));
    Future<Uint8List>? bytes;
    return (_) => bytes ??= compute(_render, song);
  }

  @override
  void initState() {
    super.initState();
    _document = _snapshot();
  }

  @override
  void didUpdateWidget(DesktopScore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision == oldWidget.revision && widget.title == oldWidget.title) return;
    _refresh?.cancel();
    _refresh = Timer(const Duration(milliseconds: 180), () {
      setState(() => _document = _snapshot());
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final width = box.maxWidth;
    final editorWidth = (width * _editorFraction).clamp(470.0, width - 330);
    return Row(children: [
      SizedBox(width: editorWidth, child: widget.editor),
      MouseRegion(cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (event) => setState(() {
            _editorFraction = (editorWidth + event.delta.dx)
                .clamp(470.0, width - 330) / width;
          }),
          child: const SizedBox(width: 12, height: double.infinity,
            child: VerticalDivider(width: 12, color: Palette.brassDim)),
        ),
      ),
      Expanded(child: widget.state.isEmpty
          ? Center(child: Text(widget.state.tr.emptyHint, textAlign: TextAlign.center))
          : PdfPreview.builder(
              initialPageFormat: PdfPageFormat.a4,
              build: _document,
              useActions: false,
              dpi: 144,
              pagesBuilder: (context, pages) => LayoutBuilder(builder: (context, pane) {
                final columns = pane.maxWidth >= 1100 ? 2 : 1;
                return GridView.builder(
                  primary: false,
                  padding: const EdgeInsets.all(10),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns, childAspectRatio: 210 / 297,
                    mainAxisSpacing: 12, crossAxisSpacing: 12,
                  ),
                  itemCount: pages.length,
                  itemBuilder: (_, index) => ColoredBox(color: Colors.white,
                    child: Image(image: pages[index].image, fit: BoxFit.contain,
                      semanticLabel: '${index + 1} / ${pages.length}')),
                );
              }),
            )),
    ]);
  });
}
