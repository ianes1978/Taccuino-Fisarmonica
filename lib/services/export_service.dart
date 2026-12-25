import 'dart:convert';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:printing/printing.dart';

import '../models/entry.dart';
import '../models/notation.dart';
import '../models/saved_song.dart';
import 'song_pdf.dart';

/// Import/Export: PDF (stampa/condivisione) e JSON (portabile).
class ExportService {
  static const String appTag = 'taccuino-fisarmonica';
  static const int formatVersion = 1;

  /// Nome file sicuro (senza caratteri problematici).
  static String safeName(String s) {
    final cleaned = s.trim().replaceAll(RegExp(r'[^\w\-. ]+'), '_');
    return cleaned.isEmpty ? 'taccuino' : cleaned;
  }

  // --- PDF -----------------------------------------------------------------

  static Future<void> exportPdf({
    required List<Entry> entries,
    required bool italian,
    required String language,
    VocalLayout vocalLayout = VocalLayout.detailed,
    BassGuide bassGuide = BassGuide.off,
    String? title,
    List<Entry> bassEntries = const [],
  }) async {
    final heading = title ?? 'Taccuino Fisarmonica';
    final bytes = await buildSongPdf(
      entries: entries,
      bassEntries: bassEntries,
      heading: heading,
      italian: italian,
      language: language,
      vocalLayout: vocalLayout,
      bassGuide: bassGuide,
    );
    await savePdf(bytes, heading);
  }

  static Future<void> savePdf(Uint8List bytes, String heading) async {
    final filename = '${safeName(heading)}.pdf';
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      final path = await FilePicker.platform.saveFile(
        fileName: filename, type: FileType.custom, allowedExtensions: ['pdf'],
      );
      if (path != null) await File(path).writeAsBytes(bytes, flush: true);
      return;
    }
    await Printing.sharePdf(bytes: bytes, filename: filename);
  }

  // --- JSON ----------------------------------------------------------------

  /// Salva bytes JSON in modo visibile all'utente:
  ///  - web: download automatico (saveFile);
  ///  - Android/desktop: dialog di sistema "Salva con nome" (saveAs).
  ///    saveFile su Android scriverebbe nella cartella privata dell'app,
  ///    invisibile all'utente — per questo l'export "sembrava non funzionare".
  static Future<void> _saveJsonBytes(String name, Uint8List bytes) async {
    if (kIsWeb) {
      await FileSaver.instance.saveFile(
        name: name,
        bytes: bytes,
        ext: 'json',
        mimeType: MimeType.json,
      );
    } else {
      await FileSaver.instance.saveAs(
        name: name,
        bytes: bytes,
        ext: 'json',
        mimeType: MimeType.json,
      );
    }
  }

  /// Esporta una musica in un file `[titolo].json` autoconsistente.
  static Future<void> exportSongJson(SavedSong song) async {
    final envelope = {
      'app': appTag,
      'version': formatVersion,
      'song': song.toJson(),
    };
    final str = const JsonEncoder.withIndent('  ').convert(envelope);
    final bytes = Uint8List.fromList(utf8.encode(str));
    await _saveJsonBytes(safeName(song.name), bytes);
  }

  /// Esporta TUTTE le musiche in un unico file `taccuino-fisarmonica.json`.
  static Future<void> exportAllSongs(List<SavedSong> songs) async {
    final envelope = {
      'app': appTag,
      'version': formatVersion,
      'songs': songs.map((s) => s.toJson()).toList(),
    };
    final str = const JsonEncoder.withIndent('  ').convert(envelope);
    final bytes = Uint8List.fromList(utf8.encode(str));
    await _saveJsonBytes('taccuino-fisarmonica', bytes);
  }

  /// Importa da un file JSON scelto dall'utente. Accetta sia un singolo brano
  /// (`song`/`entries`) sia una libreria (`songs`). Ritorna null se annullato
  /// o non valido, altrimenti la lista (1+ musiche).
  static Future<List<SavedSong>?> importSongs() async {
    // file_picker 10.x: API a istanza (la 11 passa ai metodi statici).
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return null;
    final data = res.files.first.bytes;
    if (data == null) return null;
    try {
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is! Map) return null;
      final map = decoded.cast<String, dynamic>();
      if (map['songs'] is List) {
        return (map['songs'] as List)
            .whereType<Map>()
            .map((e) => SavedSong.fromJson(e.cast<String, dynamic>()))
            .toList();
      }
      final songJson = (map['song'] is Map)
          ? (map['song'] as Map).cast<String, dynamic>()
          : map;
      if (songJson['entries'] is! List) return null;
      return [SavedSong.fromJson(songJson)];
    } catch (_) {
      return null;
    }
  }
}
