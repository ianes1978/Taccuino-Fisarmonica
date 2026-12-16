import 'package:flutter_test/flutter_test.dart';
import '../lib/models/entry.dart';
import '../lib/models/notation.dart';
import '../lib/widgets/score_entry_editor.dart';
import '../lib/widgets/desktop_score.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../lib/models/saved_song.dart';
import '../lib/state/app_state.dart';
import '../lib/services/song_pdf.dart';
import '../lib/widgets/score_gaps.dart';

void main() {
  test('Run positions follow performance order including repeated pitches', () {
    final state = AppState()..audioOn = false;
    state.sequence.add(parseScoreEntry('{G4 C4 G4}')!);
    expect(state.runPositions, {67: [1, 3], 60: [2]});
    state.sequence.add(parseScoreEntry('[C4 G4]')!);
    expect(state.runPositions, isEmpty);
  });
  testWidgets('Typing after a bass selection writes the left hand and leaves the melody intact', (tester) async {
    final state = AppState()..audioOn = false;
    state.loadSong(SavedSong(name: 'Test', savedAt: '', entries: [Entry.single(60), Entry.single(64)]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AnimatedBuilder(
      animation: state, builder: (_, __) => DesktopScore(editor: const SizedBox(),
        state: state, revision: state.documentRevision, title: 'Test', onSave: () {}, onSaveAs: () {})))));
    state.beginScoreBassRange(0, 1);
    await tester.pump();
    await tester.pump();
    final field = find.byKey(const ValueKey('score-bass-input'));
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await tester.enterText(field, 'C XYZ');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(state.bassSeq, isEmpty);
    expect(field, findsOneWidget);
    await tester.enterText(field, 'C CM G7');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(field, findsNothing);
    expect(state.sequence.map((e) => e.midis.single), [60, 64]);
    expect(state.bassSeq.single.basses, [12, 24, 55]);
    expect(state.bassSeq.single.anchorSpan, 2);
    state.beginScoreBassRange(0, 1);
    await tester.pump();
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, 'C CM G7');
    await tester.enterText(field, 'C Db G7');
    tester.widget<TextField>(field).controller!.selection = const TextSelection.collapsed(offset: 4);
    await tester.pump();
    await tester.tap(find.text('Dbm'));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, 'C Dbm G7');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(state.bassSeq.single.basses, [12, 37, 55]);
    expect(formatBassPattern(state.bassSeq.single, italian: false), 'C Dbm G7');
    expect(state.bassSeq.single.anchorSpan, 2);
    state.undo();
    expect(state.bassSeq.single.basses, [12, 24, 55]);
    state.undo();
    expect(state.bassSeq, isEmpty);
    expect(parseBassPattern('Do DoM Sol7')!.codes, [12, 24, 55]);
    for (var code = 0; code < 72; code++) {
      expect(parseBassPattern(bassLabel(code, italian: false))!.codes, [code]);
    }
    await tester.pumpWidget(const SizedBox());
  });
  test('Enharmonic spellings survive save, reload and rendering', () {
    final parsed = parseBassPattern('Dbm C#m Mi♭7 Fa♯M')!;
    expect(parsed.codes[0], parsed.codes[1]);
    final bass = Entry.bass(parsed.codes)..flats = parsed.flats;
    expect(formatBassPattern(Entry.fromJson(bass.toJson()), italian: false), 'Dbm C#m Eb7 F#M');
    bass.removeBassAt(1);
    expect(formatBassPattern(bass, italian: true), 'Rebm Mib7 Fa#M');
    final run = parseScoreEntry('{D♭4 C#4 E♭4}')!;
    expect(run.midis, [61, 61, 63]);
    expect(formatEntry(Entry.fromJson(run.toJson()), italian: false), '{Db4 C#4 Eb4}');
    expect(formatEntry(parseScoreEntry('[Bb4 Db4]')!, italian: false), '[Db4 Bb4]');
    expect(bassCompletions('D♭', italian: false), contains('Dbm'));
  });
  test('Select a span, enter a bass pattern and resize without crossing another group', () {
    final state = AppState()..audioOn = false;
    state.loadSong(SavedSong(name: 'Test', savedAt: '', entries: [
      for (int i = 0; i < 7; i++) Entry.single(60 + i)
    ], bassEntries: [Entry.bass([19], anchorStart: 5)]));
    state.beginScoreBassRange(3, 1);
    expect((state.bassSelStart, state.bassSelEnd), (1, 3));
    expect(state.hasUnsavedChanges, isFalse);
    state.onBassTap(12);
    state.onBassTap(24);
    expect(state.bassSeq.first.basses, [12, 24]);
    final group = state.bassSeq.first;
    expect(state.scoreBassRange(3, 6, resizing: group), (1, 4));
    expect(group.anchorSpan, 3);
    state.setBassRangeEdge(leftEdge: false, index: 6);
    expect(group.anchorEnd, 5);
    state.undo();
    expect(state.bassSeq.first.anchorEnd, 4);
    state.redo();
    state.finishScoreBassRange();
    expect(state.hasBassRange, isFalse);
    state.onBassTap(36);
    expect(state.bassSeq.first.basses, [12, 24]);
    state.beginScoreBassRange(5, 5);
    expect(state.selectedBass, 1);
    state.beginScoreBassRange(0, 6);
    expect((state.bassSelStart, state.bassSelEnd), (0, 0));
  });
  test('Insertion caret follows printed rows and skips bass annotations', () {
    ScoreRegion box(int i, double x, double y, {bool bass = false}) =>
        (page: 0, index: i, bass: bass, x: x, y: y, w: .12, h: .03);
    final gaps = scoreGaps([box(0, .1, .2), box(0, .1, .24, bass: true),
      box(1, .24, .2), box(2, .1, .3)]);
    expect(gaps.map((g) => g.index), [0, 1, 2, 2, 3]);
    expect(gaps[1].rect.left, closeTo(.22, .00001));
    expect(gaps[1].rect.right, .24);
    final state = AppState()..audioOn = false;
    state.writeScoreEntry(Entry.single(60));
    state.writeScoreEntry(Entry.single(64));
    state.writeScoreEntry(Entry.single(62), insertIndex: gaps[1].index);
    expect(state.sequence.map((e) => e.midis.single), [60, 62, 64]);
    state.undo();
    expect(state.sequence.map((e) => e.midis.single), [60, 64]);
  });
  testWidgets('Type in place, cross a block boundary, add fingering and cancel', (tester) async {
    final state = AppState()..audioOn = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AnimatedBuilder(
      animation: state, builder: (_, __) => DesktopScore(editor: const SizedBox(),
        state: state, revision: state.documentRevision, title: 'Test',
        onSave: () {}, onSaveAs: () {})))));
    await tester.tap(find.byType(IconButton).first);
    await tester.pump();
    await tester.pump();
    final field = find.byType(TextField);
    expect(find.byType(Dialog), findsNothing);
    await tester.enterText(field, '{C D C}');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump();
    expect(state.sequence.single.midis, [60, 62, 60]);
    TextEditingController controller() => tester.widget<TextField>(field).controller!;
    expect(controller().text, '');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(controller().text, '{C4 D4 C4}');
    expect(controller().selection.extentOffset, controller().text.length);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(controller().selection.extentOffset, controller().text.length - 1);
    await tester.enterText(field, '{C(1) D(2) C(1)}');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(state.sequence.single.fingers, {60: 1, 62: 2});
    expect(controller().text, '');
    await tester.enterText(field, 'E');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(field, findsNothing);
    expect(state.sequence.length, 1);
    await tester.tap(find.byType(IconButton).first);
    await tester.pump();
    await tester.pump();
    await tester.enterText(field, 'C#4');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump();
    expect(state.sequence[state.sequence.length - 2].midis, [61]);
    expect(state.sequence.last.isLineBreak, isTrue);
    await tester.enterText(field, '# Seconda parte');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(state.sequence.last.label, 'Seconda parte');
    state.undo();
    expect(state.sequence.last.isLineBreak, isTrue);
    state.undo();
    expect(state.sequence.length, 1);
    await tester.pumpWidget(const SizedBox());
  });
  test('Keyboard notation preserves grouping, repeated notes and optional fingers', () {
    final state = AppState()..audioOn = false;
    expect(state.italian, isFalse);
    final chord = parseScoreEntry('[C E G]')!;
    expect(chord.midis, [60, 64, 67]);
    state.writeScoreEntry(chord);
    state.saveCurrentAs('Chord');
    state.writeScoreEntry(parseScoreEntry('[C(1) E G(5-4)]--')!, replaceIndex: 0);
    expect(state.sequence.length, 1);
    expect(state.highlightedFingers2[67], 4);
    state.undo();
    expect(state.hasUnsavedChanges, isFalse);
    expect(state.sequence.single.fingers, isEmpty);
    state.writeScoreEntry(parseScoreEntry('{D C D}')!);
    expect(state.sequence.last.midis, [62, 60, 62]);
    final single = Entry.fromJson(parseScoreEntry('[C]')!.toJson());
    expect(formatEntry(single, italian: false), '[C4]');
    for (final invalid in ['[C E', '[]', 'C(7)', 'C8', '{D E]', 'C D']) {
      expect(parseScoreEntry(invalid), isNull);
    }
  });

  test('Opening and typing over a paired bracket leaves the caret inside then outside', () {
    final formatter = ScoreDelimiterFormatter();
    TextEditingValue at(String s, int offset) => TextEditingValue(text: s,
        selection: TextSelection.collapsed(offset: offset));
    expect(formatter.formatEditUpdate(at('', 0), at('[', 1)), at('[]', 1));
    expect(formatter.formatEditUpdate(at('[C]', 2), at('[C]]', 3)), at('[C]', 3));
  });
  test('Edit, undo, redo and save a separate song with both hands', () {
    final state = AppState()..audioOn = false;
    final original = SavedSong(name: 'Original', savedAt: '', entries: [Entry.single(60)],
        bassEntries: [Entry.bass([12], anchorStart: 0)]);
    state.addImportedSong(original);
    state.loadSong(original);
    state.selectEntry(0);
    expect(state.highlightedBassCodes, {12});
    expect(state.hasUnsavedChanges, isFalse);
    expect(state.canUndo, isFalse);
    state.transposeFocusedNote(1);
    expect(state.highlightedMidis, {61});
    expect(state.hasUnsavedChanges, isTrue);
    state.undo();
    expect(state.highlightedMidis, {60});
    expect(state.hasUnsavedChanges, isFalse);
    state.redo();
    state.saveCurrentAs('Variation');
    expect(state.songs.first.entries.single.midis, [60]);
    expect(state.songs.last.entries.single.midis, [61]);
    expect(state.hasUnsavedChanges, isFalse);
    state.undo();
    expect(state.hasUnsavedChanges, isTrue);
    state.redo();
    expect(state.hasUnsavedChanges, isFalse);
    state.toggleBassMode();
    state.selectBassEntry(0, playSound: false);
    state.onBassTap(24);
    expect(state.bassSeq.single.basses, [12, 24]);
    state.undo();
    expect(state.bassSeq.single.basses, [12]);
    state.onBassTap(36);
    expect(state.canRedo, isFalse);
    state.loadSong(original);
    expect(state.canUndo, isFalse);
    expect(state.highlightedMidis, {60});
  });
}
