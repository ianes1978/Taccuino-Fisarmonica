import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';

import '../lib/chord_flow/sheet.dart';
import '../lib/models/entry.dart';
import '../lib/models/notation.dart';
import '../lib/models/saved_song.dart';
import '../lib/services/song_pdf.dart';
import '../lib/state/app_state.dart';
import '../lib/widgets/bass_board.dart';
import '../lib/widgets/desktop_score.dart';

// Solo il rasterizzatore nativo è sostituito. Le coordinate cliccabili
// vengono prodotte dal PDF vero, comprese le miniature dei bassi.
class _Printing extends PrintingPlatform {
  @override
  Stream<PdfRaster> raster(
      Uint8List document, List<int>? pages, double dpi) async* {
    yield PngPdfRaster(
        1,
        1,
        base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppState example() {
  final state = AppState()
    ..uiLang = 'it'
    ..audioOn = false;
  final data =
      FlowSheet.chordPro('{comment: A}\n[C]uno [C]due\n{comment: B}\n[C]tre')
          .arrange({});
  state.loadSong(SavedSong(name: 'Prima', savedAt: '', entries: data));
  state.setScoreGuides(VocalLayout.grouped, BassGuide.pair);
  return state;
}

Future<void> mount(WidgetTester tester, AppState state,
    {bool withBoard = false}) async {
  await tester.binding.setSurfaceSize(const Size(1400, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: AnimatedBuilder(
              animation: state,
              builder: (_, __) => DesktopScore(
                  editor: withBoard
                      ? BassBoard(
                          italian: state.italian,
                          labelStyle: const TextStyle(),
                          fitHeight: true,
                          highlighted: state.highlightedBassCodes,
                          onTap: (code) {
                            if (!state.bassMode) state.toggleBassMode();
                            state.onBassTap(code);
                          })
                      : const SizedBox(),
                  state: state,
                  revision: state.documentRevision,
                  title: state.loadedName ?? 'Prova',
                  onSave: () async {
                    if (state.loadedName != null)
                      state.saveCurrentAs(state.loadedName!);
                  },
                  onSaveAs: () async {})))));
  await tester.pump();
}

void main() {
  test(
      'Modifica circoscritta al blocco, annullamento unico, ritorno al suggerimento',
      () {
    final s = example();
    expect(s.vocalBassTargets(1), [1, 2]);
    expect(s.editVocalBass(1, [12, 24, 19], wholeBlock: true), isTrue);
    expect(s.bassSeq.map((g) => g.anchorStart), [1, 2]);
    expect(s.vocalHintAt(4)!.written, isFalse);
    expect(s.hasUnsavedChanges, isTrue);
    s.undo();
    expect(s.bassSeq, isEmpty);
    expect(s.hasUnsavedChanges, isFalse);
    s.redo();
    expect(s.bassSeq.length, 2);
    s.editVocalBass(2, [], wholeBlock: false);
    expect(s.vocalHintAt(2)!.written, isFalse);
    expect(s.vocalHintAt(1)!.written, isTrue);
    expect(s.vocalBassTargets(2), [2]);
    s.saveCurrentAs('Prima');
    s.newScore();
    expect(s.isEmpty, isTrue);
    expect(s.hasUnsavedChanges, isFalse);
    expect(s.loadedName, isNull);
    expect(s.canUndo || s.canRedo, isFalse);
    s.writeScoreEntry(Entry.single(65));
    expect(s.loadedName, isNull);
    s.saveCurrentAs('Seconda');
    expect(s.songs.length, 2);
    s.loadSong(s.songs.first);
    expect(s.bassSeq.single.anchorStart, 1);
    expect(s.bassSeq.single.basses, [12, 24, 19]);
    s.setScoreGuides(VocalLayout.detailed, BassGuide.pair);
    expect(s.vocalBassTargets(2), [2]);
  });

  test(
      'La zona di modifica è limitata alla parte Stradella anche sulle pagine successive',
      () async {
    final entries =
        FlowSheet.chordPro('[C]test\n' * 28 + '[G7]fine').arrange({});
    final diagrams = <ScoreRegion>[];
    final bass = <ScoreRegion>[];
    await buildSongPdf(
        entries: entries,
        bassEntries: [],
        heading: 'Prova',
        italian: false,
        language: 'it',
        vocalLayout: VocalLayout.grouped,
        bassGuide: BassGuide.fifth,
        diagramRegions: diagrams,
        bassDiagramRegions: bass);
    expect(bass.length, diagrams.length);
    expect(bass.last.page, greaterThan(0));
    for (final b in bass) {
      final d =
          diagrams.singleWhere((v) => v.page == b.page && v.index == b.index);
      expect(b.y, greaterThan(d.y));
      expect(b.y + b.h, closeTo(d.y + d.h, .00001));
      expect(b.x, closeTo(d.x, .00001));
    }
  });

  testWidgets(
      'Nuovo spartito, annulla, salva con nome interrotto, salva e riparti',
      (tester) async {
    final s = example();
    s.editVocalBass(1, [12], wholeBlock: false);
    await mount(tester, s);
    Future<void> animateDialog() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    await tester.tap(find.text('Nuovo spartito'));
    await animateDialog();
    await tester.tap(find.text('Annulla'));
    await animateDialog();
    expect(s.hasUnsavedChanges, isTrue);
    await tester.tap(find.text('Nuovo spartito'));
    await animateDialog();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Salva con nome')));
    await animateDialog();
    expect(s.loadedName, 'Prima');
    expect(s.hasUnsavedChanges, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await animateDialog();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Salva')));
    await animateDialog();
    expect(s.isEmpty, isTrue);
    expect(s.loadedName, isNull);
    expect(s.songs.single.bassEntries.single.basses, [12]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'I pulsanti Stradella compilano solo la bozza della miniatura attiva',
      (tester) async {
    final previous = PrintingPlatform.instance;
    PrintingPlatform.instance = _Printing();
    addTearDown(() {
      PrintingPlatform.instance = previous;
    });
    final s = example()..practiceMode = true;
    await mount(tester, s, withBoard: true);
    final diagram = find.byKey(const ValueKey('bass-diagram-0-1'));
    final field = find.byKey(const ValueKey('score-bass-input'));
    TextField input() => tester.widget<TextField>(field);
    Future<void> open() async {
      await tester.pump(const Duration(milliseconds: 200));
      for (var n = 0; n < 80 && diagram.evaluate().isEmpty; n++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.tap(diagram);
      await tester.pump(const Duration(milliseconds: 70));
      await tester.tap(diagram);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
    }

    Future<void> press(int code) async {
      await tester.tap(find.byKey(ValueKey('stradella-$code')),
          kind: PointerDeviceKind.mouse);
      await tester.pump();
      await tester.pump();
    }

    await open();
    expect(input().controller!.text, 'C CM');
    final before = s.documentRevision;
    await press(19);
    expect(input().controller!.text.trim(), 'G');
    await press(55);
    await press(55);
    expect(input().controller!.text.trim(), 'G G7 G7');
    expect(input().focusNode!.hasFocus, isTrue);
    expect(s.bassMode, isFalse);
    expect(s.bassSeq, isEmpty);
    expect(s.documentRevision, before);
    await tester.tap(find.byKey(const ValueKey('guide-bass-backspace')));
    await tester.pump();
    expect(input().controller!.text.trim(), 'G G7');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 360));
    expect(s.hasUnsavedChanges, isFalse);
    expect(s.canUndo, isFalse);
    await open();
    await press(12);
    await press(24);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(s.bassSeq.map((e) => e.anchorStart), [1, 2]);
    expect(s.bassSeq.first.basses, [12, 24]);
    expect(s.bassMode, isFalse);
    await open();
    await press(19);
    expect(input().controller!.text.trim(), 'C CM G');
    await tester.enterText(field, 'C CM G CM');
    input().controller!.selection =
        const TextSelection(baseOffset: 5, extentOffset: 6);
    await press(9);
    expect(input().controller!.text.trim(), 'C CM c# CM');
    await tester.tap(find.byTooltip('Applica'));
    await tester.pump();
    expect(s.bassSeq.first.basses, [12, 24, 9, 24]);
    s.undo();
    expect(s.bassSeq.first.basses, [12, 24]);
    await tester.pump();
    await press(19);
    expect(s.bassMode, isTrue);
    expect(s.bassSeq.first.basses, [12, 24]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Doppio clic sulla bottoniera, modifica diretta o Esc',
      (tester) async {
    final previous = PrintingPlatform.instance;
    PrintingPlatform.instance = _Printing();
    addTearDown(() {
      PrintingPlatform.instance = previous;
    });
    final s = example();
    await mount(tester, s);
    final diagram = find.byKey(const ValueKey('bass-diagram-0-1'));
    final field = find.byKey(const ValueKey('score-bass-input'));
    await tester.pump(const Duration(milliseconds: 200));
    for (var i = 0; i < 80 && diagram.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(diagram, findsOneWidget);
    Future<void> edit() async {
      await tester.tap(diagram);
      await tester.pump(const Duration(milliseconds: 70));
      await tester.tap(diagram);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, 'C CM');
      expect(find.byType(Checkbox), findsOneWidget);
    }

    await edit();
    await tester.enterText(field, 'C CM G');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 360));
    expect(s.bassSeq, isEmpty);
    expect(field, findsNothing);
    await edit();
    await tester.enterText(field, 'C CM G CM');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(s.bassSeq.map((e) => e.anchorStart), [1, 2]);
    expect(s.bassSeq.first.basses, [12, 24, 19, 24]);
    expect(s.hasUnsavedChanges, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
