import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../chord_flow/arrangement.dart';
import 'chord_flow_dialog.dart';
import '../l10n/strings.dart';
import '../models/entry.dart';
import '../models/notation.dart';
import 'text_prompt.dart';
import 'score_entry_editor.dart';
import 'score_gaps.dart';
import 'score_print.dart';
import 'new_score.dart';
import 'bass_board.dart';
import '../services/song_pdf.dart';
import '../state/app_state.dart';
import '../theme.dart';

typedef _Document = ({
  List<Entry> melody, List<Entry> bass, String title, bool italian, String language,
  VocalLayout vocalLayout, BassGuide bassGuide
});

typedef _Rendered = ({Uint8List bytes, List<ScoreRegion> regions, List<ScoreRegion> diagrams,
  List<ScoreRegion> bassDiagrams});
Future<_Rendered> _render(_Document song) async {
  final regions = <ScoreRegion>[];
  final diagrams = <ScoreRegion>[];
  final bassDiagrams = <ScoreRegion>[];
  final bytes = await buildSongPdf(entries: song.melody, bassEntries: song.bass,
      vocalLayout:song.vocalLayout, diagramRegions:diagrams,
      bassGuide:song.bassGuide, bassDiagramRegions:bassDiagrams,
      heading: song.title, italian: song.italian, language: song.language, regions: regions);
  return (bytes: bytes, regions: regions, diagrams:diagrams, bassDiagrams:bassDiagrams);
}

class DesktopScore extends StatefulWidget {
  final Widget editor;
  final AppState state;
  final int revision;
  final String title;
  final FutureOr<void> Function() onSave;
  final FutureOr<void> Function() onSaveAs;
  const DesktopScore({super.key, required this.editor, required this.state,
    required this.revision, required this.title, required this.onSave, required this.onSaveAs});

  static bool finishInput(BuildContext context) =>
      context.findAncestorStateOfType<_DesktopScoreState>()?._acceptInput() ?? true;

  @override
  State<DesktopScore> createState() => _DesktopScoreState();
}

class _DesktopScoreState extends State<DesktopScore> {
  double _editorFraction = .46;
  Timer? _refresh;
  List<Uint8List> _pages = [];
  Uint8List? _pdf;
  int? _printRevision;
  List<ScoreRegion> _regions = [];
  List<ScoreRegion> _diagrams = [];
  List<ScoreRegion> _bassDiagrams = [];
  ({ScoreRegion hit, int index, int count, int span, int revision})? _guideEdit;
  bool _usedBassButtons = false;
  bool _flatBassButtons = false;
  bool _wholeBlock = true;
  bool _scoreOnly = false;
  int? _columnChoice;

  int _maxColumns(double width) => (width / 175).floor().clamp(1, 8);
  int _columns(double width) =>
      (_columnChoice ?? (width / 550).floor()).clamp(1, _maxColumns(width));

  double _rowExtent(double width) {
    final columns = _columns(width);
    final w = (width - 20 - (columns - 1) * 12) / columns;
    return w * PdfPageFormat.a4.height / PdfPageFormat.a4.width + 12;
  }

  int _firstPage(double width) {
    if (_pages.isEmpty || !_scroll.hasClients) return 0;
    final row = ((_scroll.offset + 2) / _rowExtent(width)).floor();
    return (row * _columns(width)).clamp(0, _pages.length - 1);
  }

  void _goToPage(int page) {
    final box = _sheet.currentContext?.findRenderObject() as RenderBox?;
    if (!mounted || !_scroll.hasClients || box == null || _pages.isEmpty) return;
    final width = box.size.width;
    final row = page.clamp(0, _pages.length - 1) ~/ _columns(width);
    _scroll.jumpTo((row * _rowExtent(width)).clamp(0.0, _scroll.position.maxScrollExtent));
  }

