import 'dart:convert';

import '../models/entry.dart';
import 'arrangement.dart';
import 'theory.dart';

final _tag = RegExp(r'^\{\s*([^:}]+?)(?:\s*:\s*([^}]*))?\s*\}$');
final _inline = RegExp(r'\[([^\[\]]*)\]');
final _separator = RegExp(r'[\s,|]+');

/// Mantiene anche le ripetizioni: ogni sigla è un attacco distinto nel testo.
class FlowSheet {
  final chords = <Chord>[];
  final _lines = <Entry>[];

  Chord _read(String token) {
    final chord = parseChord(token);
    if (chord == null) throw FormatException(token);
    chords.add(chord);
    return chord;
  }

  FlowSheet.progression(String input, {String title = ''}) {
    if (title.trim().isNotEmpty) _lines.add(Entry.text(title.trim()));
    for (final token in input.split(_separator).where((s) => s.isNotEmpty)) {
      _lines.add(Entry(midis: [])..harmony = _read(token).symbol);
    }
  }

  FlowSheet.chordPro(String input, {String language = 'it'}) {
    final (chorus, verse) = switch (language) {
      'it' => ('Ritornello', 'Strofa'),
      'pt' => ('Refrão', 'Estrofe'),
      _ => ('Chorus', 'Verse'),
    };
    int? chorusStart;
    List<Entry> refrain = [];
    for (var line
        in const LineSplitter().convert(input.replaceFirst('\uFEFF', ''))) {
      line = line.trimRight().replaceAll('\t', '    ');
      if (line.trimLeft().startsWith('#')) continue;
      final tag = _tag.firstMatch(line.trim());
      if (tag != null) {
        final value = tag[2]?.trim() ?? '';
        final key = tag[1]!.toLowerCase();
        if (key == 'soc' || key == 'start_of_chorus') {
          chorusStart = _lines.length;
        } else if ((key == 'eoc' || key == 'end_of_chorus') &&
            chorusStart != null) {
          refrain = _lines.sublist(chorusStart);
          chorusStart = null;
        } else if (key == 'chorus' && refrain.isNotEmpty) {
          for (final e in refrain) {
            if (e.harmony != null) _read(e.harmony!);
            _lines.add(e);
          }
          continue;
        }
        final heading = switch (key) {
          't' ||
          'title' ||
          'st' ||
          'subtitle' ||
          'comment' ||
          'c' ||
          'artist' =>
            value,
          'soc' ||
          'start_of_chorus' ||
          'chorus' =>
            value.isEmpty ? chorus : value,
          'sov' || 'start_of_verse' => value.isEmpty ? verse : value,
          'sob' || 'start_of_bridge' => value.isEmpty ? 'Bridge' : value,
          _ => '',
        };
        if (heading.isNotEmpty) _lines.add(Entry.text(heading));
        continue;
      }
      if (line.startsWith('(') && line.endsWith(')')) {
        final tokens = line
            .substring(1, line.length - 1)
            .split(_separator)
            .where((s) => s.isNotEmpty);
        if (tokens.isNotEmpty && tokens.every((t) => parseChord(t) != null)) {
          line = tokens.map((t) => '[$t]').join();
        }
      }
      final matches = _inline.allMatches(line).toList();
      if (line.replaceAll(_inline, '').contains(RegExp(r'[\[\]]'))) {
        throw FormatException(line);
      }
      if (matches.isEmpty) {
        if (line.isNotEmpty || _lines.isNotEmpty) {
          _lines.add(Entry.text(line)..lyric = '');
        }
        continue;
      }
      for (final (i, match) in matches.indexed) {
        final end = i + 1 < matches.length ? matches[i + 1].start : line.length;
        final chord = _read(match[1]!.trim());
        _lines.add(Entry(midis: [])
          ..harmony = chord.symbol
          ..leadIn = i == 0 ? line.substring(0, match.start) : null
          ..lyric = line.substring(match.end, end));
      }
    }
  }

  List<Entry> arrange(Map<int, List<int>> locked) {
    final notes = optimize([
      for (final (i, chord) in chords.indexed)
        if (locked.containsKey(i)) [locked[i]!] else candidates(chord)
    ]);
    var next = 0;
    return _lines.map((line) {
      if (line.isText) return Entry.text(line.label!)..lyric = line.lyric;
      final i = next++;
      return voicedEntry(chords[i], notes[i])
        ..harmony = line.harmony
        ..leadIn = line.leadIn
        ..lyric = line.lyric;
    }).toList();
  }
}
