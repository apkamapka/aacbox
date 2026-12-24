import 'dart:io';

import 'package:aacbox_native/aacbox_native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../box/protocol.dart';
import 'pcm.dart';

/// Plik dźwiękowy wybrany z telefonu i fragment, który ma zagrać pudełko.
class ImportedSound {
  final String path;
  final String name; // nazwa pliku bez rozszerzenia
  final Duration total;
  final Duration start;
  final Duration end;

  const ImportedSound({
    required this.path,
    required this.name,
    required this.total,
    required this.start,
    required this.end,
  });

  /// Cały plik albo pierwsze 10 minut.
  factory ImportedSound.whole({required String path, required String name, required Duration total}) => ImportedSound(
        path: path,
        name: name,
        total: total,
        start: Duration.zero,
        end: total > BoxLimits.maxSound ? BoxLimits.maxSound : total,
      );

  Duration get length => end - start;

  static const _shortest = Duration(milliseconds: 500);

  // Dłuższe pliki tniemy co do sekundy, żeby czasy na ekranie się zgadzały.
  Duration _snap(Duration time) {
    if (time >= total) return total;
    return total.inSeconds < 30 ? time : Duration(seconds: (time.inMilliseconds / 1000).round());
  }

  /// Nowe krańce z suwaka. Fragment dłuższy niż 10 minut przesuwa drugi koniec,
  /// a zbyt krótki nie zmienia się wcale.
  ImportedSound withRange(Duration newStart, Duration newEnd) {
    var s = _snap(newStart), e = _snap(newEnd);
    if (e - s > BoxLimits.maxSound) {
      if (s != start) {
        e = s + BoxLimits.maxSound;
      } else {
        s = e - BoxLimits.maxSound;
      }
    }
    if (e - s < (total < _shortest ? total : _shortest)) return this;
    return ImportedSound(path: path, name: name, total: total, start: s, end: e);
  }
}

/// Dlaczego nie da się użyć pliku.
enum ImportProblem { unreadable, silent, cancelled }

class ImportException implements Exception {
  final ImportProblem problem;
  const ImportException(this.problem);

  @override
  String toString() => 'ImportException(${problem.name})';
}

class SoundImport {
  SoundImport._();

  /// Wybór pliku. null = użytkownik zrezygnował.
  static Future<ImportedSound?> pick() async {
    // iPhone otwiera przy typie „audio” bibliotekę Apple Music (chronione utwory),
    // więc tam pokazujemy aplikację Pliki z listą rozszerzeń.
    final result = Platform.isIOS
        ? await FilePicker.platform.pickFiles(
            type: FileType.custom,
            allowedExtensions: const ['mp3', 'm4a', 'aac', 'wav', 'aif', 'aiff', 'caf', 'flac', 'mp4'],
          )
        : await FilePicker.platform.pickFiles(type: FileType.audio);
    final file = result?.files.single;
    final path = file?.path;
    if (file == null || path == null) return null;
    final Duration total;
    try {
      total = await AacboxNative.audioDuration(path);
    } on PlatformException catch (e) {
      debugPrint('aacbox: plik dźwiękowy: $e');
      throw const ImportException(ImportProblem.unreadable);
    }
    if (total < const Duration(milliseconds: 100)) throw const ImportException(ImportProblem.unreadable);
    final dot = file.name.lastIndexOf('.');
    return ImportedSound.whole(path: path, name: dot > 0 ? file.name.substring(0, dot) : file.name, total: total);
  }

  /// Wybrany fragment w formacie pudełka. [onProgress] dostaje 0…1.
  static Future<BoxSound> prepare(ImportedSound sound, {void Function(double progress)? onProgress}) async {
    final dir = await getTemporaryDirectory();
    final target = '${dir.path}/aacbox_import_${DateTime.now().microsecondsSinceEpoch}.pcm';
    try {
      await AacboxNative.decodeAudio(sound.path, target, start: sound.start, end: sound.end, onProgress: onProgress);
      final result = await compute(_finish, (target, BoxLimits.maxSound.inSeconds * AudioPrep.targetRate));
      if (result == null) throw const ImportException(ImportProblem.silent);
      return result;
    } on PlatformException catch (e) {
      debugPrint('aacbox: dekodowanie: $e');
      throw ImportException(e.code == 'cancelled' ? ImportProblem.cancelled : ImportProblem.unreadable);
    } finally {
      try {
        await File(target).delete();
      } catch (_) {}
    }
  }

  static Future<void> cancelPrepare() => AacboxNative.cancelDecode();

  /// Kasuje kopie wybranych plików (system robi je w pamięci podręcznej aplikacji).
  static Future<void> cleanUp() async {
    try {
      await FilePicker.platform.clearTemporaryFiles();
    } catch (_) {}
  }
}

// W osobnym wątku: 10 minut to 19 MB próbek.
BoxSound? _finish((String, int) args) {
  final (path, maxSamples) = args;
  final samples = int16View(File(path).readAsBytesSync());
  final ready = AudioPrep.finish(samples, trim: false, fadeMs: 30, maxSamples: maxSamples);
  return ready.isEmpty ? null : BoxSound.from(ready, packed: true);
}
