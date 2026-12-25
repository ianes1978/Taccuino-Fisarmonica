import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chord_flow/arrangement.dart';
import '../chord_flow/sheet.dart';
import '../chord_flow/theory.dart';
import '../chord_flow/web_text.dart';
import 'flow_browser.dart';
import '../l10n/strings.dart';
import '../models/entry.dart';
import '../models/notation.dart';
import '../state/app_state.dart';
import '../theme.dart';

enum _Mode { melody, progression, vocal }

class ChordFlowDialog extends StatefulWidget {
  const ChordFlowDialog({super.key, required this.state, this.gap});
  final AppState state;
  final int? gap;

  @override
  State<ChordFlowDialog> createState() => _ChordFlowDialogState();
}

class _ChordFlowDialogState extends State<ChordFlowDialog> {
  AppState get state => widget.state;
  late final language = resolveLanguageCode(state.uiLang);
  String tr(String it, String en, String pt) => language == 'it'
      ? it
      : language == 'pt'
          ? pt
          : en;
  final _symbol = TextEditingController();
  final _symbols = TextEditingController();
  final _section = TextEditingController();
  final _pro = TextEditingController();
  final _review = TextEditingController();
  final _editorFocus = FocusNode();
  bool _reviewing = false;
  bool _browser = false;
  WebAlignment _alignment = WebAlignment.auto;
  (String, WebAlignment)? _converted;
  TextEditingController get _vocalEditor => _reviewing ? _review : _pro;
  final _prefix = TextEditingController();
  final _lyric = TextEditingController();
  final _locked = <int, List<int>>{};
  final _harmonize = <int>{};
  late final int _first;
  late final int _insertAt;
  late int _count;
  late _Mode _mode;
  bool _append = false;
  bool _addBass = true;
  bool _reading = false;
  String? _fileError;

  Entry? get _selected => _first < 0 ? null : state.sequence[_first];
  bool get _melody => _mode == _Mode.melody;
  bool get _vocal => _mode == _Mode.vocal;
  bool get _singing => _melody && _selected?.lyric != null;
  int get _start => _melody
      ? _first
      : _append
          ? state.sequence.length
          : _insertAt;
  int get _maxCount {
    if (_first < 0) return 0;
    var end = _first + 1;
    if (_selected!.lyric == null) {
      while (end < state.sequence.length) {
        final e = state.sequence[end];
        if (e.midis.isEmpty || e.lyric != null || e.harmony != null) break;
        end++;
      }
    }
    return end - _first;
  }

  @override
  void initState() {
    super.initState();
    final range = state.bassMode && state.hasBassRange;
    final index = range ? state.bassSelStart : state.selected;
    _first = index != null &&
            index >= 0 &&
            index < state.sequence.length &&
            state.sequence[index].midis.isNotEmpty
        ? index
        : -1;
    _count = range && _first >= 0
        ? (state.bassSelEnd! - _first + 1).clamp(1, _maxCount)
        : 1;
    _insertAt = widget.gap ??
        (range ? state.bassSelEnd! + 1 : (state.targetIndex ?? -1) + 1);
    _mode = _first < 0 || widget.gap != null ? _Mode.progression : _Mode.melody;
    final selected = _selected;
    if (selected != null) {
      _symbol.text = selected.harmony ?? '';
      _prefix.text = selected.leadIn ?? '';
      _lyric.text = selected.lyric ?? '';
      if (_symbol.text.isEmpty) {
        final group = state.bassSeq
            .where((b) => b.anchorStart <= _first && b.anchorEnd > _first)
            .firstOrNull;
        if (group != null) {
          final i = group.basses.indexWhere((code) => code >= 24);
          if (i >= 0) _symbol.text = entryBassLabel(group, i, italian: false);
        }
      }
    }
  }

