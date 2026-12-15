import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../l10n/strings.dart';
import '../models/entry.dart';
import '../models/notation.dart';
import 'text_prompt.dart';
import 'score_entry_editor.dart';
import 'score_gaps.dart';
import '../services/song_pdf.dart';
import '../state/app_state.dart';
import '../theme.dart';

typedef _Document = ({
  List<Entry> melody, List<Entry> bass, String title, bool italian, String language
});

typedef _Rendered = ({Uint8List bytes, List<ScoreRegion> regions});
Future<_Rendered> _render(_Document song) async {
  final regions = <ScoreRegion>[];
  final bytes = await buildSongPdf(entries: song.melody, bassEntries: song.bass,
      heading: song.title, italian: song.italian, language: song.language, regions: regions);
  return (bytes: bytes, regions: regions);
}

class DesktopScore extends StatefulWidget {
  final Widget editor;
  final AppState state;
  final int revision;
  final String title;
  final VoidCallback onSave;
  final VoidCallback onSaveAs;
  const DesktopScore({super.key, required this.editor, required this.state,
    required this.revision, required this.title, required this.onSave, required this.onSaveAs});

  @override
  State<DesktopScore> createState() => _DesktopScoreState();
}

class _DesktopScoreState extends State<DesktopScore> {
  double _editorFraction = .46;
  Timer? _refresh;
  List<Uint8List> _pages = [];
  List<ScoreRegion> _regions = [];
  int _generation = 0;
  bool _ready = false;
  bool _failed = false;
  final _scoreFocus = FocusNode();
  final _sheet = GlobalKey();
  Offset? _cursor;
  bool _writing = false;
  final _hover = ValueNotifier<Object?>(null);

  String get _writeLabel => switch (resolveLanguageCode(widget.state.uiLang)) {
    'it' => 'Scrivi nota o blocco', 'pt' => 'Escrever nota ou bloco', _ => 'Write note or group',
  };

  Future<void> _write({int? replace, int? insert, String initial = '', Offset? at}) async {
    if (_writing) return;
    final state = widget.state;
    final box = _sheet.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final location = at ?? _cursor ?? box.localToGlobal(const Offset(16, 18));
    if (state.isPlaying) state.stopPlayback();
    final previous = replace == null ? null : state.sequence[replace];
    _writing = true;
    try {
      final entry = await showDialog<Entry>(context: context, barrierColor: Colors.transparent,
        builder: (_) => ScoreEntryEditor(position: location,
          initial: previous == null ? initial : formatEntry(previous, italian: state.italian),
          language: resolveLanguageCode(state.uiLang), cancel: state.tr.cancel));
      if (!mounted) return;
      _scoreFocus.requestFocus();
      if (entry != null && (previous == null ||
          formatEntry(entry, italian: false) != formatEntry(previous, italian: false))) {
        state.writeScoreEntry(entry, replaceIndex: replace, insertIndex: insert);
      }
    } finally {
      _writing = false;
      if (mounted) _hover.value = null;
    }
  }

  KeyEventResult _sheetKey(FocusNode node, KeyEvent event) {
    final char = event.character;
    if (event is! KeyDownEvent || char == null ||
        !RegExp(r'^[a-glrsm\[{]$', caseSensitive: false).hasMatch(char)) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final bracket = char == '[' || char == '{';
    if (keys.isMetaPressed || ((!bracket || !keys.isAltPressed) && keys.isControlPressed)) {
      return KeyEventResult.ignored;
    }
    final target = _hover.value;
    _write(initial: char, insert: target is ScoreGap ? target.index : null);
    return KeyEventResult.handled;
  }

