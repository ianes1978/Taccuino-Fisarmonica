import 'package:flutter_test/flutter_test.dart';
import '../lib/models/entry.dart';
import '../lib/models/saved_song.dart';
import '../lib/state/app_state.dart';

void main() {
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