  @override
  void dispose() {
    _editorFocus.dispose();
    for (final controller in [
      _symbol,
      _symbols,
      _section,
      _pro,
      _review,
      _prefix,
      _lyric
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _import() async {
    setState(() {
      _reading = true;
      _fileError = null;
    });
    try {
      final files = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['cho', 'chopro', 'chordpro', 'crd', 'pro', 'txt'],
          withData: true);
      if (!mounted || files == null) return;
      final data = files.files.single.bytes;
      if (data == null) throw const FormatException();
      try {
        _pro.text = utf8.decode(data);
      } on FormatException {
        _pro.text = latin1.decode(data);
      }
      _reviewing = false;
      _converted = null;
      _locked.clear();
    } catch (_) {
      if (mounted) {
        _fileError = tr(
            'Lettura fallita. Puoi incollare il testo.',
            'Cannot read the file. Paste the text instead.',
            'Falha na leitura. Cole o texto.');
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  // Il testo e le note sono copie locali fino al clic su Applica.
  List<Entry> _onMelody(Chord chord) {
    final entries = <Entry>[];
    for (var i = 0; i < _count; i++) {
      final original = state.sequence[_first + i];
      var e = Entry.fromJson(original.toJson());
      if (_harmonize.contains(i)) e = harmonizedNote(original, chord) ?? e;
      if (i == 0) {
        final voicing = _locked[0];
        if (voicing != null || (_singing && original.harmony != chord.symbol)) {
          e = voicedEntry(
              chord, voicing ?? optimize([candidates(chord)]).single)
            ..len = original.len;
        }
        e.harmony = chord.symbol;
        if (_singing) {
          e.lyric = _lyric.text;
          if (original.leadIn != null) e.leadIn = _prefix.text;
        }
      }
      entries.add(e);
    }
    return entries;
  }

  void _convert() {
    final source = (_pro.text, _alignment);
    if (_converted != source) {
      _review.value = TextEditingValue(
          text: webToChordPro(_pro.text, alignment: _alignment),
          selection: const TextSelection.collapsed(offset: 0));
      _converted = source;
      _locked.clear();
    }
    setState(() => _reviewing = true);
    _editorFocus.requestFocus();
  }

  void _moveSymbol({required bool right}) {
    final editor = _vocalEditor;
    final selection = editor.selection;
    if (!selection.isValid) return;
    final text = editor.text;
    final symbol = RegExp(r'\[[^\[\]\r\n]+\]')
        .allMatches(text)
        .where((m) => selection.start >= m.start && selection.end <= m.end)
        .firstOrNull;
    if (symbol == null) return;
    final adjacent = right
        ? text.substring(symbol.end).characters.firstOrNull
        : text.substring(0, symbol.start).characters.lastOrNull;
    if (adjacent == null || '[]\r\n'.contains(adjacent)) return;
    final start = right ? symbol.start : symbol.start - adjacent.length;
    final end = right ? symbol.end + adjacent.length : symbol.end;
    final offset = start + (right ? adjacent.length : 0) + 1;
    final moved = right ? '$adjacent${symbol[0]}' : '${symbol[0]}$adjacent';
    setState(() {
      editor.value = TextEditingValue(
          text: text.replaceRange(start, end, moved),
          selection: TextSelection.collapsed(offset: offset));
    });
  }

  Widget _input(TextEditingController controller, String label, String hint,
      {bool multi = false, bool focus = false}) {
    return TextField(
        key: ObjectKey(controller),
        controller: controller,
        focusNode: multi ? _editorFocus : null,
        style: multi
            ? const TextStyle(
                fontFamily: 'Courier New', fontSize: 15, height: 1.4)
            : null,
        autofocus: focus,
        minLines: multi ? 6 : 1,
        maxLines: multi ? 12 : 1,
        onChanged: (_) => setState(() {
              if (controller == _symbols ||
                  controller == _symbol ||
                  controller == _vocalEditor) {
                _locked.clear();
                _harmonize.clear();
                _fileError = null;
              }
            }),
        decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            floatingLabelBehavior: FloatingLabelBehavior.always,
            isDense: true,
            border: const OutlineInputBorder()));
  }

  Widget _inputs() {
    if (_vocal) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
                  () => _moveSymbol(right: false),
              const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
                  () => _moveSymbol(right: true),
            },
            child: _input(
                _vocalEditor,
                _reviewing
                    ? tr('Correggi il ChordPro', 'Review ChordPro',
                        'Revise o ChordPro')
                    : tr('Testo web o ChordPro', 'Web text or ChordPro',
                        'Texto da web ou ChordPro'),
                tr(
                    'Incolla il testo con gli accordi sopra le parole o tra parentesi quadre.',
                    'Paste lyrics with chords above the words or in brackets.',
                    'Cole a letra com as cifras acima ou entre colchetes.'),
                multi: true,
                focus: true)),
        Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            children: [
              if (!_reviewing) ...[
                if (_pro.text.isEmpty)
                  TextButton.icon(
                      icon: const Icon(Icons.content_paste, size: 18),
                      label: Text(tr('Incolla', 'Paste', 'Colar')),
                      onPressed: () async {
                        final data =
                            await Clipboard.getData(Clipboard.kTextPlain);
                        if (!mounted ||
                            data?.text == null ||
                            _pro.text.isNotEmpty) return;
                        setState(() => _pro.text = data!.text!);
                        _editorFocus.requestFocus();
                      }),
                FilledButton.tonalIcon(
                    onPressed:
                        _pro.text.trim().isEmpty || _reading ? null : _convert,
                    icon: const Icon(Icons.transform, size: 18),
                    label: Text(tr('Converti in ChordPro',
                        'Convert to ChordPro', 'Converter em ChordPro'))),
                DropdownButton<WebAlignment>(
                    value: _alignment,
                    items: [
                      DropdownMenuItem(
                          value: WebAlignment.auto,
                          child: Text(
                              tr('Automatico', 'Automatic', 'Automático'))),
                      DropdownMenuItem(
                          value: WebAlignment.columns,
                          child: Text(tr('Segui gli spazi', 'Keep spacing',
                              'Manter espaços'))),
                      DropdownMenuItem(
                          value: WebAlignment.words,
                          child: Text(tr(
                              'Distribuisci sulle parole',
                              'Spread over words',
                              'Distribuir pelas palavras'))),
                    ],
                    onChanged: (value) => setState(() => _alignment = value!)),
                TextButton.icon(
                    onPressed: _reading ? null : _import,
                    icon: const Icon(Icons.folder_open),
                    label: Text(tr('Importa file ChordPro',
                        'Import ChordPro file', 'Importar arquivo ChordPro'))),
              ] else ...[
                TextButton.icon(
                    onPressed: () => setState(() => _reviewing = false),
                    icon: const Icon(Icons.arrow_back),
                    label: Text(tr(
                        'Testo originale', 'Original text', 'Texto original'))),
                TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: _review.text));
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(state.tr.copied)));
                      }
                    },
                    icon: const Icon(Icons.copy),
                    label: Text(tr(
                        'Copia ChordPro', 'Copy ChordPro', 'Copiar ChordPro'))),
              ],
            ]),
        if (_reviewing)
          Text(tr(
              'Clicca dentro una sigla e premi Alt + ← / → per spostarla.',
              'Click inside a chord and press Alt + ← / → to move it.',
              'Clique na cifra e use Alt + ← / → para movê-la.')),
        if (_fileError != null)
          Text(_fileError!, style: const TextStyle(color: Palette.bassRed)),
      ]);
    }
    if (!_melody) {
      return Row(children: [
        Expanded(
            flex: 2,
            child: _input(
                _symbols,
                tr('Giro di accordi', 'Chord progression', 'Progressão'),
                'C Am Dm G7',
                focus: true)),
        const SizedBox(width: 12),
        Expanded(
            child: _input(
                _section,
                tr('Titolo facoltativo', 'Optional title', 'Título opcional'),
                tr('Cantato', 'Vocals', 'Voz'))),
      ]);
    }
    final current = _selected!;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
            child: _input(
                _symbol, tr('Sigla', 'Chord', 'Acorde'), 'C, Dm, Bb7…',
                focus: true)),
        const SizedBox(width: 16),
        if (_maxCount > 1) ...[
          Text(tr('Blocchi', 'Blocks', 'Blocos')),
          IconButton(
              icon: const Icon(Icons.remove),
              onPressed: _count <= 1 ? null : () => setState(() => _count--)),
          Text('$_count'),
          IconButton(
              icon: const Icon(Icons.add),
              onPressed:
                  _count >= _maxCount ? null : () => setState(() => _count++)),
        ],
        if (current.harmony != null && !_singing)
          TextButton(
              onPressed: () {
                final copy = Entry.fromJson(current.toJson())..harmony = null;
                Navigator.pop(
                    context,
                    Arrangement(
                        start: _first,
                        insert: false,
                        melody: [copy],
                        bass: []));
              },
              child: Text(tr('Togli sigla', 'Remove symbol', 'Remover cifra'))),
      ]),
      if (_singing) ...[
        const SizedBox(height: 12),
        Row(children: [
          if (current.leadIn != null) ...[
            Expanded(
                child: _input(
                    _prefix,
                    tr('Prima della sigla', 'Before chord', 'Antes da cifra'),
                    '')),
            const SizedBox(width: 12),
          ],
          Expanded(
              flex: 2,
              child: _input(
                  _lyric,
                  tr('Testo sotto la sigla', 'Lyrics under chord',
                      'Letra sob a cifra'),
                  '')),
        ]),
      ] else if (current.midis.length == 1 && !current.run)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  Text('${formatEntry(current, italian: state.italian)}  ·  '),
                  for (final chord in chordsForNote(current.midis.single))
                    ActionChip(
                        label: Text(chord.symbol),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() {
                              _symbol.text = chord.symbol;
                              _harmonize.clear();
                            })),
                ])),
    ]);
  }

  Widget _inversion(Chord chord, Entry e, int index) {
    final locked = _locked.containsKey(index);
    final options = candidates(chord);
    String name(List<int> notes) {
      final degree = chord.pitchClasses.indexOf(notes.first % 12);
      if (degree < 0) return chord.symbol;
      if (language == 'it') return invName(chord, notes);
      if (degree == 0) return tr('Fondamentale', 'Root', 'Fundamental');
      return '$degree° ${tr("rivolto", "inversion", "inversão")}';
    }

    return PopupMenuButton<int>(
      tooltip: tr('Scegli e blocca un rivolto', 'Choose and lock an inversion',
          'Escolha e fixe uma inversão'),
      onSelected: (i) => setState(() {
        if (i < 0) {
          _locked.remove(index);
        } else {
          _locked[index] = options[i];
        }
      }),
      itemBuilder: (_) => [
        PopupMenuItem(
            value: -1,
            child: Text(_melody
                ? tr('Originale', 'Original', 'Original')
                : tr('Automatico', 'Automatic', 'Automático'))),
        for (final (i, notes) in options.indexed)
          PopupMenuItem(
              value: i,
              child: Text(
                  '${name(notes)}   ·   ${notes.map((m) => noteLabel(m, italian: state.italian)).join(" ")}')),
      ],
      child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (locked)
              const Icon(Icons.lock_outline, size: 15, color: Palette.brass),
            Text(name(e.midis), style: const TextStyle(color: Palette.brass)),
            const Icon(Icons.arrow_drop_down, size: 18),
          ])),
    );
  }

  Widget _preview(
      Entry e, Entry? previous, int index, Chord chord, Entry? bass) {
    final held =
        previous == null ? <int, bool>{} : stationaryFingers(previous, e);
    final original = _melody ? state.sequence[_first + index] : null;
    final canHarmonize =
        original != null && harmonizedNote(original, chord) != null;
    final canChoose = !_melody ||
        _singing ||
        (index == 0 &&
            original!.isChord &&
            original.midis.length == chord.intervals.length &&
            original.midis.every((m) => chord.pitchClasses.contains(m % 12)));
    return Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Palette.line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if ((e.leadIn ?? '').isNotEmpty || (e.lyric ?? '').isNotEmpty)
            Text('${e.leadIn ?? ""}${e.lyric ?? ""}',
                style: const TextStyle(color: Palette.ivory)),
          Row(children: [
            IconButton(
                tooltip: state.tr.preview,
                onPressed: state.audioOn ? () => state.previewChord(e) : null,
                icon: const Icon(Icons.volume_up_outlined, size: 19)),
            SizedBox(
                width: 72,
                child: Text(e.harmony ?? '',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16))),
            Expanded(
                child: e.run
                    ? Text(formatEntry(e, italian: state.italian))
                    : Wrap(spacing: 5, runSpacing: 4, children: [
                        for (final (i, midi) in e.midis.indexed)
                          Container(
                              decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(5),
                                  color: switch (held[midi]) {
                                    true => Palette.heldFinger,
                                    false => Palette.movingFinger,
                                    null => Palette.brassDeep
                                  }),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 4),
                              child: Text(
                                  noteLabel(midi,
                                          italian: state.italian,
                                          flat: e.flats.contains(i)) +
                                      (e.fingers[midi] == null
                                          ? ''
                                          : ' (${e.fingers[midi]}${e.fingers2[midi] == null ? "" : "-${e.fingers2[midi]}"})'),
                                  style: const TextStyle(
                                      color: Colors.white, fontSize: 13))),
                      ])),
            if (canChoose)
              _inversion(chord, e, index)
            else if (canHarmonize)
              TextButton.icon(
                  icon: Icon(
                      _harmonize.contains(index)
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      size: 19),
                  label: Text(tr('Armonizza', 'Harmonize', 'Harmonizar')),
                  onPressed: () => setState(() {
                        if (!_harmonize.add(index)) _harmonize.remove(index);
                      }))
            else if (original != null)
              Text(
                  original.run || original.isChord
                      ? tr('Originale', 'Original', 'Original')
                      : chord.pitchClasses.contains(original.midis.single % 12)
                          ? tr('Nota troppo grave', 'Too low',
                              'Nota grave demais')
                          : tr('Fuori accordo', 'Non-chord tone',
                              'Fora do acorde'),
                  style: const TextStyle(color: Palette.muted)),
            if (bass != null)
              SizedBox(
                  width: 105,
                  child: Text(formatBassPattern(bass, italian: state.italian),
                      textAlign: TextAlign.end,
                      style: const TextStyle(color: Palette.bassRed))),
          ]),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final webText = _vocal && !_reviewing && needsWebConversion(_pro.text);
    final browserOpen = _browser && _vocal;
    String? error;
    var entries = <Entry>[];
    var chords = <Chord>[];
    if (_melody) {
      final chord = parseChord(_symbol.text);
      if (chord != null) {
        chords = List.filled(_count, chord);
        entries = _onMelody(chord);
      } else if (_symbol.text.isNotEmpty) {
        error = _symbol.text;
      }
    } else if (!webText) {
      try {
        final sheet = _vocal
            ? FlowSheet.chordPro(_vocalEditor.text, language: language)
            : FlowSheet.progression(_symbols.text, title: _section.text);
        chords = sheet.chords;
        if (chords.isNotEmpty) entries = sheet.arrange(_locked);
      } on FormatException catch (e) {
        error = e.message;
      }
    }
    final blocked = state.bassSeq.any((b) =>
        b.anchorEnd > _start &&
        b.anchorStart < (_melody ? _start + _count : _start));
    final showBass = !_vocal && !_singing;
    final bass = <int, Entry>{};
    final indices = <int, int>{};
    var next = 0;
    for (final (i, e) in entries.indexed) {
      if (e.isText) continue;
      indices[i] = next;
      if (showBass && !blocked && (!_melody || i == 0)) {
        bass[i] = bassSuggestion(chords[next], _start + i,
            span: _melody ? _count : 1);
      }
      next++;
    }
    final valid = entries.isNotEmpty && !_reading && (_melody || !blocked);
    final editor = Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              const Icon(Icons.piano_outlined, color: Palette.brass),
              const SizedBox(width: 10),
              const Text('Chord Flow',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 21)),
              const Spacer(),
              if (_vocal)
                TextButton.icon(
                    icon: const Icon(Icons.language),
                    onPressed: () => setState(() => _browser = !_browser),
                    label: Text(browserOpen
                        ? tr('Chiudi browser', 'Close browser',
                            'Fechar navegador')
                        : 'Browser')),
              IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close)),
            ]),
            Flexible(
                child: SingleChildScrollView(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                  Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 20),
                      child: SegmentedButton<_Mode>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                              value: _Mode.melody,
                              enabled: _first >= 0,
                              label: Text(tr('Sulla selezione', 'Selection',
                                  'Na seleção'))),
                          ButtonSegment(
                              value: _Mode.progression,
                              label: Text(tr('Nuovo giro', 'New progression',
                                  'Nova progressão'))),
                          ButtonSegment(
                              value: _Mode.vocal,
                              label: Text(tr('Cantato · ChordPro',
                                  'Vocals · ChordPro', 'Voz · ChordPro'))),
                        ],
                        selected: {_mode},
                        onSelectionChanged: (v) => setState(() {
                          _mode = v.single;
                          _locked.clear();
                        }),
                      )),
                  KeyedSubtree(key: ValueKey(_mode), child: _inputs()),
                  if (!_melody && _insertAt < state.sequence.length)
                    CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        value: _append,
                        onChanged: (v) => setState(() => _append = v!),
                        title: Text(tr('Inserisci in fondo al brano',
                            'Append at end', 'Inserir no fim')),
                        subtitle: Text(_append
                            ? ''
                            : tr(
                                'Inserimento dopo il blocco $_insertAt',
                                'Insert after block $_insertAt',
                                'Inserir após o bloco $_insertAt'))),
                  if (error != null)
                    Text(
                        '${tr("Sigla non riconosciuta", "Unknown chord", "Cifra desconhecida")}  «$error»',
                        style: const TextStyle(color: Palette.bassRed)),
                  if (blocked && !_melody)
                    Text(
                        tr(
                            'Il punto scelto divide un giro di bassi. Scegli la fine del brano.',
                            'This splits a bass group. Append at end.',
                            'O ponto divide um grupo de baixos. Insira no fim.'),
                        style: const TextStyle(color: Palette.bassRed)),
                  if (webText)
                    Text(tr(
                        'Righe di accordi rilevate. Converti per controllare gli abbinamenti.',
                        'Chord lines detected. Convert to check placement.',
                        'Linhas de acordes detectadas. Converta para conferir.'))
                  else if (_vocal && chords.isEmpty && error == null)
                    Text(tr(
                        'Scrivi la sigla prima della sillaba, ad esempio [C]la [G7]la.',
                        'Put chords before syllables, e.g. [C]la [G7]la.',
                        'Use a cifra antes da sílaba, por exemplo [C]la [G7]la.')),
                  if (entries.isNotEmpty) ...[
                    if (showBass)
                      CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: _addBass && !blocked,
                          onChanged: blocked
                              ? null
                              : (v) => setState(() => _addBass = v!),
                          title: Text(blocked
                              ? tr(
                                  'Bassi esistenti mantenuti',
                                  'Keep existing bass',
                                  'Baixos existentes mantidos')
                              : tr(
                                  'Aggiungi i bassi Stradella suggeriti',
                                  'Add suggested Stradella bass',
                                  'Incluir baixos Stradella sugeridos'))),
                    if (chords.length > 1 && !_melody)
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(children: [
                            const Icon(Icons.circle,
                                color: Color(0xff46bb8c), size: 12),
                            Text(tr('  Dito fermo      ', '  Hold      ',
                                '  Dedo parado      ')),
                            const Icon(Icons.circle,
                                color: Color(0xffe58042), size: 12),
                            Text(tr('  Dito da spostare', '  Move',
                                '  Mover o dedo')),
                          ])),
                    for (final (i, e) in entries.indexed)
                      if (e.isText)
                        Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(e.label!,
                                style: TextStyle(
                                    fontWeight: e.lyric == null
                                        ? FontWeight.bold
                                        : FontWeight.normal)))
                      else
                        _preview(e, i == 0 ? null : entries[i - 1], indices[i]!,
                            chords[indices[i]!], bass[i]),
                  ],
                ]))),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(state.tr.cancel)),
              const SizedBox(width: 12),
              FilledButton.icon(
                  icon: const Icon(Icons.check, size: 18),
                  label: Text(_melody
                      ? tr('Applica', 'Apply', 'Aplicar')
                      : tr('Inserisci', 'Insert', 'Inserir')),
                  onPressed: valid
                      ? () => Navigator.pop(
                          context,
                          Arrangement(
                              start: _start,
                              insert: !_melody,
                              melody: entries,
                              bass: _addBass ? bass.values.toList() : []))
                      : null),
            ]),
          ]),
    );
    return Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: Palette.panel,
        child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: browserOpen ? 1760 : 790,
                maxHeight: browserOpen ? double.infinity : 780),
            child: Row(children: [
              if (browserOpen) ...[
                Expanded(
                    child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: FlowBrowser(
                            tr: tr,
                            onClose: () => setState(() => _browser = false)))),
                const VerticalDivider(width: 1, color: Palette.brassDim),
              ],
              if (browserOpen)
                SizedBox(
                    width: (MediaQuery.sizeOf(context).width * .45)
                        .clamp(496.0, 740.0),
                    child: editor)
              else
                Expanded(child: editor),
            ])));
  }
}
