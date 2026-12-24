// Model danych pudełka i protokół BLE (docs/protocol.md w repo).
import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;

class BoxUuids {
  BoxUuids._();

  static const service = 'a7c80001-5b1e-4e2c-9f4a-3d6b8e1aacb0';
  static const command = 'a7c80002-5b1e-4e2c-9f4a-3d6b8e1aacb0';
  static const events = 'a7c80003-5b1e-4e2c-9f4a-3d6b8e1aacb0';
  static const data = 'a7c80004-5b1e-4e2c-9f4a-3d6b8e1aacb0';
}

class BoxLimits {
  BoxLimits._();

  static const maxSound = Duration(minutes: 10);
  static const maxImageBytes = 65536;

  /// Dłuższy dźwięk gra raz i milknie po zdjęciu karty (LONG_SOUND_MS w pudełku).
  static const longSound = Duration(seconds: 15);

  /// Program pudełka 1.0: krótkie nagrania bez kompresji, bez plików i powiadomień.
  static const oldMaxSound = Duration(seconds: 15);
  static const maxNameBytes = 24;
  static const maxLabelChars = 40;
  static const maxLabelBytes = 80;
  static const maxTextChars = 120;
  static const maxTextBytes = 300;
  static const maxCommandBytes = 512;
}

/// Komenda `card`. Pudełko przyjmuje komendy do 512 bajtów, więc długie teksty
/// (np. nazwa pliku albo same emoji) są skracane.
Map<String, dynamic> cardCommand({
  required String id,
  required String label,
  required String text,
  required SoundKind kind,
  required bool notify,
}) {
  final command = {
    'op': 'card',
    'id': id,
    'label': clipUtf8(label, BoxLimits.maxLabelBytes),
    'text': clipUtf8(text, BoxLimits.maxTextBytes),
    'kind': kind.code,
    'ntf': notify ? 1 : 0,
  };
  // Znaki takie jak " zajmują w JSON-ie więcej miejsca.
  while (utf8.encode(jsonEncode(command)).length > BoxLimits.maxCommandBytes && command['text'] != '') {
    final shorter = command['text']! as String;
    command['text'] = clipUtf8(shorter, utf8.encode(shorter).length - 8);
  }
  return command;
}

/// Skraca tekst do [maxBytes] bajtów UTF-8, nie rozcinając znaków.
String clipUtf8(String value, int maxBytes) {
  if (utf8.encode(value).length <= maxBytes) return value;
  final out = StringBuffer();
  var used = 0;
  for (final char in value.characters) {
    used += utf8.encode(char).length;
    if (used > maxBytes) break;
    out.write(char);
  }
  return out.toString();
}

/// Błąd zgłoszony przez pudełko (kod z protokołu) albo przez połączenie.
class BoxException implements Exception {
  final String code;
  const BoxException(this.code);

  @override
  String toString() => 'BoxException($code)';
}

