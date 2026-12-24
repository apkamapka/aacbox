import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'pcm.dart';

/// Nagrywanie własnego głosu (WAV 16 kHz mono).
class RecorderService {
  final AudioRecorder _recorder = AudioRecorder();
  String? _path;

  /// false = brak zgody na mikrofon.
  Future<bool> start() async {
    if (!await _recorder.hasPermission()) return false;
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/aacbox_rec_${DateTime.now().microsecondsSinceEpoch}.wav';
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1),
      path: path,
    );
    _path = path;
    return true;
  }

  Stream<Amplitude> amplitude() => _recorder.onAmplitudeChanged(const Duration(milliseconds: 120));

  /// Kończy nagranie i przygotowuje je dla pudełka (najwyżej [max]).
  /// null = nie nagrało się, pusta lista = sama cisza.
  Future<Int16List?> stop({required Duration max}) async {
    final path = await _recorder.stop() ?? _path;
    _path = null;
    if (path == null) return null;
    final file = File(path);
    try {
      if (!await file.exists()) return null;
      return await compute(_prepare, (path, max.inSeconds * AudioPrep.targetRate));
    } finally {
      await _deleteQuietly(file);
    }
  }

  Future<void> cancel() async {
    try {
      await _recorder.cancel();
    } catch (_) {}
    _path = null;
  }

  Future<void> dispose() => _recorder.dispose();
}

// W osobnym wątku: 10 minut nagrania to 19 MB.
Int16List _prepare((String, int) args) {
  final (path, maxSamples) = args;
  final bytes = File(path).readAsBytesSync();
  final samples = Wav.samples16k(bytes);
  if (samples != null) return AudioPrep.finish(samples, maxGain: 8, maxSamples: maxSamples);
  final speech = AudioPrep.speech(Wav.decode(bytes), maxGain: 8);
  return speech.length > maxSamples ? speech.sublist(0, maxSamples) : speech;
}

/// Odsłuch w telefonie: przygotowane próbki albo fragment pliku.
class PreviewPlayer {
  final AudioPlayer _player = AudioPlayer();
  final _playing = ValueNotifier<bool>(false);
  final _position = ValueNotifier<Duration>(Duration.zero);
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<void>? _completeSub;
  Duration? _end;
  File? _file;

  PreviewPlayer() {
    _positionSub = _player.onPositionChanged.listen((position) {
      if (!_playing.value) return;
      _position.value = position;
      final end = _end;
      if (end != null && position >= end) unawaited(stop());
    });
    _completeSub = _player.onPlayerComplete.listen((_) => _playing.value = false);
  }

  ValueListenable<bool> get playing => _playing;
  ValueListenable<Duration> get position => _position;

  Future<void> playSamples(Int16List samples) async {
    await stop();
    await _deleteFile();
    final dir = await getTemporaryDirectory();
    // Za każdym razem nowa nazwa: odtwarzacz nie podmienia źródła o tej samej ścieżce.
    final file = File('${dir.path}/aacbox_preview_${DateTime.now().microsecondsSinceEpoch}.wav');
    await file.writeAsBytes(Wav.encode(samples, AudioPrep.targetRate), flush: true);
    _file = file;
    await _play(file.path, Duration.zero, null);
  }

  Future<void> playFile(String path, {required Duration start, required Duration end}) async {
    await stop();
    await _play(path, start, end);
  }

  Future<void> _play(String path, Duration start, Duration? end) async {
    _end = end;
    _position.value = start;
    await _player.play(DeviceFileSource(path), position: start);
    _playing.value = true;
  }

  Future<void> stop() async {
    _playing.value = false;
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _positionSub?.cancel();
    await _completeSub?.cancel();
    await _player.dispose();
    await _deleteFile();
  }

  Future<void> _deleteFile() async {
    final file = _file;
    _file = null;
    if (file != null) await _deleteQuietly(file);
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    await file.delete();
  } catch (_) {}
}
