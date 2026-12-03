import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path_provider/path_provider.dart';

import 'pcm.dart';

/// Ustawienia syntezatora zapisane w telefonie.
class VoiceSettings {
  final String? language; // "pl" / "en"; null = jak język aplikacji
  final String? voiceName;
  final String? voiceLocale;
  final double rate; // 0.1–1.0, 0.5 = normalnie
  final double pitch; // 0.5–2.0

  const VoiceSettings({this.language, this.voiceName, this.voiceLocale, this.rate = 0.5, this.pitch = 1.0});

  VoiceSettings copyWith({
    String? language,
    String? voiceName,
    String? voiceLocale,
    double? rate,
    double? pitch,
    bool clearVoice = false,
  }) =>
      VoiceSettings(
        language: language ?? this.language,
        voiceName: clearVoice ? null : (voiceName ?? this.voiceName),
        voiceLocale: clearVoice ? null : (voiceLocale ?? this.voiceLocale),
        rate: rate ?? this.rate,
        pitch: pitch ?? this.pitch,
      );
}

class VoiceOption {
  final String name;
  final String locale;
  const VoiceOption(this.name, this.locale);
}

/// Systemowy syntezator mowy (jak w godoMyAAC): odsłuch w telefonie i zapis
/// do pliku, który potem trafia do pudełka.
class VoiceService {
  final FlutterTts _tts = FlutterTts();
  Future<void>? _init;
  String _language = 'pl-PL';
  String? _appliedVoice;

  Future<void> _ensureInit() => _init ??= _doInit();

  Future<void> _doInit() async {
    await _tts.awaitSpeakCompletion(true);
    await _tts.awaitSynthCompletion(true);
    await _tts.setVolume(1.0);
    if (Platform.isIOS) {
      try {
        await _tts.setSharedInstance(true);
        // Odsłuch słychać także przy wyciszonym telefonie.
        await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [IosTextToSpeechAudioCategoryOptions.duckOthers],
        );
      } catch (e) {
        debugPrint('aacbox: ustawienia dźwięku iOS: $e');
      }
    }
  }

  /// Język z ustawień aplikacji (pl-PL / en-US) i wybrany głos.
  Future<void> apply(VoiceSettings settings, String languageTag) async {
    await _ensureInit();
    _language = languageTag;
    try {
      await _tts.setSpeechRate(settings.rate.clamp(0.1, 1.0).toDouble());
      await _tts.setPitch(settings.pitch.clamp(0.5, 2.0).toDouble());
      final name = settings.voiceName;
      if (name != null && name.isNotEmpty) {
        await _tts.setVoice({'name': name, 'locale': settings.voiceLocale ?? languageTag});
        _appliedVoice = name;
      } else {
        if (_appliedVoice != null) await _tts.clearVoice();
        _appliedVoice = null;
        await _tts.setLanguage(languageTag);
      }
    } catch (e) {
      debugPrint('aacbox: ustawienia głosu: $e');
    }
  }

  /// Głosy dla języka (np. "pl"), posortowane po nazwie.
  Future<List<VoiceOption>> voices(String languageCode) async {
    await _ensureInit();
    try {
      final raw = await _tts.getVoices;
      if (raw is! List) return [];
      final list = <VoiceOption>[];
      for (final v in raw) {
        if (v is! Map) continue;
        final name = v['name']?.toString() ?? '';
        final locale = v['locale']?.toString() ?? '';
        if (name.isEmpty) continue;
        if (!locale.toLowerCase().replaceAll('_', '-').startsWith(languageCode.toLowerCase())) continue;
        list.add(VoiceOption(name, locale));
      }
      list.sort((a, b) => a.name.compareTo(b.name));
      return list;
    } catch (_) {
      return [];
    }
  }

  /// Odsłuch w telefonie.
  Future<void> speak(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    await _ensureInit();
    await _tts.stop();
    final words = clean.split(RegExp(r'\s+')).length;
    await _tts.speak(clean).timeout(Duration(milliseconds: 4000 + words * 1500), onTimeout: () => 0);
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }

  /// Synteza do pliku WAV i odczyt próbek.
  Future<PcmAudio> synthesize(String text) async {
    await _ensureInit();
    await _tts.stop();
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/aacbox_tts_${DateTime.now().microsecondsSinceEpoch}.wav');
    try {
      final done = Completer<Object?>();
      final pending = _tts.synthesizeToFile(text.trim(), file.path, true);
      unawaited(pending.then((value) {
        if (!done.isCompleted) done.complete(value);
      }, onError: (Object error) {
        if (!done.isCompleted) done.complete(error);
      }));
      await _waitForFile(file, done);
      final bytes = await file.readAsBytes();
      return Wav.decode(bytes);
    } finally {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// Czeka, aż plik będzie gotowy. Na iOS zgłoszenie końca bywa spóźnione
  /// albo nie przychodzi, więc patrzymy też, czy plik przestał rosnąć.
  Future<void> _waitForFile(File file, Completer<Object?> done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    DateTime? finishedAt;
    var lastSize = -1;
    var stableTicks = 0;
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final size = await file.exists() ? await file.length() : -1;
      stableTicks = size > 44 && size == lastSize ? stableTicks + 1 : 0;
      lastSize = size;
      if (done.isCompleted) {
        final since = finishedAt ??= DateTime.now();
        if (size > 44 && stableTicks >= 1) return;
        final result = await done.future;
        final failed = result is! int || result != 1;
        if (failed && DateTime.now().difference(since) > const Duration(milliseconds: 1500)) {
          throw StateError('TTS: nie udało się zapisać mowy ($result)');
        }
      } else if (stableTicks >= 8) {
        return; // ok. 1,2 s bez zmian: plik gotowy
      }
    }
    throw StateError('TTS: za długo czekam na plik z mową');
  }
}
