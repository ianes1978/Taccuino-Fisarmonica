import 'dart:async';
import 'dart:math' as math;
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
  final _text = TextEditingController();
  final _textFocus = FocusNode();
  final _scroll = ScrollController();
  int? _editIndex;
  int? _pageHint;
  bool _inserting = false;
  bool _invalid = false;
  String _original = '';
  Entry? _source;
  bool get _writing => _editIndex != null;
  bool get _draftChanged => _writing && _text.text != _original;
  final _hover = ValueNotifier<Object?>(null);

  String get _writeLabel => switch (resolveLanguageCode(widget.state.uiLang)) {
    'it' => 'Scrivi nota o blocco', 'pt' => 'Escrever nota ou bloco', _ => 'Write note or group',
  };

  void _write({int? replace, int? insert, String initial = '',
      bool atStart = false, int? page}) {
    final state = widget.state;
    if (_writing && !_finish()) return;
    if (state.isPlaying) state.stopPlayback();
    final index = replace ?? insert ?? ((state.targetIndex ?? -1) + 1);
    if (index < 0 || index > state.sequence.length ||
        (replace != null && index == state.sequence.length)) return;
    final entry = replace == null ? null : state.sequence[index];
    if (entry?.isBass == true) return;
    if (entry != null && (state.selected != index || state.bassMode)) {
      if (state.bassMode) state.toggleBassMode();
      state.selectEntry(index);
    }
    final value = entry == null ? initial :
        (entry.label ?? formatEntry(entry, italian: state.italian));
    final closing = entry == null ? ScoreDelimiterFormatter.pairs[value] : null;
    setState(() {
      _editIndex = index;
      _inserting = entry == null;
      _pageHint = page;
      _source = entry ?? (index < state.sequence.length ? state.sequence[index] : null);
      _original = entry == null ? '' : value;
      _invalid = false;
      _text.value = TextEditingValue(text: value + (closing ?? ''),
        selection: TextSelection.collapsed(offset: atStart ? 0 : value.length));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _writing) {
        _textFocus.requestFocus();
        _reveal();
      }
    });
  }

  bool _finish({bool discard = false}) {
    final index = _editIndex;
    if (index == null) return true;
    final state = widget.state;
    final stillAtCursor = index < state.sequence.length
        ? identical(state.sequence[index], _source)
        : _inserting && _source == null && index == state.sequence.length;
    if (!discard && _draftChanged && stillAtCursor) {
      final entry = parseScoreEntry(_text.text);
      final title = !_inserting && _source?.isText == true;
      if (entry == null && !title && _text.text.trim().isNotEmpty) {
        setState(() => _invalid = true);
        _textFocus.requestFocus();
        return false;
      }
      if (!_inserting && _text.text.trim().isEmpty) {
        state.removeScoreEntry(index);
      } else if (title) {
        state.editTextEntry(index, _text.text);
      } else if (entry != null && (_inserting ||
          formatEntry(entry, italian: false) != formatEntry(_source!, italian: false))) {
        state.writeScoreEntry(entry, insertIndex: _inserting ? index : null,
          replaceIndex: _inserting ? null : index);
      }
    }
    setState(() { _editIndex = null; _invalid = false; _source = null; });
    _scoreFocus.requestFocus();
    return true;
  }

  void _step(int direction, {bool enter = false}) {
    final index = _editIndex!;
    final wasGap = _inserting;
    final inserted = wasGap && _text.text.trim().isNotEmpty;
    final removed = !wasGap && _text.text.trim().isEmpty;
    final page = _pageHint;
    if (!_finish()) return;
    final count = widget.state.sequence.length;
    if (!wasGap || enter) {
      final advance = !removed && (enter ? (!wasGap || inserted) : direction > 0);
      final next = index + (advance ? 1 : 0);
      _write(insert: next.clamp(0, count), page: page);
    } else {
      final next = direction < 0 ? index - 1 : index + (inserted ? 1 : 0);
      if (next >= 0 && next < count && !widget.state.sequence[next].isBass) {
        _write(replace: next, atStart: direction > 0);
      } else {
        _write(insert: next.clamp(0, count), page: page);
      }
    }
  }

  KeyEventResult _sheetKey(FocusNode node, KeyEvent event) {
    if (_writing) {
      if (!(event is KeyDownEvent || event is KeyRepeatEvent) ||
          !_textFocus.hasFocus) return KeyEventResult.ignored;
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.escape) {
        _finish(discard: true);
        return KeyEventResult.handled;
      }
      final keys = HardwareKeyboard.instance;
      if (keys.isShiftPressed || keys.isControlPressed || keys.isAltPressed ||
          keys.isMetaPressed || !_text.selection.isCollapsed ||
          !_text.value.composing.isCollapsed) return KeyEventResult.ignored;
      final pos = _text.selection.extentOffset;
      if (key == LogicalKeyboardKey.arrowLeft && pos == 0 ||
          key == LogicalKeyboardKey.arrowRight && pos == _text.text.length) {
        _step(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
        _vertical(key == LogicalKeyboardKey.arrowUp ? -1 : 1);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowRight)) {
      final i = widget.state.targetIndex;
      _write(replace: i, atStart: event.logicalKey == LogicalKeyboardKey.arrowRight);
      return KeyEventResult.handled;
    }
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

  ({int page, Rect rect}) _anchor() {
    final index = _editIndex;
    final region = _regions.where((r) => !r.bass && r.index == index).firstOrNull;
    Rect rect(ScoreRegion r) => Rect.fromLTWH(r.x, r.y, r.w, r.h);
    if (!_inserting && region != null) return (page: region.page, rect: rect(region));
    final pages = <int>{if (_pageHint != null) _pageHint!, if (region != null) region.page,
      if (_regions.isNotEmpty) _regions.last.page};
    for (final page in pages) {
      final gap = scoreGaps(_regions.where((r) => r.page == page))
          .where((g) => g.index == index).firstOrNull;
      if (gap != null) return (page: page, rect: gap.rect);
    }
    return (page: 0, rect: const Rect.fromLTWH(.054, .045, .02, .024));
  }

  ({Rect rect, double scale}) _fieldGeometry(double width) {
    final columns = width >= 1100 ? 2 : 1;
    final w = (width - 20 - (columns - 1) * 12) / columns;
    final h = w * PdfPageFormat.a4.height / PdfPageFormat.a4.width;
    final anchor = _anchor();
    final r = anchor.rect;
    return (rect: Rect.fromLTWH(10 + (anchor.page % columns) * (w + 12) + r.left * w,
        10 + (anchor.page ~/ columns) * (h + 12) + r.top * h,
        r.width * w, r.height * h), scale: w / PdfPageFormat.a4.width);
  }

  void _reveal() {
    final sheet = _sheet.currentContext?.findRenderObject() as RenderBox?;
    if (!_writing || !_scroll.hasClients || sheet == null) return;
    final r = _fieldGeometry(sheet.size.width).rect;
    final y = _scroll.offset;
    if (r.top < y || r.bottom + 10 > y + sheet.size.height) {
      _scroll.jumpTo((r.center.dy - sheet.size.height / 2)
          .clamp(0.0, _scroll.position.maxScrollExtent));
    }
  }

  void _vertical(int direction) {
    final anchor = _anchor();
    ScoreRegion? nearest;
    var bestRow = double.infinity;
    var bestX = double.infinity;
    for (final r in _regions.where((r) => !r.bass)) {
      final dy = (r.page - anchor.page + r.y + r.h / 2 - anchor.rect.center.dy) * direction;
      if (dy < anchor.rect.height / 2) continue;
      final dx = (r.x + r.w / 2 - anchor.rect.center.dx).abs();
      if (dy < bestRow - .004 || ((dy - bestRow).abs() < .004 && dx < bestX)) {
        bestRow = dy;
        bestX = dx;
        nearest = r;
      }
    }
    if (nearest == null || nearest.index >= widget.state.sequence.length) return;
    final target = widget.state.sequence[nearest.index];
    if (!_finish()) return;
    final index = widget.state.sequence.indexOf(target);
    if (index >= 0) _write(replace: index, atStart: true);
  }

  Widget _inlineField(BoxConstraints pane) {
    final geometry = _fieldGeometry(pane.maxWidth);
    final r = geometry.rect;
    final font = (12 * geometry.scale).clamp(12.0, 30.0);
    final width = math.min(pane.maxWidth - 12, math.max(r.width,
        (_text.text.length + 1) * font * .62 + 8));
    final left = r.left.clamp(0.0, math.max(0.0, pane.maxWidth - width - 4)).toDouble();
    return Positioned(left: left, width: width,
      top: r.top - (_scroll.hasClients ? _scroll.offset : 0),
      child: ScoreEntryEditor(controller: _text, focus: _textFocus, size: font,
        invalid: _invalid, onChange: (_) => setState(() => _invalid = false),
        onSubmit: () => _step(1, enter: true), onOutside: () => _finish()));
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
        if (_writing) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _reveal(); });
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
    if (action == 'write') _write(replace: hit.index);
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
            onTap: () {
              _scoreFocus.requestFocus();
              _select(hit);
            },
            onDoubleTap: !hit.bass && state.sequence[hit.index].midis.isNotEmpty
                ? () {
                    _select(hit);
                    _write(replace: hit.index);
                  } : null,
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
            onEnter: (_) => _hover.value = gap,
            onExit: (_) { if (!_writing && _hover.value == gap) _hover.value = null; },
            child: GestureDetector(behavior: HitTestBehavior.opaque,
              onTapUp: (e) {
                _hover.value = gap;
                _write(insert: gap.index, page: index);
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
    _text.dispose();
    _textFocus.dispose();
    _scroll.dispose();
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
            Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
            IconButton(icon: const Icon(Icons.edit_note), tooltip: _writeLabel,
              onPressed: () => _write()),
            if (widget.state.hasUnsavedChanges || _draftChanged)
              Text(widget.state.tr.unsaved, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Palette.brass)),
            IconButton(icon: const Icon(Icons.undo),
              tooltip: '${state.tr.undo} (Ctrl+Z)',
              onPressed: state.canUndo ? state.undo : null),
            IconButton(icon: const Icon(Icons.redo),
              tooltip: '${state.tr.redo} (Ctrl+Y)',
              onPressed: state.canRedo ? state.redo : null),
            TextButton.icon(onPressed: widget.state.hasUnsavedChanges || _draftChanged ? () { if (_finish()) widget.onSave(); } : null,
              icon: const Icon(Icons.save_outlined), label: Text(widget.state.tr.save)),
            TextButton(onPressed: !_draftChanged && widget.state.isEmpty && widget.state.loadedName == null
                ? null : () { if (_finish()) widget.onSaveAs(); }, child: Text(widget.state.tr.menuSaveAs)),
          ])),
        Expanded(child: Focus(focusNode: _scoreFocus, autofocus: true, onKeyEvent: _sheetKey,
          child: LayoutBuilder(key: _sheet, builder: (context, pane) {
            return AnimatedBuilder(animation: _scroll, builder: (_, __) => Stack(
              fit: StackFit.expand, children: [
                if (state.isEmpty)
                  GestureDetector(behavior: HitTestBehavior.opaque,
                    onTap: () => _write(insert: 0),
                    child: ColoredBox(color: Colors.white, child: _writing ? const SizedBox()
                      : Center(child: Text(_writeLabel, style: const TextStyle(color: Colors.black54)))))
                else if (_failed) Center(child: Text(state.tr.pdfExportFailed))
                else if (_pages.isEmpty) const Center(child: CircularProgressIndicator())
                else GridView.builder(controller: _scroll, padding: const EdgeInsets.all(10),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: pane.maxWidth >= 1100 ? 2 : 1,
                    childAspectRatio: PdfPageFormat.a4.width / PdfPageFormat.a4.height,
                    mainAxisSpacing: 12, crossAxisSpacing: 12),
                  itemCount: _pages.length, itemBuilder: (_, index) => _page(index)),
                if (_writing) _inlineField(pane),
              ]));
          }))),
      ])),
    ])));
  });
}
