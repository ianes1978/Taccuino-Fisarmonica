import 'dart:convert';

import 'package:characters/characters.dart';

import 'theory.dart';

final _hidden = RegExp(r'[\u200B\u200E\u200F\u2060\uFEFF]');
final _spaces = RegExp(r'[\u00A0\u2000-\u200A\u202F]');
final _bold = RegExp(r'\*\*([^*\r\n]+)\*\*');
final _section = RegExp(r'^\s*\[([^\[\]]+)\]\s*(.*)$');
final _token = RegExp(r'[^\s,|]+');
final _source = RegExp(r'^(?:source|fonte)\s*:\s*(.*)$', caseSensitive: false);
final _unknownChord =
    RegExp(r'^[A-G][#b♯♭]?(?:m|maj|dim|sus|add|aug)?[\d()+#b°ø/-]+$');

String _clean(String line) {
  final text = line
      .replaceAll(_hidden, '')
      .replaceAll(_spaces, ' ')
      .replaceAllMapped(_bold, (m) => m[1]!)
      .replaceAllMapped(RegExp(r'\\([#.*\[\]])'), (m) => m[1]!)
      .replaceFirst(RegExp(r'\\+\s*$'), '')
      .trimRight();
  if (!text.contains('\t')) return text;
  final result = StringBuffer();
  for (final char in text.characters) {
    if (char == '\t') {
      result.write(' ' * (4 - result.length % 4));
    } else {
      result.write(char);
    }
  }
  return result.toString();
}

bool _isChord(String word) {
  // Non scambiare articoli e congiunzioni minuscoli per sigle.
  if (word.isEmpty || word[0] == word[0].toLowerCase()) return false;
  return parseChord(word) != null || _unknownChord.hasMatch(word);
}

typedef _Position = ({int column, String symbol});

List<_Position> _row(String line) {
  final notes = <_Position>[];
  for (final token in _token.allMatches(line)) {
    final symbol = token[0]!;
    final parts = _isChord(symbol) ? [symbol] : symbol.split('-');
    if (!parts.every(_isChord)) return const [];
    var column = line.substring(0, token.start).characters.length;
    for (final part in parts) {
      notes.add((column: column, symbol: part));
      column += part.characters.length + 1;
    }
  }
  return notes;
}

enum WebAlignment { auto, columns, words }

bool needsWebConversion(String input) {
  for (final raw in const LineSplitter().convert(input)) {
    final line = _clean(raw);
    if (line.isEmpty) continue;
    final heading = _section.firstMatch(line);
    if (heading != null &&
        parseChord(heading[1]!) == null &&
        (heading[2]!.isEmpty || _row(heading[2]!).isNotEmpty)) {
      return true;
    }
    if (_row(line).isNotEmpty ||
        line.startsWith('# ') && _row(line.substring(2)).isNotEmpty) {
      return true;
    }
  }
  return false;
}

List<_Position> _distribute(List<_Position> notes, String line) {
  final words = RegExp(r'\S+').allMatches(line).toList();
  if (words.isEmpty) return notes;
  return [
    for (final (i, note) in notes.indexed)
      (
        column: line
            .substring(0, words[i * words.length ~/ notes.length].start)
            .characters
            .length,
        symbol: note.symbol
      )
  ];
}

/// Il testo sul web indica gli attacchi mediante spazi. Misuriamo le colonne
/// dopo aver tolto la formattazione, prima di togliere il rientro del verso.
String _align(List<_Position> notes, String line, {bool fitLastWord = false}) {
  final chars = line.characters.toList();
  final result = StringBuffer();
  var pos = 0;
  for (final note in notes) {
    final column = fitLastWord && note.column >= chars.length
        ? chars.lastIndexOf(' ') + 1
        : note.column;
    while (pos < chars.length && pos < column) {
      result.write(chars[pos++]);
    }
    result.write('[${note.symbol}]');
  }
  result.write(chars.skip(pos).join());
  return result.toString();
}

/// I cambi sezione e le righe strumentali chiudono la riga di sigle
/// precedente. Nessun accordo va perso se manca il verso sottostante.
String webToChordPro(String input,
    {WebAlignment alignment = WebAlignment.auto}) {
  final lines = const LineSplitter().convert(input).map(_clean).toList();
  final output = <String>[];
  var pending = <_Position>[];
  var compact = false;
  void flush([String text = '']) {
    final distribute = alignment == WebAlignment.words ||
        (alignment == WebAlignment.auto && compact);
    if (pending.isNotEmpty) {
      output.add(_align(distribute ? _distribute(pending, text) : pending, text,
          fitLastWord: alignment == WebAlignment.auto));
    }
    pending = [];
  }

  for (final line in lines) {
    final text = line.trim();
    if (text.isEmpty) continue;
    final source = _source.firstMatch(text);
    if (source != null) {
      flush();
      output.add('{source: ${source[1]!}}');
      continue;
    }
    if (text.startsWith('#')) {
      flush();
      final body = text.replaceFirst(RegExp(r'^#+\s*'), '');
      final notes = _row(body);
      if (body.isNotEmpty) output.add(notes.isEmpty ? body : _align(notes, ''));
      continue;
    }
    final heading = _section.firstMatch(line);
    if (heading != null &&
        !_isChord(heading[1]!.trim()) &&
        (heading[2]!.isEmpty || _row(heading[2]!).isNotEmpty)) {
      flush();
      if (output.isNotEmpty) output.add('');
      output.add('{comment: ${heading[1]!.trim()}}');
      final notes = _row(heading[2]!);
      if (notes.isNotEmpty) output.add(_align(notes, ''));
      continue;
    }
    if (text.startsWith('(') && text.endsWith(')')) {
      final notes = _row(text.substring(1, text.length - 1));
      if (notes.isNotEmpty) {
        flush();
        output.add(_align(notes, ''));
        continue;
      }
    }
    if (text.startsWith('{') || text.contains('[')) {
      flush();
      output.add(line);
      continue;
    }
    final notes = _row(line);
    if (notes.isNotEmpty) {
      flush();
      pending = notes;
      compact =
          notes.length > 1 && !line.startsWith(' ') && !line.contains('  ');
    } else if (pending.isNotEmpty) {
      flush(line);
    } else {
      output.add(line);
    }
  }
  flush();
  return output.join('\n');
}
