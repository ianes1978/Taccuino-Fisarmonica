import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../state/app_state.dart';

String newScoreLabel(AppState state) =>
    switch (resolveLanguageCode(state.uiLang)) {
      'it' => 'Nuovo spartito',
      'pt' => 'Nova partitura',
      _ => 'New score',
    };

enum _Choice { save, saveAs, discard }

Future<bool> requestNewScore(BuildContext context, AppState state,
    FutureOr<void> Function() save, FutureOr<void> Function() saveAs) async {
  if (state.hasUnsavedChanges) {
    final revision = state.documentRevision;
    final tr = state.tr;
    final question = switch (resolveLanguageCode(state.uiLang)) {
      'it' => 'Vuoi salvare le modifiche prima di aprire uno spartito vuoto?',
      'pt' => 'Salvar as alterações antes de abrir uma partitura em branco?',
      _ => 'Save changes before opening a blank score?',
    };
    final choice = await showDialog<_Choice>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr.unsaved),
        content: Text([
          if (state.loadedName != null) state.loadedName!,
          question
        ].join('\n\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog), child: Text(tr.cancel)),
          TextButton(
              onPressed: () => Navigator.pop(dialog, _Choice.discard),
              child: Text(tr.discard)),
          if (state.loadedName != null)
            TextButton(
                onPressed: () => Navigator.pop(dialog, _Choice.saveAs),
                child: Text(tr.menuSaveAs)),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, _Choice.save),
              child: Text(tr.save)),
        ],
      ),
    );
    if (choice == null ||
        !context.mounted ||
        state.documentRevision != revision) return false;
    if (choice != _Choice.discard) {
      await (choice == _Choice.saveAs ? saveAs : save)();
      // Annullare il nome o la conferma di sovrascrittura lascia aperta la bozza.
      if (!context.mounted ||
          state.hasUnsavedChanges ||
          state.documentRevision != revision) return false;
    }
  }
  state.newScore();
  return true;
}