  void _schedule() {
    final generation = ++_generation;
    _hover.value = null;
    _refresh?.cancel();
    _ready = false;
    _failed = false;
    if (widget.state.isEmpty) {
      _pages = [];
      _regions = [];
      return;
    }
    _refresh = Timer(const Duration(milliseconds: 150), () async {
      final state = widget.state;
      try {
        final result = await compute(_render, (melody: state.sequence, bass: state.bassSeq,
          title: widget.title, italian: state.italian, language: resolveLanguageCode(state.uiLang)));
        if (!mounted || generation != _generation) return;
        final pages = <Uint8List>[];
        await for (final page in Printing.raster(result.bytes, dpi: 144)) {
          if (!mounted || generation != _generation) return;
          pages.add(await page.toPng());
        }
        if (!mounted || generation != _generation) return;
        setState(() {
          _pages = pages;
          _regions = result.regions;
          _ready = true;
        });
      } catch (_) {
        if (mounted && generation == _generation) setState(() => _failed = true);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(DesktopScore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision || widget.title != oldWidget.title) _schedule();
  }

  void _select(ScoreRegion hit) {
    final state = widget.state;
    if (state.isPlaying) state.stopPlayback();
    if (state.bassMode != hit.bass) state.toggleBassMode();
    if (hit.bass) {
      final group = state.bassSeq[hit.index];
      if (group.anchorStart >= 0 && group.anchorStart < state.sequence.length) {
        state.selected = group.anchorStart;
        state.focusMidi = null;
      }
      state.selectBassEntry(hit.index);
    } else {
      state.selectEntry(hit.index);
    }
  }

  Future<void> _edit(ScoreRegion hit, Offset position) async {
    final state = widget.state;
    if (state.isPlaying || state.bassMode != hit.bass ||
        hit.index != (hit.bass ? state.selectedBass : state.selected)) _select(hit);
    final tr = state.tr;
    final entry = state.controlTarget!;
    final generation = _generation;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final lang = resolveLanguageCode(state.uiLang);
    String label(String it, String en, String pt) => lang == 'it' ? it : lang == 'pt' ? pt : en;
    final midi = state.effectiveFocusMidi;
    final action = await showMenu<String>(context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        if (entry.isText) PopupMenuItem(value: 'text', child: Text(tr.editText)),
        if (entry.midis.isNotEmpty) ...[
          PopupMenuItem(value: 'write', child: Text(_writeLabel)),
          for (final note in entry.midis.toSet())
            if (entry.midis.length > 1) CheckedPopupMenuItem(value: 'focus:$note',
              checked: midi == note, child: Text(noteLabel(note, italian: state.italian))),
          for (final delta in [-1, 1])
            PopupMenuItem(value: 'pitch:$delta',
              enabled: midi != null && midi + delta >= kLowMidi && midi + delta <= kHighMidi &&
                  (entry.run || !entry.midis.contains(midi + delta)),
              child: Text('${label("Semitono", "Semitone", "Semitom")} ${delta > 0 ? "+1" : "−1"}')),
          PopupMenuItem(value: 'longer', child: Text(tr.moreDuration)),
          PopupMenuItem(value: 'shorter', child: Text(tr.lessDuration)),
        ],
        if (hit.bass && entry.basses.length > 1)
          for (var i = 0; i < entry.basses.length; i++)
            PopupMenuItem(value: 'bass:$i', child: Text('${i + 1} · ${bassLabel(entry.basses[i], italian: state.italian)}')),
        PopupMenuItem(value: 'delete', child: Text(tr.deleteEntry)),
      ]);
    if (!mounted || action == null || generation != _generation) return;
    if (action == 'write') await _write(replace: hit.index, at: position);
    if (action.startsWith('pitch:')) state.transposeFocusedNote(int.parse(action.substring(6)));
    if (action.startsWith('focus:')) state.focusNoteInEntry(hit.index, int.parse(action.substring(6)));
    if (action.startsWith('bass:')) state.focusBassInEntry(hit.index, int.parse(action.substring(5)));
    if (action == 'longer') state.incLen();
    if (action == 'shorter') state.decLen();
    if (action == 'delete') state.deleteTarget();
    if (action == 'text') {
      final value = await promptText(context, heading: tr.editText, hint: tr.sectionTextHint,
        initial: entry.label ?? '', confirm: tr.save, cancel: tr.cancel);
      if (mounted && value != null && generation == _generation) state.editTextEntry(hit.index, value);
    }
  }

  Widget _page(int index) => LayoutBuilder(builder: (context, box) {
    final state = widget.state;
    final pageRegions = _regions.where((r) => r.page == index);
    return ColoredBox(color: Colors.white, child: Stack(fit: StackFit.expand, children: [
      Image.memory(_pages[index], fit: BoxFit.fill, gaplessPlayback: true),
      if (_ready) for (final hit in pageRegions)
        Positioned(left: hit.x * box.maxWidth, top: hit.y * box.maxHeight,
          width: hit.w * box.maxWidth, height: hit.h * box.maxHeight,
          child: MouseRegion(cursor: SystemMouseCursors.click,
            onEnter: (_) => _hover.value = hit,
            onExit: (_) { if (!_writing && _hover.value == hit) _hover.value = null; },
            child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (event) => _cursor = event.globalPosition,
            onTap: () {
              _scoreFocus.requestFocus();
              _select(hit);
            },
            onDoubleTap: !hit.bass && state.sequence[hit.index].midis.isNotEmpty
                ? () {
                    _select(hit);
                    _write(replace: hit.index, at: _cursor);
                  } : null,
            onDoubleTapDown: (event) => _cursor = event.globalPosition,
            onSecondaryTapUp: (e) => _edit(hit, e.globalPosition),
            onLongPressStart: (e) => _edit(hit, e.globalPosition),
            child: ValueListenableBuilder<Object?>(valueListenable: _hover,
              builder: (_, target, child) => DecoratedBox(decoration: BoxDecoration(
                color: target == hit ? const Color(0x40F5BB4C) :
                    (hit.bass == state.bassMode && hit.index == (hit.bass ? state.selectedBass : state.selected))
                        ? const Color(0x558EB3E6) : Colors.transparent,
                borderRadius: BorderRadius.circular(3),
                border: target == hit ? Border.all(color: const Color(0xFF986000), width: 1.5) : null,
              ))),
          ))),
      if (_ready) for (final gap in scoreGaps(pageRegions))
        Positioned(left: gap.rect.left * box.maxWidth, top: gap.rect.top * box.maxHeight,
          width: gap.rect.width * box.maxWidth, height: gap.rect.height * box.maxHeight,
          child: MouseRegion(cursor: SystemMouseCursors.text,
            onEnter: (e) { _cursor = e.position; _hover.value = gap; },
            onExit: (_) { if (!_writing && _hover.value == gap) _hover.value = null; },
            child: GestureDetector(behavior: HitTestBehavior.opaque,
              onTapUp: (e) {
                _cursor = e.globalPosition;
                _hover.value = gap;
                _write(insert: gap.index, at: e.globalPosition);
              },
              child: ValueListenableBuilder<Object?>(valueListenable: _hover,
                builder: (_, target, child) => target == gap
                    ? Center(child: Container(width: 3, height: double.infinity,
                        decoration: BoxDecoration(color: const Color(0xFF006AC1),
                          borderRadius: BorderRadius.circular(1.5))))
                    : const SizedBox.expand()),
            ))),
    ]));
  });

  @override
  void dispose() {
    _hover.dispose();
    _scoreFocus.dispose();
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final width = box.maxWidth;
    final editorWidth = (width * _editorFraction).clamp(470.0, width - 330);
    final state = widget.state;
    return CallbackShortcuts(bindings: {
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true): state.undo,
      const SingleActivator(LogicalKeyboardKey.keyY, control: true): state.redo,
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): state.redo,
    }, child: Focus(child: Row(children: [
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
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 6, 8, 4),
          child: Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(widget.title, style: display(size: 17)),
            IconButton(icon: const Icon(Icons.edit_note), tooltip: _writeLabel,
              onPressed: () => _write()),
            if (widget.state.hasUnsavedChanges)
              Text(widget.state.tr.unsaved, style: mono(size: 12, color: Palette.brass)),
            IconButton(icon: const Icon(Icons.undo),
              tooltip: '${state.tr.undo} (Ctrl+Z)',
              onPressed: state.canUndo ? state.undo : null),
            IconButton(icon: const Icon(Icons.redo),
              tooltip: '${state.tr.redo} (Ctrl+Y)',
              onPressed: state.canRedo ? state.redo : null),
            TextButton.icon(onPressed: widget.state.hasUnsavedChanges ? widget.onSave : null,
              icon: const Icon(Icons.save_outlined), label: Text(widget.state.tr.save)),
            TextButton(onPressed: widget.state.isEmpty && widget.state.loadedName == null
                ? null : widget.onSaveAs, child: Text(widget.state.tr.menuSaveAs)),
          ])),
        Expanded(child: Focus(focusNode: _scoreFocus, autofocus: true, onKeyEvent: _sheetKey,
          child: GestureDetector(key: _sheet, behavior: HitTestBehavior.opaque,
            onTapUp: (event) {
              _cursor = event.globalPosition;
              _scoreFocus.requestFocus();
              if (widget.state.isEmpty) _write(at: _cursor);
            }, child: widget.state.isEmpty
          ? Center(child: Text(_writeLabel, textAlign: TextAlign.center))
          : _failed ? Center(child: Text(widget.state.tr.pdfExportFailed))
          : _pages.isEmpty ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(builder: (context, pane) => GridView.builder(
              padding: const EdgeInsets.all(10),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: pane.maxWidth >= 1100 ? 2 : 1,
                childAspectRatio: PdfPageFormat.a4.width / PdfPageFormat.a4.height,
                mainAxisSpacing: 12, crossAxisSpacing: 12),
              itemCount: _pages.length,
              itemBuilder: (_, index) => _page(index)))))),
      ])),
    ])));
  });
}
