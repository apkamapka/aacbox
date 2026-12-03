import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'pcm.dart';

/// Nagrywanie własnego głosu (WAV 16 kHz mono).
class RecorderService {
  final AudioRecorder _recorder = AudioRecorder();
  String? _path;

  Future<bool> hasPermission() => _recorder.hasPermission();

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

  Future<PcmAudio?> stop() async {
    final path = await _recorder.stop() ?? _path;
    _path = null;
    if (path == null) return null;
    final file = File(path);
    try {
      if (!await file.exists()) return null;
      return Wav.decode(await file.readAsBytes());
    } finally {
      try {
        await file.delete();
      } catch (_) {}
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

/// Odsłuch przygotowanego dźwięku w telefonie (dokładnie to, co zagra pudełko).
class PreviewPlayer {
  final AudioPlayer _player = AudioPlayer();
  File? _file;

  Stream<void> get onComplete => _player.onPlayerComplete;

  Future<void> playPcm16(Uint8List pcm, {int sampleRate = 16000}) async {
    await stop();
    try {
      await _file?.delete();
    } catch (_) {}
    final dir = await getTemporaryDirectory();
    // Za każdym razem nowa nazwa: odtwarzacz nie podmienia źródła o tej samej ścieżce.
    final file = File('${dir.path}/aacbox_preview_${DateTime.now().microsecondsSinceEpoch}.wav');
    await file.writeAsBytes(Wav.encodePcm16(pcm, sampleRate), flush: true);
    _file = file;
    await _player.play(DeviceFileSource(file.path));
  }

  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _player.dispose();
    try {
      await _file?.delete();
    } catch (_) {}
  }
}