int _int(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
String _str(Object? v) => v is String ? v : '';

/// Skąd jest dźwięk karty.
enum SoundKind {
  speech('tts'), // syntezator
  recording('rec'), // mikrofon telefonu
  file('file'); // plik z telefonu (MP3…)

  final String code;
  const SoundKind(this.code);

  static SoundKind fromCode(String code) =>
      SoundKind.values.firstWhere((k) => k.code == code, orElse: () => SoundKind.speech);
}

class BoxCard {
  final String id; // "7" albo "U04A1B2C3"
  final int number; // 0 = karta rozpoznawana po UID
  final String label;
  final String text; // tekst dla syntezatora albo nazwa pliku
  final SoundKind kind;
  final bool notify; // położenie karty wysyła powiadomienie do opiekunów
  final int audioLength;
  final Duration duration;
  final String audioCrc;
  final String imageCrc;

  const BoxCard({
    required this.id,
    this.number = 0,
    this.label = '',
    this.text = '',
    this.kind = SoundKind.speech,
    this.notify = false,
    this.audioLength = 0,
    this.duration = Duration.zero,
    this.audioCrc = '',
    this.imageCrc = '',
  });

  factory BoxCard.fromJson(Map<String, dynamic> json) {
    final length = _int(json['alen']);
    return BoxCard(
      id: _str(json['id']),
      number: _int(json['num']),
      label: _str(json['label']),
      text: _str(json['text']),
      kind: SoundKind.fromCode(_str(json['kind'])),
      notify: _int(json['ntf']) == 1,
      audioLength: length,
      // Program 1.0 nie podaje długości: surowy PCM to 32 bajty na milisekundę.
      duration: Duration(milliseconds: _int(json['ms'], length ~/ 32)),
      audioCrc: _str(json['acrc']),
      imageCrc: _str(json['img']),
    );
  }

  bool get hasAudio => audioLength > 0;
  bool get hasPhoto => imageCrc.isNotEmpty;
  bool get hasNumber => number > 0;

  /// Numer do pokazania na kafelku i naklejce.
  String get numberLabel => hasNumber ? '$number' : '';
}

class BoxConfig {
  final String name;
  final int volume;
  final int repeatSeconds;
  final int remindSeconds; // przypomnienia na telefon, 0 = bez przypomnień
  final int snoozeSeconds; // cisza po „Idę”, 0 = już nie przypominaj
  final int freeBytes;
  final String firmware;
  final List<BoxCard> cards;

  const BoxConfig({
    this.name = '',
    this.volume = 60,
    this.repeatSeconds = 15,
    this.remindSeconds = 120,
    this.snoozeSeconds = 300,
    this.freeBytes = 0,
    this.firmware = '',
    this.cards = const [],
  });

  factory BoxConfig.fromJson(Map<String, dynamic> json) {
    final raw = json['cards'];
    final cards = <BoxCard>[
      if (raw is List)
        for (final c in raw)
          if (c is Map<String, dynamic>) BoxCard.fromJson(c),
    ];
    // Najpierw karty z numerami (rosnąco), na końcu karty rozpoznawane po UID.
    cards.sort((a, b) {
      if (a.hasNumber != b.hasNumber) return a.hasNumber ? -1 : 1;
      if (a.hasNumber) return a.number.compareTo(b.number);
      return a.id.compareTo(b.id);
    });
    return BoxConfig(
      name: _str(json['name']),
      volume: _int(json['vol'], 60),
      repeatSeconds: _int(json['rep'], 15),
      remindSeconds: _int(json['nrep'], 120),
      snoozeSeconds: _int(json['nack'], 300),
      freeBytes: _int(json['free']),
      firmware: _str(json['fw']),
      cards: cards,
    );
  }

  BoxCard? card(String id) {
    for (final c in cards) {
      if (c.id == id) return c;
    }
    return null;
  }

  BoxConfig copyWith({String? name, int? volume, int? repeatSeconds, int? remindSeconds, int? snoozeSeconds}) => BoxConfig(
        name: name ?? this.name,
        volume: volume ?? this.volume,
        repeatSeconds: repeatSeconds ?? this.repeatSeconds,
        remindSeconds: remindSeconds ?? this.remindSeconds,
        snoozeSeconds: snoozeSeconds ?? this.snoozeSeconds,
        freeBytes: freeBytes,
        firmware: firmware,
        cards: cards,
      );
}

/// Odpowiedź na `hello`.
class BoxHello {
  final String boxId;
  final String name;
  final String firmware;
  final int protocol;
  final bool authorized;
  final bool pairingOpen;
  final bool readerOk;

  const BoxHello({
    required this.boxId,
    required this.name,
    required this.firmware,
    required this.protocol,
    required this.authorized,
    required this.pairingOpen,
    required this.readerOk,
  });

  factory BoxHello.fromJson(Map<String, dynamic> json) => BoxHello(
        boxId: _str(json['box']),
        name: _str(json['name']),
        firmware: _str(json['fw']),
        protocol: _int(json['pv'], 1),
        authorized: _int(json['auth']) == 1,
        pairingOpen: _int(json['pair']) == 1,
        readerOk: _int(json['nfc'], 1) == 1,
      );

  /// Program 1.1: dźwięki do 10 minut, pliki, Wi-Fi i powiadomienia.
  bool get isCurrent => protocol >= 2;
}

/// Wi-Fi i serwer powiadomień widziane przez pudełko.
class BoxNet {
  final String ssid;
  final String wifi; // none / wait / ok / fail
  final String wifiProblem; // pass / noap / other
  final String serverUrl;
  final String server; // "" / ok / fail
  final String cloudId;
  final String sealedKey; // klucz pudełka dla tego telefonu (zaszyfrowany, tylko po wymianie kluczy)

  const BoxNet({
    this.ssid = '',
    this.wifi = 'none',
    this.wifiProblem = '',
    this.serverUrl = '',
    this.server = '',
    this.cloudId = '',
    this.sealedKey = '',
  });

  factory BoxNet.fromJson(Map<String, dynamic> json) => BoxNet(
        ssid: _str(json['ssid']),
        wifi: _str(json['st']),
        wifiProblem: _str(json['why']),
        serverUrl: _str(json['url']),
        server: _str(json['srv']),
        cloudId: _str(json['id']),
        sealedKey: _str(json['key']),
      );

  bool get hasWifi => ssid.isNotEmpty;
  bool get online => wifi == 'ok';
}

/// Sieć Wi-Fi, którą widzi pudełko.
class WifiNetwork {
  final String ssid;
  final int rssi;
  final bool open;

  const WifiNetwork({required this.ssid, required this.rssi, required this.open});

  factory WifiNetwork.fromJson(Map<String, dynamic> json) =>
      WifiNetwork(ssid: _str(json['s']), rssi: _int(json['r'], -100), open: _int(json['o']) == 1);
}

/// Wynik przyłożenia karty w trybie nauki.
class LearnResult {
  final String id;
  final int number;
  final bool known;
  final bool wrote;

  const LearnResult({required this.id, required this.number, required this.known, required this.wrote});

  factory LearnResult.fromJson(Map<String, dynamic> json) => LearnResult(
        id: _str(json['id']),
        number: _int(json['num']),
        known: _int(json['known']) == 1,
        wrote: _int(json['wrote']) == 1,
      );
}

/// Zdarzenia przychodzące z pudełka bez pytania.
sealed class BoxEvent {
  const BoxEvent();
}

class CardTapped extends BoxEvent {
  final String id;
  final bool known;
  const CardTapped(this.id, this.known);
}

class CardLearned extends BoxEvent {
  final LearnResult? result;
  final String? error; // timeout / write / tag
  const CardLearned({this.result, this.error});
}

/// Zmienił się stan Wi-Fi albo serwera w pudełku.
class NetChanged extends BoxEvent {
  const NetChanged();
}

/// Pudełko skończyło szukać sieci Wi-Fi.
class WifiScanDone extends BoxEvent {
  const WifiScanDone();
}

class BoxDisconnected extends BoxEvent {
  const BoxDisconnected();
}
