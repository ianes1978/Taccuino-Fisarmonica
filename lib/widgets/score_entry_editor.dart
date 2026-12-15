import 'package:flutter/material.dart';
import 'package:flutter/services.dart';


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

/// Campo di testo inserito nella riga dello spartito.
class ScoreEntryEditor extends StatelessWidget {
  const ScoreEntryEditor({super.key, required this.controller, required this.focus,
    required this.size, required this.invalid, required this.onChange,
    required this.onSubmit, required this.onOutside});
  final TextEditingController controller;
  final FocusNode focus;
  final double size;
  final bool invalid;
  final ValueChanged<String> onChange;
  final VoidCallback onSubmit;
  final VoidCallback onOutside;

  @override
  Widget build(BuildContext context) => Material(color: Colors.white, child: TextField(
    controller: controller, focusNode: focus, inputFormatters: [ScoreDelimiterFormatter()],
    onChanged: onChange, onSubmitted: (_) => onSubmit(), onTapOutside: (_) => onOutside(),
    onEditingComplete: () {}, cursorColor: const Color(0xff006ac1),
    style: TextStyle(color: Colors.black, fontFamily: 'Courier New', fontSize: size),
    decoration: InputDecoration(isDense: true, filled: true, fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
      enabledBorder: const UnderlineInputBorder(),
      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(width: 2,
        color: invalid ? Colors.red : const Color(0xff006ac1)))),
  ));
}
