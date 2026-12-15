import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/entry.dart';
import '../models/notation.dart';

/// Inserisce il delimitatore di chiusura e permette di oltrepassarlo digitandolo.
class ScoreDelimiterFormatter extends TextInputFormatter {
  static const pairs = {'[': ']', '{': '}', '(': ')'};

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue value) {
    final cursor = value.selection.extentOffset;
    if (!value.composing.isCollapsed || !oldValue.selection.isCollapsed ||
        !value.selection.isCollapsed || cursor <= 0 ||
        cursor != oldValue.selection.extentOffset + 1 ||
        value.text.length != oldValue.text.length + 1) return value;
    final char = value.text[cursor - 1];
    final closing = pairs[char];
    if (closing != null) {
      return value.copyWith(text: value.text.replaceRange(cursor, cursor, closing));
    }
    if (pairs.containsValue(char) && cursor < value.text.length && value.text[cursor] == char) {
      return value.copyWith(text: oldValue.text);
    }
    return value;
  }
}

class ScoreEntryEditor extends StatefulWidget {
  const ScoreEntryEditor({super.key, required this.position, required this.initial,
    required this.language, required this.cancel});
  final Offset position;
  final String initial;
  final String language;
  final String cancel;

  @override
  State<ScoreEntryEditor> createState() => _ScoreEntryEditorState();
}

class _ScoreEntryEditorState extends State<ScoreEntryEditor> {
  late final TextEditingController _text;
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    final closing = ScoreDelimiterFormatter.pairs[widget.initial];
    _text = TextEditingController.fromValue(TextEditingValue(
        text: widget.initial + (closing ?? ''),
        selection: TextSelection.collapsed(offset: widget.initial.length)));
  }

  void _apply() {
    final entry = parseScoreEntry(_text.text);
    if (entry == null) {
      setState(() => _invalid = true);
    } else {
      Navigator.pop(context, entry);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (hint, error, apply) = switch (widget.language) {
      'it' => ('Nota o blocco', 'Controlla note (B3–C6), parentesi e dita (1–5).', 'Applica'),
      'pt' => ('Nota ou bloco', 'Verifique as notas (B3–C6), os delimitadores e os dedos (1–5).', 'Aplicar'),
      _ => ('Note or group', 'Check notes (B3–C6), brackets and fingers (1–5).', 'Apply'),
    };
    return SafeArea(child: LayoutBuilder(builder: (context, area) {
      final width = math.min(430.0, area.maxWidth);
      return Stack(children: [Positioned(
        left: widget.position.dx.clamp(0.0, area.maxWidth - width),
        top: widget.position.dy.clamp(0.0, math.max(0.0, area.maxHeight - 155)),
        width: width,
        child: Material(elevation: 8, borderRadius: BorderRadius.circular(8),
          child: Padding(padding: const EdgeInsets.all(10), child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              TextField(autofocus: true, controller: _text,
                inputFormatters: [ScoreDelimiterFormatter()],
                onChanged: (_) { if (_invalid) setState(() => _invalid = false); },
                onSubmitted: (_) => _apply(),
                decoration: InputDecoration(labelText: hint, hintText: 'C   [C E G]   {C D C}',
                  errorText: _invalid ? error : null)),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(onPressed: () => Navigator.pop(context), child: Text(widget.cancel)),
                TextButton(onPressed: _apply, child: Text('$apply ↵')),
              ]),
            ]))),
      )]);
    }));
  }
}
