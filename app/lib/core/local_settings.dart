import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/voice_service.dart';
import '../cloud/linked_box.dart';

/// Nadpisywany w main() gotową instancją SharedPreferences.
final prefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('prefsProvider'));

final localSettingsProvider = Provider<LocalSettings>((ref) => LocalSettings(ref.watch(prefsProvider)));

/// To, co telefon pamięta lokalnie: token parowania, ostatnie pudełko, głos,
/// pudełka, z których dostaje powiadomienia.
class LocalSettings {
  LocalSettings(this._prefs);

  final SharedPreferences _prefs;

  static const _kToken = 'token';
  static const _kLastBox = 'lastBox';
  static const _kBoxNames = 'boxNames';
  static const _kVoiceLanguage = 'voiceLanguage';
  static const _kVoiceName = 'voiceName';
  static const _kVoiceLocale = 'voiceLocale';
  static const _kVoiceRate = 'voiceRate';
  static const _kVoicePitch = 'voicePitch';
  static const _kPhoneId = 'phoneId';
  static const _kPhoneName = 'phoneName';
  static const _kLinkedBoxes = 'linkedBoxes';
  static const _kUploadSpeed = 'uploadSpeed';

  /// Tajny token parowania z pudełkami (32 znaki hex), tworzony raz.
  String get token => _random(_kToken, 16);

  /// Identyfikator telefonu na serwerze powiadomień (16 znaków hex). Osobny,
  /// bo token parowania nie powinien wychodzić poza Bluetooth.
  String get phoneId => _random(_kPhoneId, 8);

  String _random(String name, int bytes) {
    final saved = _prefs.getString(name);
    if (saved != null && saved.length == bytes * 2) return saved;
    final random = Random.secure();
    final value = List.generate(bytes, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    _prefs.setString(name, value);
    return value;
  }

  /// Podpis opiekuna w powiadomieniach („Mama idzie”).
  String get phoneName => _prefs.getString(_kPhoneName) ?? '';

  Future<void> setPhoneName(String name) => _prefs.setString(_kPhoneName, name.trim());

  /// Zmierzona szybkość wysyłania do pudełka (B/s), do szacowania czasu.
  int get uploadSpeed => _prefs.getInt(_kUploadSpeed) ?? 20000;

  Future<void> setUploadSpeed(int bytesPerSecond) => _prefs.setInt(_kUploadSpeed, bytesPerSecond.clamp(1000, 500000).toInt());

  List<LinkedBox> get linkedBoxes {
    final raw = _prefs.getString(_kLinkedBoxes);
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is Map<String, dynamic>) LinkedBox.fromJson(item),
        ];
      }
    } catch (_) {}
    return const [];
  }

  Future<void> setLinkedBoxes(List<LinkedBox> boxes) =>
      _prefs.setString(_kLinkedBoxes, jsonEncode([for (final box in boxes) box.toJson()]));

  String? get lastBoxId => _prefs.getString(_kLastBox);

  Future<void> setLastBox(String? deviceId) async {
    if (deviceId == null) {
      await _prefs.remove(_kLastBox);
    } else {
      await _prefs.setString(_kLastBox, deviceId);
    }
  }

  Map<String, String> get _names {
    final raw = _prefs.getString(_kBoxNames);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return decoded.map((k, v) => MapEntry('$k', '$v'));
    } catch (_) {}
    return {};
  }

  /// Nazwa pudełka nadana w aplikacji (pokazywana na liście przy wyszukiwaniu).
  String? boxName(String deviceId) => _names[deviceId];

  Future<void> setBoxName(String deviceId, String name) async {
    final names = _names;
    if (name.trim().isEmpty) {
      names.remove(deviceId);
    } else {
      names[deviceId] = name.trim();
    }
    await _prefs.setString(_kBoxNames, jsonEncode(names));
  }

  VoiceSettings get voice => VoiceSettings(
        language: _prefs.getString(_kVoiceLanguage),
        voiceName: _prefs.getString(_kVoiceName),
        voiceLocale: _prefs.getString(_kVoiceLocale),
        rate: _prefs.getDouble(_kVoiceRate) ?? 0.5,
        pitch: _prefs.getDouble(_kVoicePitch) ?? 1.0,
      );

  Future<void> setVoice(VoiceSettings value) async {
    final language = value.language;
    if (language == null) {
      await _prefs.remove(_kVoiceLanguage);
    } else {
      await _prefs.setString(_kVoiceLanguage, language);
    }
    final name = value.voiceName;
    final locale = value.voiceLocale;
    if (name == null) {
      await _prefs.remove(_kVoiceName);
    } else {
      await _prefs.setString(_kVoiceName, name);
    }
    if (locale == null) {
      await _prefs.remove(_kVoiceLocale);
    } else {
      await _prefs.setString(_kVoiceLocale, locale);
    }
    await _prefs.setDouble(_kVoiceRate, value.rate);
    await _prefs.setDouble(_kVoicePitch, value.pitch);
  }
}