  void _resizeView(double width, VoidCallback change) {
    final page = _firstPage(width);
    setState(change);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _goToPage(page);
      if (_writing) _reveal();
    });
  }
  int _generation = 0;
  bool _ready = false;
  bool _failed = false;
  final _scoreFocus = FocusNode();
  final _bassText = TextEditingController();
  final _bassFocus = FocusNode();
  bool _bassInvalid = false;
  (int, int)? _inputRange;
  String _originalBass = '';
  int _suggestion = 0;
  bool get _bassInput => !_writing && (_guideEdit != null ||
      (widget.state.bassMode && widget.state.hasBassRange));
  bool get _bassDraft => _bassInput && (_bassText.text.trim() != _originalBass ||
      (_guideEdit != null && _usedBassButtons));

  void _buttonDraft(String text, int caret) {
    _bassText.value = TextEditingValue(text: text,
        selection: TextSelection.collapsed(offset: caret));
    setState(() {
      _usedBassButtons = true;
      _bassInvalid = false;
      _suggestion = 0;
    });
    _bassFocus.requestFocus();
  }

  void _pressGuideBass(int code) {
    final guide = _guideEdit;
    if (guide == null || guide.revision != widget.state.documentRevision) return;
    widget.state.onBassTap(code, previewOnly: true);
    final label = bassLabel(code, italian: widget.state.italian, flat: _flatBassButtons);
    final text = _bassText.text;
    final selection = _bassText.selection;
    var start = selection.isValid ? selection.start : text.length;
    var end = selection.isValid ? selection.end : text.length;
    // Nel mezzo di una sigla sostituisci il bottone intero, senza
    // separare l'alterazione o la qualità dell'accordo dalla nota.
    if (start != end || (start > 0 && end < text.length &&
        text[start - 1].trim().isNotEmpty && text[end].trim().isNotEmpty)) {
      while (start > 0 && text[start - 1].trim().isNotEmpty) { start--; }
      while (end < text.length && text[end].trim().isNotEmpty) { end++; }
    }
    final before = text.substring(0, start).trimRight();
    final after = text.substring(end).trimLeft();
    final prefix = before.isEmpty ? '$label ' : '$before $label ';
    _buttonDraft(prefix + after, prefix.length);
  }

  void _removeLastGuideBass() {
    final text = _bassText.text.trimRight().replaceFirst(RegExp(r'\S+$'), '');
    _buttonDraft(text, text.length);
  }

  ({int start, int end, List<String> items}) _bassSuggestions() {
    final value = _bassText.value;
    if (!value.selection.isValid || !value.composing.isCollapsed) {
      return (start: 0, end: 0, items: const <String>[]);
    }
    final caret = value.selection.end;
    var start = value.selection.start, end = caret;
    while (start > 0 && value.text[start - 1].trim().isNotEmpty) { start--; }
    while (end < value.text.length && value.text[end].trim().isNotEmpty) { end++; }
    final items = bassCompletions(value.text.substring(start, caret), italian: widget.state.italian);
    return (start: start, end: end, items: items);
  }

  void _completeBass(String label) {
    final token = _bassSuggestions();
    final text = _bassText.text;
    final tail = token.end == text.length ? ' ' : '';
    _bassText.value = TextEditingValue(text: text.replaceRange(token.start, token.end, label + tail),
      selection: TextSelection.collapsed(offset: token.start + label.length + 1));
    setState(() { _bassInvalid = false; _suggestion = 0; });
    _bassFocus.requestFocus();
  }

  bool _acceptInput() => _applyBass(finish: true) && _finish();

  Future<void> _newScore() async {
    if (!_acceptInput()) return;
    final opened = await requestNewScore(context, widget.state, widget.onSave, widget.onSaveAs);
    if (!opened || !mounted) return;
    _scoreFocus.requestFocus();
  }

  void _editGuide(ScoreRegion hit) {
    final state = widget.state;
    if (!_ready || !_acceptInput() || state.documentRevision != widget.revision) return;
    final targets = state.vocalBassTargets(hit.index);
    final selected = state.selected;
    final index = selected != null && targets.contains(selected) ? selected : hit.index;
    final hint = state.vocalHintAt(index);
    if (hint == null) return;
    if (state.isPlaying) state.stopPlayback();
    if (state.bassMode) state.toggleBassMode();
    if (state.selected != index) state.selectEntry(index);
    setState(() {
      _guideEdit = (hit: hit, index: index, count: targets.length,
          span: hint.pattern.anchorSpan, revision: state.documentRevision);
      _wholeBlock = true;
      _usedBassButtons = false;
      _flatBassButtons = hint.pattern.flats.isNotEmpty ||
          (state.sequence[index].harmony?.contains(RegExp(r'[A-G][b♭]')) ?? false);
      _inputRange = null;
      _originalBass = formatBassPattern(hint.pattern, italian: state.italian);
      _bassText.value = TextEditingValue(text: _originalBass,
          selection: TextSelection(baseOffset: hint.written ? _originalBass.length : 0,
              extentOffset: _originalBass.length));
      _bassInvalid = false;
      _suggestion = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _guideEdit != null) _bassFocus.requestFocus();
    });
  }

  void _cancelBass() {
    _usedBassButtons = false;
    _bassText.text = _originalBass;
    _applyBass(finish: true);
  }

  bool _applyBass({bool finish = false}) {
    if (!_bassInput) return true;
    final guide = _guideEdit;
    if (_bassDraft) {
      final parsed = _bassText.text.trim().isEmpty
          ? (codes: <int>[], flats: <int>{}) : parseBassPattern(_bassText.text);
      final accepted = parsed != null && (guide == null
          ? widget.state.setScoreBassPattern(parsed.codes, flats: parsed.flats)
          : guide.revision == widget.state.documentRevision &&
              widget.state.editVocalBass(guide.index, parsed.codes,
                  flats: parsed.flats, wholeBlock: _wholeBlock));
      if (!accepted) {
        setState(() => _bassInvalid = true);
        _bassFocus.requestFocus();
        return false;
      }
    }
    _originalBass = _bassText.text.trim();
    setState(() {
      _bassInvalid = false;
      _guideEdit = null;
    });
    if (guide != null) {
      _scoreFocus.requestFocus();
    } else if (finish) {
      widget.state.finishScoreBassRange();
      _scoreFocus.requestFocus();
    }
    return true;
  }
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
  int? _bassPointer;
  int _anchorNote = 0, _lastNote = 0;
  Entry? _resizeGroup;
  bool _leftEdge = false;
  Offset? _dragPosition;
  Timer? _edgeScroll;

  void _beginBass(PointerDownEvent e, int note, {Entry? resize, bool left = false}) {
    if (e.buttons != kPrimaryMouseButton || _bassPointer != null || !_finish()) return;
    _scoreFocus.requestFocus();
    setState(() {
      _bassPointer = e.pointer;
      _anchorNote = _lastNote = note;
      _resizeGroup = resize;
      _leftEdge = left;
      _dragPosition = e.position;
    });
    _edgeScroll = Timer.periodic(const Duration(milliseconds: 40), (_) {
      final sheet = _sheet.currentContext?.findRenderObject() as RenderBox?;
      if (sheet == null || !_scroll.hasClients || _dragPosition == null) return;
      final y = sheet.globalToLocal(_dragPosition!).dy;
      final delta = y < 22 ? -10.0 : y > sheet.size.height - 22 ? 10.0 : 0.0;
      if (delta == 0) return;
      final next = (_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent);
      if (next != _scroll.offset) {
        _scroll.jumpTo(next);
        _trackBass(_dragPosition!);
      }
    });
  }

  void _trackBass(Offset position) {
    _dragPosition = position;
    final sheet = _sheet.currentContext?.findRenderObject() as RenderBox?;
    if (sheet == null || _pages.isEmpty || !_ready) return;
    final p = sheet.globalToLocal(position);
    final columns = _columns(sheet.size.width);
    final w = (sheet.size.width - 20 - (columns - 1) * 12) / columns;
    final h = w * PdfPageFormat.a4.height / PdfPageFormat.a4.width;
    final y = p.dy + (_scroll.hasClients ? _scroll.offset : 0) - 10;
    final row = (y / (h + 12)).floor().clamp(0, (_pages.length - 1) ~/ columns);
    final col = ((p.dx - 10) / (w + 12)).floor().clamp(0, columns - 1);
    final page = (row * columns + col).clamp(0, _pages.length - 1);
    final x = p.dx - 10 - (page % columns) * (w + 12);
    final py = y - (page ~/ columns) * (h + 12);
    var nearest = _lastNote;
    var best = double.infinity;
    for (final r in _regions.where((r) => !r.bass && r.page == page)) {
      if (widget.state.sequence[r.index].midis.isEmpty) continue;
      final dx = x - x.clamp(r.x * w, (r.x + r.w) * w);
      final dy = py - (r.y + r.h) * h;
      final distance = dx * dx + dy * dy;
      if (distance < best) { best = distance; nearest = r.index; }
    }
    if (_lastNote != nearest) setState(() => _lastNote = nearest);
  }

  void _endBass({bool cancel = false}) {
    _edgeScroll?.cancel();
    final state = widget.state;
    final resize = _resizeGroup;
    if (!cancel && _ready) {
      if (resize == null) {
        state.beginScoreBassRange(_anchorNote, _lastNote);
      } else if (identical(resize, state.bassTargetEntry)) {
        state.setBassRangeEdge(leftEdge: _leftEdge, index: _lastNote);
      }
    }
    setState(() { _bassPointer = null; _resizeGroup = null; _dragPosition = null; });
  }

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
    final value = entry == null ? initial : entry.isLineBreak ? '' :
        entry.isText ? '# ${entry.label}' : formatEntry(entry, italian: state.italian);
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

  bool _finish({bool discard = false, bool newline = false}) {
    final index = _editIndex;
    if (index == null) return true;
    final state = widget.state;
    final stillAtCursor = index < state.sequence.length
        ? identical(state.sequence[index], _source)
        : _inserting && _source == null && index == state.sequence.length;
    if (!discard && (_draftChanged || newline) && stillAtCursor) {
      final entry = parseScoreEntry(_text.text);
      if (entry == null && _text.text.trim().isNotEmpty) {
        setState(() => _invalid = true);
        _textFocus.requestFocus();
        return false;
      }
      if (newline) {
        final repeatBreak = !_inserting && _source?.isLineBreak == true && entry == null;
        state.writeScoreEntry(entry ?? Entry.text(''),
          insertIndex: repeatBreak ? index + 1 : _inserting ? index : null,
          replaceIndex: _inserting || repeatBreak ? null : index, breakAfter: true);
      } else if (!_inserting && _text.text.trim().isEmpty) {
        state.removeScoreEntry(index);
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

  void _newLine() {
    final state = widget.state;
    if (_writing) {
      if (!_finish(newline: true)) return;
    } else {
      state.writeScoreEntry(Entry.text(''));
    }
    _write(insert: (state.selected ?? -1) + 1);
  }

  KeyEventResult _sheetKey(FocusNode node, KeyEvent event) {
    if (_bassInput) {
      if (event is KeyDownEvent) {
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          _cancelBass();
          return KeyEventResult.handled;
        }
        if (_bassFocus.hasFocus) {
          final items = _bassSuggestions().items;
          final key = event.logicalKey;
          if (items.isNotEmpty && key == LogicalKeyboardKey.tab) {
            _completeBass(items[_suggestion.clamp(0, items.length - 1)]);
            return KeyEventResult.handled;
          }
          if (items.isNotEmpty && (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp)) {
            setState(() => _suggestion = (_suggestion + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) % items.length);
            return KeyEventResult.handled;
          }
        }
        if (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter) {
          _applyBass(finish: true);
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }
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
      if (_inserting && _text.text.isEmpty &&
          (key == LogicalKeyboardKey.backspace || key == LogicalKeyboardKey.delete)) {
        final i = _editIndex! - (key == LogicalKeyboardKey.backspace ? 1 : 0);
        final state = widget.state;
        if (i >= 0 && i < state.sequence.length && state.sequence[i].isLineBreak) {
          _finish(discard: true);
          state.removeScoreEntry(i);
          _write(insert: i);
          return KeyEventResult.handled;
        }
      }
      if (key == LogicalKeyboardKey.space && pos == _text.text.length &&
          !_text.text.startsWith('#') && parseScoreEntry(_text.text) != null) {
        _step(1, enter: true);
        return KeyEventResult.handled;
      }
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
    if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      if (widget.state.bassMode && widget.state.hasBassRange) {
        widget.state.finishScoreBassRange();
      } else {
        _newLine();
      }
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowRight)) {
      final i = widget.state.targetIndex;
      _write(replace: i, atStart: event.logicalKey == LogicalKeyboardKey.arrowRight);
      return KeyEventResult.handled;
    }
    final char = event.character;
    if (event is! KeyDownEvent || char == null ||
        !RegExp(r'^[a-glrsm#\[{]$', caseSensitive: false).hasMatch(char)) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final bracket = char == '[' || char == '{' || char == '#';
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

  ({Rect rect, double scale}) _fieldGeometry(double width, {({int page, Rect rect})? at}) {
    final columns = _columns(width);
    final w = (width - 20 - (columns - 1) * 12) / columns;
    final h = w * PdfPageFormat.a4.height / PdfPageFormat.a4.width;
    final anchor = at ?? _anchor();
    final r = anchor.rect;
    return (rect: Rect.fromLTWH(10 + (anchor.page % columns) * (w + 12) + r.left * w,
        10 + (anchor.page ~/ columns) * (h + 12) + r.top * h,
        r.width * w, r.height * h), scale: w / PdfPageFormat.a4.width);
  }

  int? _revealChord;

  void _reveal({ScoreRegion? region}) {
    final sheet = _sheet.currentContext?.findRenderObject() as RenderBox?;
    if ((!_writing && region == null) || !_scroll.hasClients || sheet == null) return;
    final at = region == null ? null : (page: region.page,
      rect: Rect.fromLTWH(region.x, region.y, region.w, region.h));
    final r = _fieldGeometry(sheet.size.width, at: at).rect;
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
        onSubmit: _newLine, onOutside: () => _finish()));
  }

  Widget _bassField(BoxConstraints pane) {
    final state = widget.state;
    final guide = _guideEdit;
    final group = state.selectedBass;
    final label = _regions.where((r) => r.bass && r.index == group).firstOrNull;
    final note = guide?.hit ?? label ?? _regions.where((r) =>
      !r.bass && r.index == state.bassSelStart).firstOrNull;
    final at = (page: note?.page ?? 0, rect: note == null
        ? const Rect.fromLTWH(.054, .05, 0, 0)
        : Rect.fromLTWH(note.x, note.y + note.h, 0, 0));
    final geometry = _fieldGeometry(pane.maxWidth, at: at);
    final position = geometry.rect;
    final width = math.min(guide == null ? 255.0 : 310.0, pane.maxWidth - 8);
    final language = resolveLanguageCode(state.uiLang);
    String tr(String it, String en, String pt) =>
        language == 'it' ? it : language == 'pt' ? pt : en;
    final symbol = guide == null ? '' : state.sequence[guide.index].harmony;
    final below = position.top + 4 - (_scroll.hasClients ? _scroll.offset : 0);
    final height = guide == null ? 90.0 : _bassInvalid ? 164.0 : 140.0;
    final above = below - (note?.h ?? 0) * geometry.scale * PdfPageFormat.a4.height - height;
    final top = guide != null && below + height > pane.maxHeight ? above : below;
    final sample = state.italian ? 'Do DoM Sol7' : 'C CM G7';
    return Positioned(
      left: position.left.clamp(4.0, pane.maxWidth - width - 4).toDouble(),
      top: top.clamp(0.0, math.max(0.0, pane.maxHeight - height)).toDouble(),
      width: width,
      child: TextFieldTapRegion(child: Material(color: Colors.white,
        elevation: guide == null ? 0 : 7, child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (guide != null) Row(children: [
          const SizedBox(width: 8),
          Expanded(child: Text('${tr("Bassi","Bass","Baixos")} · $symbol'
            '${guide.span > 1 ? " · ${guide.span} ${tr("voci","entries","itens")}" : ""}',
            style: const TextStyle(color: Color(0xff74251c), fontWeight: FontWeight.bold))),
          IconButton(key: const ValueKey('guide-bass-backspace'),
            visualDensity: VisualDensity.compact,
            tooltip: tr('Togli ultimo pulsante','Remove last button','Retirar último botão'),
            icon: const Icon(Icons.backspace_outlined, color: Colors.black54, size: 18),
            onPressed: _bassText.text.trim().isEmpty ? null : _removeLastGuideBass),
          IconButton(visualDensity: VisualDensity.compact, tooltip: state.tr.cancel,
            icon: const Icon(Icons.close, color: Colors.black54, size: 18),
            onPressed: _cancelBass),
          IconButton(visualDensity: VisualDensity.compact, tooltip: tr('Applica','Apply','Aplicar'),
            icon: const Icon(Icons.check, color: Color(0xff086355), size: 20),
            onPressed: () => _applyBass(finish: true)),
        ]),
        TextField(
        key: const ValueKey('score-bass-input'), controller: _bassText,
        selectAllOnFocus: guide == null ? null : false,
        focusNode: _bassFocus, autofocus: true, maxLines: 1,
        style: const TextStyle(color: Color(0xff942538), fontSize: 14),
        cursorColor: const Color(0xffa52537), onEditingComplete: () {},
        onChanged: (_) => setState(() { _bassInvalid = false; _suggestion = 0; }),
        onSubmitted: (_) => _applyBass(finish: true),
        onTapOutside: (_) { if (_bassDraft || _guideEdit != null) _applyBass(); },
        decoration: InputDecoration(isDense: true, filled: true, fillColor: Colors.white,
          hintText: '$sample   ↵', hintStyle: const TextStyle(color: Colors.black54),
          errorText: _bassInvalid ? '$sample  ·  Cm  ·  C7' : null,
          contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Color(0xffa52537))))),
        ValueListenableBuilder<TextEditingValue>(valueListenable: _bassText, builder: (_, __, ___) {
          final items = _bassSuggestions().items;
          if (items.isEmpty && guide != null && !_bassInvalid) {
            return Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              child: Text(_scoreOnly
                ? tr('Mostra la fisarmonica per usare i bassi', 'Show the accordion to use bass buttons', 'Mostre o acordeão para usar os baixos')
                : tr('Scrivi qui o premi i bassi a sinistra', 'Type here or use the bass buttons on the left', 'Digite aqui ou toque nos baixos à esquerda'),
                style: const TextStyle(fontSize: 12, color: Color(0xff745045))));
          }
          if (items.isEmpty) return const SizedBox.shrink();
          return SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            for (var i = 0; i < items.length; i++)
              InkWell(onTap: () => _completeBass(items[i]), child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                color: i == _suggestion.clamp(0, items.length - 1) ? const Color(0xffffe1dd) : null,
                child: Text(items[i], style: const TextStyle(color: Color(0xff802135))))),
          ]));
        }),
        if (guide != null && guide.count > 1)
          InkWell(onTap: () => setState(() => _wholeBlock = !_wholeBlock),
            child: Row(children: [
              Checkbox(value: _wholeBlock, visualDensity: VisualDensity.compact,
                side: const BorderSide(color: Colors.black54),
                activeColor: const Color(0xff086355), checkColor: Colors.white,
                onChanged: (v) => setState(() => _wholeBlock = v!)),
              Flexible(child: Text('${tr("Tutte le ripetizioni nel blocco", "All repeats in this section", "Todas as repetições na seção")} (${guide.count})',
                style: const TextStyle(fontSize: 12, color: Colors.black87))),
            ])),
      ]))));
  }

  void _printPreview() {
    if (!_applyBass() || !_finish() || widget.state.isEmpty || _failed) return;
    final revision = widget.state.documentRevision;
    if (!_ready || revision != widget.revision) {
      _printRevision = revision;
      return;
    }
    final preview = ScorePrint(
      bytes: _pdf!, pages: _pages, title: widget.title,
      language: resolveLanguageCode(widget.state.uiLang),
    );
    showDialog<void>(context: context, builder: (_) => preview);
  }

  void _schedule() {
    final generation = ++_generation;
    _edgeScroll?.cancel();
    _bassPointer = null;
    _resizeGroup = null;
    _hover.value = null;
    _refresh?.cancel();
    _ready = false;
    _pdf = null;
    _failed = false;
    if (widget.state.isEmpty) {
      _printRevision = null;
      _pages = [];
      _regions = [];
      _diagrams = [];
      _bassDiagrams = [];
      _revealChord = null;
      return;
    }
    _refresh = Timer(const Duration(milliseconds: 150), () async {
      final state = widget.state;
      try {
        final result = await compute(_render, (melody: state.sequence, bass: state.bassSeq,
          vocalLayout:state.vocalLayout,
          bassGuide:state.bassGuide,
          title: widget.title, italian: state.italian, language: resolveLanguageCode(state.uiLang)));
        if (!mounted || generation != _generation) return;
        final pages = <Uint8List>[];
        await for (final page in Printing.raster(result.bytes, dpi: 144)) {
          if (!mounted || generation != _generation) return;
          pages.add(await page.toPng());
        }
        if (!mounted || generation != _generation) return;
        setState(() {
          _pdf = result.bytes;
          _pages = pages;
          _regions = result.regions;
          _diagrams = result.diagrams;
          _bassDiagrams = result.bassDiagrams;
          _ready = true;
        });
        final printRevision = _printRevision;
        _printRevision = null;
        if (printRevision == widget.revision && printRevision == state.documentRevision) {
          _printPreview();
        }
        final target = _revealChord;
        _revealChord = null;
        if (_writing || target != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || generation != _generation) return;
            final region = _regions.where((r) => !r.bass && r.index == target).firstOrNull;
            _reveal(region: _writing ? null : region);
          });
        }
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
    final state = widget.state;
    if (state.bassMode || _guideEdit?.revision != widget.revision) _guideEdit = null;
    final range = _bassInput && _guideEdit == null
        ? (state.bassSelStart!, state.bassSelEnd!) : null;
    final saved = range == null || state.selectedBass == null || state.bassTargetEntry == null
        ? '' : formatBassPattern(state.bassTargetEntry!, italian: state.italian);
    if (_guideEdit == null && (_inputRange != range || (saved != _originalBass && !_bassDraft))) {
      _inputRange = range;
      _originalBass = saved;
      _bassText.value = TextEditingValue(text: saved, selection: TextSelection.collapsed(offset: saved.length));
      _suggestion = 0;
      _bassInvalid = false;
      if (range != null) WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _bassInput) _bassFocus.requestFocus();
      });
    }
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _bassInput) _bassFocus.requestFocus();
      });
    } else {
      state.selectEntry(hit.index);
    }
  }

  Future<void> _chordFlow() async {
    final state = widget.state;
    final gap = _writing && _inserting && !_draftChanged ? _editIndex : null;
    if (!_applyBass() || !_finish()) return;
    if (state.isPlaying) state.stopPlayback();
    final revision = state.documentRevision;
    final edit = await showDialog<Arrangement>(
      context: context, barrierDismissible: false,
      builder: (_) => ChordFlowDialog(state: state, gap: gap),
    );
    if (!mounted || state.documentRevision != revision) return;
    if (edit != null) {
      state.applyArrangement(edit);
      _revealChord = state.selected;
    }
    _scoreFocus.requestFocus();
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
          const PopupMenuItem(value: 'flow', child: Text('Chord Flow')),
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
            PopupMenuItem(value: 'bass:$i', child: Text('${i + 1} · ${entryBassLabel(entry, i, italian: state.italian)}')),
        PopupMenuItem(value: 'delete', child: Text(tr.deleteEntry)),
      ]);
    if (!mounted || action == null || generation != _generation) return;
    if (action == 'flow') await _chordFlow();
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
    final pending = _bassPointer == null ? null : state.scoreBassRange(
        _anchorNote, _lastNote, resizing: _resizeGroup, leftEdge: _leftEdge);
    final start = pending?.$1 ?? (state.bassMode ? state.bassSelStart : null);
    final end = pending?.$2 ?? (state.bassMode ? state.bassSelEnd : null);
    return ColoredBox(color: Colors.white, child: Stack(fit: StackFit.expand, children: [
      Image.memory(_pages[index], fit: BoxFit.fill, gaplessPlayback: true),
      if (_ready) for (final hit in pageRegions.followedBy(_diagrams.where((r) => r.page == index)))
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
            onDoubleTap: !hit.bass && !state.sequence[hit.index].isBass
                ? () {
                    _select(hit);
                    if (state.sequence[hit.index].lyric != null && !state.sequence[hit.index].isText) {
                      _chordFlow();
                    } else {
                      _write(replace: hit.index);
                    }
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
      if (_ready) for (final hit in _bassDiagrams.where((r) => r.page == index))
        Positioned(left: hit.x * box.maxWidth, top: hit.y * box.maxHeight,
          width: hit.w * box.maxWidth, height: hit.h * box.maxHeight,
          child: Tooltip(message: switch(resolveLanguageCode(state.uiLang)) {
            'it' => 'Doppio clic per modificare il giro di bassi',
            'pt' => 'Clique duas vezes para editar os baixos',
            _ => 'Double-click to edit the bass pattern',
          }, child: MouseRegion(cursor: SystemMouseCursors.click,
            onEnter: (_) => _hover.value = hit,
            onExit: (_) { if (_hover.value == hit) _hover.value = null; },
            child: GestureDetector(
              key: ValueKey('bass-diagram-$index-${hit.index}'),
              behavior: HitTestBehavior.opaque,
              onTap: () { _scoreFocus.requestFocus(); _select(hit); },
              onDoubleTap: () => _editGuide(hit),
              onSecondaryTap: () => _editGuide(hit),
              child: ValueListenableBuilder<Object?>(valueListenable: _hover,
                builder: (_, target, child) => DecoratedBox(decoration: BoxDecoration(
                  color: target == hit ? const Color(0x26b44829) : null,
                  border: target == hit || _guideEdit?.hit == hit
                      ? Border.all(color: const Color(0xff9b3826), width: 1.5) : null,
                ))),
            )))),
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
      if (_ready) for (final r in pageRegions.where((r) => !r.bass &&
          state.sequence[r.index].midis.isNotEmpty && state.sequence[r.index].lyric == null))
        ..._bassLane(r, box, start, end),
      if (_ready && start != null && end != null) for (final gap in scoreGaps(pageRegions))
        if (gap.index > start && gap.index <= end && gap.rect.width < .026)
          Positioned(left: gap.rect.left * box.maxWidth, width: gap.rect.width * box.maxWidth,
            top: gap.rect.bottom * box.maxHeight - 1, height: 3,
            child: const IgnorePointer(child: ColoredBox(color: Color(0xffa52537)))),
    ]));
  });

  Iterable<Widget> _bassLane(ScoreRegion r, BoxConstraints box, int? start, int? end) sync* {
    final state = widget.state;
    final covered = state.bassSeq.where((b) =>
        b.anchorStart <= r.index && r.index < b.anchorEnd).firstOrNull;
    final active = start != null && end != null && start <= r.index && r.index <= end;
    final x = r.x * box.maxWidth, w = r.w * box.maxWidth;
    final bottom = (r.y + r.h) * box.maxHeight;
    final lane = (note: r.index, page: r.page);
    const red = Color(0xffa52537);
    final scale = box.maxWidth / PdfPageFormat.a4.width;
    final height = 4 + ((covered == null ? 6 : 3) * scale).clamp(2.0, 10.0);
    yield Positioned(left: x, width: w, top: bottom - 3, height: height,
      child: MouseRegion(cursor: SystemMouseCursors.click,
        onEnter: (_) => _hover.value = lane,
        onExit: (_) { if (_hover.value == lane) _hover.value = null; },
        child: Listener(behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (covered == null) {
              _beginBass(e, r.index);
            } else if (e.buttons == kPrimaryMouseButton && _finish()) {
              _scoreFocus.requestFocus();
              state.beginScoreBassRange(r.index, r.index);
            }
          },
          child: ValueListenableBuilder<Object?>(valueListenable: _hover,
            builder: (_, target, __) {
              final hover = target == lane || target == r;
              return Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                if (active || (hover && covered == null))
                  Align(alignment: Alignment.topCenter, child: Container(
                    margin: const EdgeInsets.only(top: 2), height: active ? 3 : 1, color: red)),
                if (hover && !active && covered == null && _bassPointer == null)
                  Positioned(top: (height - 14) / 2, child: const DecoratedBox(
                    decoration: BoxDecoration(color: red, shape: BoxShape.circle),
                    child: Icon(Icons.add, color: Colors.white, size: 14))),
              ]);
            }))));
    final selected = state.selectedBass == null ? null : state.bassTargetEntry;
    if (!active || selected == null || !state.bassMode) return;
    for (final left in [true, false]) {
      if (r.index != (left ? start : end)) continue;
      yield Positioned(left: (left ? x : x + w) - 6, top: bottom - 5, width: 12, height: 12,
        child: MouseRegion(cursor: SystemMouseCursors.resizeLeftRight,
          child: Listener(behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _beginBass(e, r.index, resize: selected, left: left),
            child: Center(child: Container(width: 8, height: 8,
              decoration: BoxDecoration(color: red, shape: BoxShape.circle,
                border: Border.all(color: Colors.white)))))));
    }
  }

  Widget _viewControls(double width) {
    final state = widget.state;
    final columns = _columns(width);
    final language = resolveLanguageCode(state.uiLang);
    String tr(String it, String en, String pt) =>
        language == 'it' ? it : language == 'pt' ? pt : en;
    final layoutLabels = {
      VocalLayout.grouped: tr('Giro completo del blocco', 'Full section progression', 'Sequência completa da seção'),
      VocalLayout.pageChords: tr('Solo accordi della pagina', 'Chords on this page only', 'Só acordes da página'),
      VocalLayout.symbols: tr('Solo sigle e testo', 'Chords and lyrics only', 'Apenas cifras e letra'),
      VocalLayout.detailed: tr('Tastiere per verso', 'Keyboards per line', 'Teclados por verso'),
    };
    final bassLabels = {
      BassGuide.off: tr('Nascondi bassi','Hide bass','Ocultar baixos'),
      BassGuide.pair: tr('Basso e accordo','Bass and chord','Baixo e acorde'),
      BassGuide.fifth: tr('Basso alternato con quinta','Alternating fifth','Baixo alternado com quinta'),
      BassGuide.waltz: tr('Valzer (3/4)','Waltz (3/4)','Valsa (3/4)'),
    };
    void changeGuides(VocalLayout layout, BassGuide guide) {
      if (layout == state.vocalLayout && guide == state.bassGuide) return;
      if (_guideEdit != null && !_applyBass(finish: true)) return;
      final page = _firstPage(width);
      _revealChord = _regions.where((r)=>!r.bass && r.page==page).firstOrNull?.index;
      state.setScoreGuides(layout, guide);
      setState(_schedule);
    }
    void zoom(int? n) => _resizeView(width, () => _columnChoice = n);
    return TextFieldTapRegion(child: Wrap(crossAxisAlignment:WrapCrossAlignment.center, children: [
      IconButton(
        tooltip: '${tr("Anteprima di stampa", "Print preview", "Prévia de impressão")} (Ctrl+P)',
        icon: const Icon(Icons.print_outlined),
        onPressed: state.isEmpty || _failed ? null : _printPreview),
      IconButton(
        tooltip: _scoreOnly ? tr('Mostra fisarmonica','Show accordion','Mostrar acordeão')
            : tr('Solo spartito','Score only','Só partitura'),
        icon: Icon(_scoreOnly ? Icons.fullscreen_exit : Icons.fullscreen),
        onPressed: () => _resizeView(width, () => _scoreOnly = !_scoreOnly)),
      Row(mainAxisSize:MainAxisSize.min,children:[
        IconButton(icon:const Icon(Icons.zoom_out),
          tooltip:tr('Più pagine affiancate','More pages across','Mais páginas lado a lado'),
          onPressed:columns < _maxColumns(width) ? () => zoom(columns+1) : null),
        PopupMenuButton<int>(
          tooltip: tr('Pagine affiancate','Pages across','Páginas lado a lado'),
          initialValue:_columnChoice ?? 0,
          onSelected:(v)=>zoom(v == 0 ? null : v),
          itemBuilder:(_)=>[
            PopupMenuItem(value:0,child:Text(tr('Automatico','Automatic','Automático'))),
            for(var i=1;i<=_maxColumns(width);i++)
              PopupMenuItem(value:i,child:Text('$i ×')),
          ],
          child:Row(mainAxisSize:MainAxisSize.min, children:[
            const Icon(Icons.view_column_outlined,size:18),
            Text(' $columns'), const Icon(Icons.arrow_drop_down,size:18),
          ])),
        IconButton(icon:const Icon(Icons.zoom_in),
          tooltip:tr('Ingrandisci pagine','Larger pages','Ampliar páginas'),
          onPressed:columns > 1 ? () => zoom(columns-1) : null),
      ]),
      if (_pages.length > 1)
        AnimatedBuilder(animation:_scroll,builder:(context,_) {
          final first = _firstPage(width);
          return PopupMenuButton<int>(
            tooltip:tr('Vai a pagina','Go to page','Ir para a página'),
            onSelected:_goToPage,
            itemBuilder:(_)=>[
              for(var i=0;i<_pages.length;i++)
                PopupMenuItem(value:i,child:Text('${tr("Pagina","Page","Página")} ${i+1}')),
            ],
            child:Padding(padding:const EdgeInsets.symmetric(horizontal:6,vertical:8),
              child: Text('${first+1} / ${_pages.length} ▾')),
          );
        }),
      if (state.sequence.any((e)=>e.lyric!=null && e.harmony!=null)) ...[
        PopupMenuButton<VocalLayout>(
          tooltip:tr('Cantato e PDF','Vocals and PDF','Voz e PDF'),
          initialValue:state.vocalLayout,
          onSelected:(value) => changeGuides(value, state.bassGuide),
          itemBuilder:(_)=>[
            for(final option in layoutLabels.entries)
              PopupMenuItem(value:option.key,child:Text(option.value)),
          ],
          child: Padding(padding:const EdgeInsets.symmetric(vertical:8,horizontal:6),
            child: Row(mainAxisSize:MainAxisSize.min,children:[
              const Icon(Icons.piano_outlined,size:18,color:Palette.brass),
              Text(' ${layoutLabels[state.vocalLayout]}'),
              const Icon(Icons.arrow_drop_down,size:18),
            ])),
        ),
        if (state.vocalLayout != VocalLayout.symbols)
          PopupMenuButton<BassGuide>(
            tooltip: tr('Mostra bassi nel cantato e nel PDF','Show bass in vocals and PDF','Mostrar baixos na letra e no PDF'),
            initialValue: state.bassGuide,
            onSelected: (guide) => changeGuides(state.vocalLayout, guide),
            itemBuilder: (_) => [
              for (final option in bassLabels.entries)
                CheckedPopupMenuItem(value: option.key,
                  checked: state.bassGuide == option.key, child: Text(option.value)),
            ],
            child: Padding(padding:const EdgeInsets.symmetric(vertical:8,horizontal:6),
              child: Row(mainAxisSize:MainAxisSize.min, children:[
                Icon(Icons.apps, size:18, color: state.bassGuide == BassGuide.off
                    ? null : Palette.brass),
                Text(' ${state.bassGuide == BassGuide.off ? tr("Mostra bassi","Show bass","Mostrar baixos") : bassLabels[state.bassGuide]}'),
                const Icon(Icons.arrow_drop_down,size:18),
              ])),
          ),
      ],
    ]));
  }

  @override
  void dispose() {
    _bassFocus.dispose();
    _bassText.dispose();
    _edgeScroll?.cancel();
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
      const SingleActivator(LogicalKeyboardKey.keyN, control: true): _newScore,
      const SingleActivator(LogicalKeyboardKey.keyP, control: true): _printPreview,
      if (!_writing && state.bassMode && state.hasBassRange)
        const SingleActivator(LogicalKeyboardKey.enter): () => _applyBass(finish: true),
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true): state.undo,
      const SingleActivator(LogicalKeyboardKey.keyY, control: true): state.redo,
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): state.redo,
    }, child: Focus(child: Row(children: [
      Visibility(visible: !_scoreOnly, maintainState:true,
        child:SizedBox(width: editorWidth, child: BassDraftInput(
          onButton: _guideEdit == null ? null : _pressGuideBass,
          flat: _flatBassButtons,
          highlighted: _guideEdit == null ? const {} :
              parseBassPattern(_bassText.text)?.codes.toSet() ?? const {},
          child: widget.editor))),
      if (!_scoreOnly) MouseRegion(cursor: SystemMouseCursors.resizeColumn,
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
            TextFieldTapRegion(child: Tooltip(message: '${newScoreLabel(state)} (Ctrl+N)',
              child: TextButton.icon(onPressed: _newScore,
                icon: const Icon(Icons.note_add_outlined), label: Text(newScoreLabel(state))))),
            Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
            IconButton(icon: const Icon(Icons.edit_note), tooltip: _writeLabel,
              onPressed: () => _write()),
            TextFieldTapRegion(child: TextButton.icon(onPressed: _chordFlow,
              icon: const Icon(Icons.piano_outlined), label: const Text('Chord Flow'))),
            if (widget.state.hasUnsavedChanges || _draftChanged || _bassDraft)
              Text(widget.state.tr.unsaved, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Palette.brass)),
            IconButton(icon: const Icon(Icons.undo),
              tooltip: '${state.tr.undo} (Ctrl+Z)',
              onPressed: state.canUndo ? state.undo : null),
            IconButton(icon: const Icon(Icons.redo),
              tooltip: '${state.tr.redo} (Ctrl+Y)',
              onPressed: state.canRedo ? state.redo : null),
            TextButton.icon(onPressed: widget.state.hasUnsavedChanges || _draftChanged || _bassDraft
                ? () { if (_applyBass() && _finish()) widget.onSave(); } : null,
              icon: const Icon(Icons.save_outlined), label: Text(widget.state.tr.save)),
            TextButton(onPressed: !_draftChanged && widget.state.isEmpty && widget.state.loadedName == null
                ? null : () { if (_applyBass() && _finish()) widget.onSaveAs(); }, child: Text(widget.state.tr.menuSaveAs)),
            if (_pages.isNotEmpty || _scoreOnly)
              _viewControls(_scoreOnly ? width : width - editorWidth - 12),
          ])),
        Expanded(child: Focus(focusNode: _scoreFocus, autofocus: true, onKeyEvent: _sheetKey,
          child: LayoutBuilder(key: _sheet, builder: (context, pane) {
            return Listener(
              onPointerMove: (e) { if (e.pointer == _bassPointer) _trackBass(e.position); },
              onPointerUp: (e) { if (e.pointer == _bassPointer) _endBass(); },
              onPointerCancel: (e) { if (e.pointer == _bassPointer) _endBass(cancel: true); },
              child: AnimatedBuilder(animation: _scroll, builder: (_, __) => Stack(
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
                    crossAxisCount: _columns(pane.maxWidth),
                    childAspectRatio: PdfPageFormat.a4.width / PdfPageFormat.a4.height,
                    mainAxisSpacing: 12, crossAxisSpacing: 12),
                  itemCount: _pages.length, itemBuilder: (_, index) => _page(index)),
                if (_writing) _inlineField(pane),
                if (_bassInput && _bassPointer == null) _bassField(pane),
              ])));
          }))),
      ])),
    ])));
  });
}
