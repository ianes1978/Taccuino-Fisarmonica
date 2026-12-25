import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/chord_flow/arrangement.dart';
import '../lib/chord_flow/sheet.dart';
import '../lib/chord_flow/theory.dart';
import '../lib/chord_flow/web_text.dart';
import '../lib/widgets/flow_browser.dart';
import '../lib/models/entry.dart';
import '../lib/models/notation.dart';
import '../lib/models/saved_song.dart';
import '../lib/services/song_pdf.dart';
import '../lib/state/app_state.dart';
import '../lib/widgets/desktop_score.dart';
import '../lib/widgets/score_print.dart';

class _ChordPicker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final bytes = utf8.encode('{title: Cantato}\nA [C]la [G7]la');
    if (!withData || !allowedExtensions!.contains('cho')) return null;
    return FilePickerResult(
        [PlatformFile(name: 'prova.cho', size: bytes.length, bytes: bytes)]);
  }
}

void main() {
  test('Pagina generica, sigle in colonna e titoli con spazi invisibili', () {
    const raw = '\u200b[Intro]\u00a0**D**  **Bm**\r\n\r\n[Prima parte]\n'
        '**D**    **C#7**\n\nLuna chiara\n\u200b  **G**\nVènti\n( D G D )\n[Final] D';
    expect(needsWebConversion(raw), isTrue);
    final text = webToChordPro(raw);
    expect(
        text,
        '{comment: Intro}\n[D][Bm]\n\n{comment: Prima parte}\n'
        '[D]Luna [C#7]chiara\nVè[G]nti\n[D][G][D]\n\n{comment: Final}\n[D]');
    expect(FlowSheet.chordPro(text).chords.length, 9);
    expect(needsWebConversion(text), isFalse);
    expect(browserAddress(''), isNull);
    expect(browserAddress('javascript:alert(1)'), isNull);
    expect(browserAddress('file:///tmp'), isNull);
    expect(browserAddress('esempio.test/pagina')?.scheme, 'https');
    expect(
        browserAddress('[test](https://esempio.test/pagina)')?.path, '/pagina');
  });

  test('Spazi compatti, trattini, a capo Markdown e accordi ripetuti', () {
    const input =
        '# D-Bm-G-A7-D-D\\\nD\\\nBlu\\\nG A7 D-D\\\nUno due tre quattro\\\n'
        '\\# D-G-D-D\\\n\\# voce finale\\\nSource: esempio\\.test\\';
    final text = webToChordPro(input);
    expect(
        text,
        '[D][Bm][G][A7][D][D]\n[D]Blu\n[G]Uno [A7]due [D]tre [D]quattro\n'
        '[D][G][D][D]\nvoce finale\n{source: esempio.test}');
    expect(FlowSheet.chordPro(text).chords.length, 15);
    expect(webToChordPro('C G\nprova lunga', alignment: WebAlignment.columns),
        '[C]pr[G]ova lunga');
    expect(
        webToChordPro('C        G\nprova lunga', alignment: WebAlignment.words),
        '[C]prova [G]lunga');
  });

  test('Rivolti, vincoli e grafia sul manuale Si3-Do6', () {
    final sheet = FlowSheet.progression('C Am | Dm, G7 C');
    final entries = sheet.arrange({
      0: [60, 64, 67]
    });
    expect(entries.first.midis, [60, 64, 67]);
    expect(entries.first.fingers, {60: 1, 64: 3, 67: 5});
    expect(entries.map((e) => e.harmony), ['C', 'Am', 'Dm', 'G7', 'C']);
    for (final (i, e) in entries.indexed) {
      expect(e.midis.every((v) => v >= 59 && v <= 84), isTrue);
      expect(e.midis.map((v) => v % 12),
          unorderedEquals(sheet.chords[i].pitchClasses));
    }
    expect(parseChord('Sibm')!.pitchClasses, parseChord('A#m')!.pitchClasses);
    expect(parseChord('B7')!.root, 11);
    expect(parseChord('C7M')!.symbol, 'Cmaj7');
    expect(bassSuggestion(parseChord('F/A')!, 1).basses, [21, 29]);
    expect(
        formatEntry(voicedEntry(parseChord('C7')!, [60, 64, 67, 70]),
            italian: false),
        contains('Bb4'));
    expect(stationaryFingers(entries.first, entries.first),
        {60: true, 64: true, 67: true});
    expect(() => FlowSheet.chordPro('[C]x [X]y'), throwsFormatException);
    expect(() => FlowSheet.chordPro('[C]x [D'), throwsFormatException);
    final repeated =
        FlowSheet.chordPro('{soc}\n[C]la\n{eoc}\n{chorus}').arrange({});
    expect(repeated.map((e) => e.harmony), [null, 'C', null, 'C']);
    expect(repeated.last.lyric, 'la');
  });

  test(
      'Nota al canto, dita e durata sono vincoli. Le altre voci restano singole',
      () {
    final original = parseScoreEntry('Bb4(5-4)--')!;
    final result = harmonizedNote(original, parseChord('Eb')!)!;
    expect(result.midis, [63, 67, 70]);
    expect(formatEntry(result, italian: false), '[Eb4(1) G4(3) Bb4(5-4)]--');
    expect(original.midis, [70]);
    for (final source in ['B3', 'C4', 'D5', '{C5 G4 C5}', '[G4 C5]']) {
      expect(
          harmonizedNote(parseScoreEntry(source)!, parseChord('C')!), isNull);
    }
  });

  test('Testo, prefisso, ripetizioni e bersagli PDF anche su pagine successive',
      () async {
    final input = '{title: Prova}\n' + 'A [C]pas[C]si, [F/A]sì\n[G7][C]\n' * 12;
    final entries = FlowSheet.chordPro(input).arrange({});
    expect(entries[1].leadIn, 'A ');
    expect(entries[1].lyric, 'pas');
    expect(entries[2].leadIn, isNull);
    expect(entries[2].harmony, 'C');
    expect(entries[3].lyric, 'sì');
    expect(entries[4].leadIn, '');
    final regions = <ScoreRegion>[];
    await buildSongPdf(
        entries: entries,
        bassEntries: [],
        heading: 'Prova',
        italian: false,
        language: 'it',
        regions: regions);
    expect(regions.map((r) => r.index),
        orderedEquals(Iterable.generate(entries.length)));
    expect(regions.last.page, greaterThan(0));
    for (final r in regions) {
      expect(r.w, greaterThan(0));
      expect(r.h, greaterThan(0));
      expect(r.x + r.w, lessThanOrEqualTo(1));
      expect(r.y + r.h, lessThanOrEqualTo(1));
    }
  });

  test('Bassi facoltativi, quinte, rivolti ed enarmonie nel cantato', () {
    String suggested(String symbol, BassGuide guide) {
      final e = Entry.single(60)
        ..lyric = ''
        ..harmony = symbol;
      final hint = vocalBassHint(e, 0, [], guide)!;
      expect(hint.written, isFalse);
      return formatBassPattern(hint.pattern, italian: false);
    }

    expect(suggested('E', BassGuide.pair), 'E EM');
    expect(suggested('G#m', BassGuide.fifth), 'G# G#m D# G#m');
    expect(suggested('Db', BassGuide.fifth), 'Db DbM Ab DbM');
    expect(suggested('C/G', BassGuide.fifth), 'G CM C CM');
    expect(suggested('Bb7', BassGuide.waltz), 'Bb Bb7 Bb7');
    expect(suggested('Asus4', BassGuide.pair), 'A');
  });

  test('La guida cambia i pulsanti illuminati senza scrivere o salvare', () {
    final state = AppState()..audioOn = false;
    final entries = FlowSheet.chordPro('[C][C][C]').arrange({});
    final existing = Entry.bass([12, 24, 16], anchorStart: 1, anchorSpan: 2);
    state.loadSong(SavedSong(
        name: 'Test', savedAt: '', entries: entries, bassEntries: [existing]));
    state.selectEntry(0);
    final revision = state.documentRevision;
    expect(state.highlightedBassCodes, isEmpty);
    state.setScoreGuides(VocalLayout.grouped, BassGuide.fifth);
    expect(state.highlightedBassCodes, {12, 24, 19});
    state.selectEntry(2);
    expect(state.highlightedBassCodes, {12, 24, 16});
    state.setScoreGuides(VocalLayout.grouped, BassGuide.off);
    expect(state.highlightedBassCodes, {12, 24, 16});
    expect(state.bassSeq.single.basses, [12, 24, 16]);
    expect(state.documentRevision, revision);
    expect(state.hasUnsavedChanges, isFalse);
    expect(state.canUndo, isFalse);
  });

  test('Due giri diversi sotto la stessa posizione restano distinti', () async {
    final entries = FlowSheet.chordPro('[C][C][C]').arrange({});
    final existing = Entry.bass([12, 24, 16], anchorStart: 1, anchorSpan: 2);
    final diagrams = <ScoreRegion>[];
    await buildSongPdf(
        entries: entries,
        bassEntries: [existing],
        heading: 'Prova',
        italian: true,
        language: 'it',
        vocalLayout: VocalLayout.grouped,
        bassGuide: BassGuide.pair,
        diagramRegions: diagrams);
    expect(diagrams.map((r) => r.index), [0, 1]);
    expect(diagrams.first.h, greaterThan(0.12));
    final notes = <ScoreRegion>[];
    await buildSongPdf(
        entries: FlowSheet.chordPro('[C]' * 32).arrange({}),
        bassEntries: [],
        heading: 'Prova',
        italian: false,
        language: 'it',
        vocalLayout: VocalLayout.detailed,
        bassGuide: BassGuide.fifth,
        regions: notes);
    expect(notes.map((r) => r.index), orderedEquals(Iterable.generate(32)));
    expect(notes.last.page, greaterThan(0));
    expect(notes.every((r) => r.y + r.h < 0.97), isTrue);
  });

  test('Un blocco su più pagine ripete tutte le posizioni in ordine', () async {
    final entries = FlowSheet.chordPro('{comment: A}\n[D]inizio\n' +
            '[C]riga [F]di [G7]prova\n' * 57 +
            '[Am]fine')
        .arrange({});
    final regions = <ScoreRegion>[];
    final diagrams = <ScoreRegion>[];
    await buildSongPdf(
        entries: entries,
        bassEntries: [],
        heading: 'Prova',
        italian: false,
        language: 'it',
        vocalLayout: VocalLayout.grouped,
        regions: regions,
        diagramRegions: diagrams);
    expect(regions.map((r) => r.index),
        orderedEquals(Iterable.generate(entries.length)));
    final pages = regions.map((r) => r.page).toSet();
    expect(pages.length, greaterThanOrEqualTo(3));
    expect(diagrams.map((r) => r.page).toSet(), pages);
    String key(int index) {
      final e = entries[index];
      return '${e.harmony} ${e.midis} ${e.fingers}';
    }

    final full = <String, int>{};
    for (final r in regions) {
      if (entries[r.index].harmony != null) {
        full.putIfAbsent(key(r.index), () => r.index);
      }
    }
    for (final page in pages) {
      final rows = regions.where((r) => r.page == page);
      final local = diagrams.where((r) => r.page == page);
      final expected = <String, int>{};
      for (final r in rows) {
        final e = entries[r.index];
        if (e.harmony != null) {
          expected.putIfAbsent(key(r.index), () => r.index);
        }
      }
      expect(
          local.map((r) => r.index),
          orderedEquals([
            for (final chord in full.entries)
              expected[chord.key] ?? chord.value,
          ]));
      expect(entries[local.first.index].harmony, 'D');
      expect(entries[local.last.index].harmony, 'Am');
      expect(local.first.y, greaterThan(rows.last.y + rows.last.h));
      expect(local.last.y + local.last.h, lessThan(0.96));
    }
    regions.clear();
    diagrams.clear();
    await buildSongPdf(
        entries: entries,
        bassEntries: [],
        heading: 'Prova',
        italian: false,
        language: 'it',
        vocalLayout: VocalLayout.pageChords,
        regions: regions,
        diagramRegions: diagrams);
    for (final page in regions.map((r) => r.page).toSet()) {
      final expected = <String, int>{};
      for (final r in regions.where((r) => r.page == page)) {
        if (entries[r.index].harmony != null) {
          expected.putIfAbsent(key(r.index), () => r.index);
        }
      }
      final local = diagrams.where((r) => r.page == page);
      expect(local.map((r) => r.index), orderedEquals(expected.values));
      expect(local.last.y + local.last.h, lessThan(0.96));
    }
    expect(diagrams.where((r) => entries[r.index].harmony == 'Am').length, 1);
  });

  test('Due blocchi sulla stessa pagina e diteggiature distinte', () async {
    final entries =
        FlowSheet.chordPro('{comment: A}\n[C][C][C]\n{comment: B}\n[C][C]')
            .arrange({});
    entries[3].fingers[entries[3].midis.first] = 2;
    final regions = <ScoreRegion>[];
    final diagrams = <ScoreRegion>[];
    await buildSongPdf(
        entries: entries,
        bassEntries: [],
        heading: 'Prova',
        italian: false,
        language: 'it',
        vocalLayout: VocalLayout.grouped,
        regions: regions,
        diagramRegions: diagrams);
    expect(diagrams.map((r) => r.index), [1, 3, 5]);
    expect(diagrams.first.y + diagrams.first.h, lessThan(regions[4].y));
    expect(diagrams.last.y, greaterThan(regions.last.y));
  });

  final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');

  test('Due pagine per foglio con ultimo foglio dispari', () async {
    final bytes = await pairedPages([png, png, png]);
    final pdf = latin1.decode(bytes);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf).length, 2);
  });

  testWidgets('Anteprima A4 aggiorna il numero di fogli senza stampare',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ScorePrint(
      title: 'Prova',
      language: 'it',
      bytes: Uint8List(0),
      pages: [png, png, png],
    ))));
    expect(find.textContaining('Fogli  3'), findsOneWidget);
    await tester.tap(find.text('2 per foglio'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Fogli  2'), findsOneWidget);
    expect(find.text('Salva PDF'), findsOneWidget);
    expect(find.text('Stampa'), findsOneWidget);
    await tester.tap(find.text('1 pagina'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Fogli  3'), findsOneWidget);
  });

  // La rasterizzazione asincrona dello spartito lascia lo spinner attivo
  // nel test. Avanza solo il tempo di apertura/chiusura del dialogo.
  Future<void> animate(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  Future<AppState> open(WidgetTester tester) async {
    final state = AppState()
      ..audioOn = false
      ..uiLang = 'it';
    state.loadSong(SavedSong(name: 'Prova', savedAt: '', entries: [
      Entry.single(67, len: 2),
      Entry.single(69),
      Entry.run([67, 69, 67])
    ], bassEntries: [
      Entry.bass([21], anchorStart: 2)
    ]));
    state.selectEntry(0);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AnimatedBuilder(
                animation: state,
                builder: (_, __) => DesktopScore(
                    editor: const SizedBox(),
                    state: state,
                    revision: state.documentRevision,
                    title: 'Test',
                    onSave: () {},
                    onSaveAs: () {})))));
    await tester.tap(find.text('Chord Flow'));
    await animate(tester);
    return state;
  }

  testWidgets(
      'Revisione del testo web senza modificare la bozza prima di Inserisci',
      (tester) async {
    final state = await open(tester);
    await tester.tap(find.text('Cantato · ChordPro'));
    await animate(tester);
    await tester.enterText(
        find.byType(TextField).first, '[Strofa]\nG C\nUna prova');
    await animate(tester);
    await tester.tap(find.text('Converti in ChordPro'));
    await animate(tester);
    expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        '{comment: Strofa}\n[G]Una [C]prova');
    await tester.enterText(find.byType(TextField).first, '[G]Una pro[C]va');
    await animate(tester);
    final editor =
        tester.widget<TextField>(find.byType(TextField).first).controller!;
    editor.selection =
        TextSelection.collapsed(offset: editor.text.indexOf('[C]') + 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(editor.text, '[G]Una pr[C]ova');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await animate(tester);
    expect(editor.text, '[G]Una pro[C]va');
    expect(state.hasUnsavedChanges, isFalse);
    await tester.tap(find.text('Inserisci'));
    await animate(tester);
    expect(state.sequence[1].lyric, 'Una pro');
    expect(state.sequence[2].lyric, 'va');
    state.undo();
    expect(state.hasUnsavedChanges, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('L’armonizzazione è facoltativa e si annulla insieme ai bassi',
      (tester) async {
    final state = await open(tester);
    await tester.enterText(find.byType(TextField).first, 'C');
    await animate(tester);
    expect(state.canUndo, isFalse);
    await tester.tap(find.byIcon(Icons.add));
    await animate(tester);
    await tester.tap(find.text('Armonizza'));
    await animate(tester);
    expect(state.sequence.first.midis, [67]);
    await tester.tap(find.text('Applica'));
    await animate(tester);
    expect(state.sequence.first.midis, [60, 64, 67]);
    expect(state.sequence.first.len, 2);
    expect(state.sequence[1].midis, [69]);
    expect(state.bassSeq.first.anchorSpan, 2);
    expect(state.hasUnsavedChanges, isTrue);
    state.undo();
    expect(state.sequence.first.midis, [67]);
    expect(state.hasUnsavedChanges, isFalse);
    expect(state.bassSeq.length, 1);
    state.redo();
    expect(state.sequence.first.harmony, 'C');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Giro con titolo, accordi ripetuti e bassi. Annulla tutto in un passo',
      (tester) async {
    final state = await open(tester);
    await tester.tap(find.text('Nuovo giro'));
    await animate(tester);
    await tester.enterText(find.byType(TextField).first, 'C Am F F');
    await tester.enterText(find.byType(TextField).last, 'Parte B');
    await animate(tester);
    await tester.tap(find.text('Inserisci'));
    await animate(tester);
    expect(state.sequence[1].label, 'Parte B');
    expect(state.sequence[2].harmony, 'C');
    expect(state.bassSeq.map((b) => b.anchorStart), [2, 3, 4, 5, 7]);
    state.undo();
    expect(state.hasUnsavedChanges, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Importazione ChordPro inserita dopo la selezione, modifica, salvataggio e riapertura',
      (tester) async {
    FilePicker.platform = _ChordPicker();
    final state = await open(tester);
    await tester.tap(find.text('Cantato · ChordPro'));
    await animate(tester);
    await tester.tap(find.text('Importa file ChordPro'));
    await animate(tester);
    await tester.tap(find.text('Inserisci'));
    await animate(tester);
    expect(state.sequence[1].label, 'Cantato');
    expect(state.sequence[2].lyric, 'la ');
    expect(state.sequence[2].leadIn, 'A ');
    expect(state.bassSeq.single.anchorStart, 5);
    expect(state.sequence.last.run, isTrue);
    state.undo();
    expect(state.sequence.length, 3);
    expect(state.bassSeq.single.anchorStart, 2);
    state.redo();
    await animate(tester);
    await tester.tap(find.text('Chord Flow'));
    await animate(tester);
    await tester.enterText(find.byType(TextField).last, 'testo ');
    await animate(tester);
    await tester.tap(find.text('Applica'));
    await animate(tester);
    state.saveCurrentAs('Prova');
    state.loadSong(SavedSong.fromJson(state.songs.single.toJson()));
    expect(state.sequence[2].lyric, 'testo ');
    expect(state.sequence[2].harmony, 'C');
    expect(state.sequence[3].harmony, 'G7');
    await tester.pumpWidget(const SizedBox());
  });
}
