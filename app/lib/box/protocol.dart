// Model danych pudełka i protokół BLE (docs/protocol.md w repo).

class BoxUuids {
  BoxUuids._();

  static const service = 'a7c80001-5b1e-4e2c-9f4a-3d6b8e1aacb0';
  static const command = 'a7c80002-5b1e-4e2c-9f4a-3d6b8e1aacb0';
  static const events = 'a7c80003-5b1e-4e2c-9f4a-3d6b8e1aacb0';
  static const data = 'a7c80004-5b1e-4e2c-9f4a-3d6b8e1aacb0';
}

class BoxLimits {
  BoxLimits._();

  static const sampleRate = 16000;
  static const maxAudioSeconds = 15;
  static const maxAudioBytes = 512000;
  static const maxImageBytes = 65536;
  static const maxNameBytes = 24;
  static const maxLabelChars = 40;
  static const maxTextChars = 120;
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

class BoxCard {
  final String id; // "7" albo "U04A1B2C3"
  final int number; // 0 = karta rozpoznawana po UID
  final String label;
  final String text;
  final String symbol;
  final String kind; // "tts" albo "rec"
  final int audioLength;
  final String audioCrc;
  final String imageCrc;

  const BoxCard({
    required this.id,
    this.number = 0,
    this.label = '',
    this.text = '',
    this.symbol = '',
    this.kind = 'tts',
    this.audioLength = 0,
    this.audioCrc = '',
    this.imageCrc = '',
  });

  factory BoxCard.fromJson(Map<String, dynamic> json) => BoxCard(
        id: _str(json['id']),
        number: _int(json['num']),
        label: _str(json['label']),
        text: _str(json['text']),
        symbol: _str(json['sym']),
        kind: _str(json['kind']) == 'rec' ? 'rec' : 'tts',
        audioLength: _int(json['alen']),
        audioCrc: _str(json['acrc']),
        imageCrc: _str(json['img']),
      );

  bool get hasAudio => audioLength > 0;
  bool get isRecording => kind == 'rec';
  bool get hasPhoto => imageCrc.isNotEmpty;
  bool get hasNumber => number > 0;
  double get audioSeconds => audioLength / (BoxLimits.sampleRate * 2);

  /// Numer do pokazania na kafelku i naklejce.
  String get numberLabel => hasNumber ? '$number' : '';
}

class BoxConfig {
  final String name;
  final int volume;
  final int repeatSeconds;
  final int freeBytes;
  final String firmware;
  final List<BoxCard> cards;

  const BoxConfig({
    this.name = '',
    this.volume = 60,
    this.repeatSeconds = 15,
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

  BoxConfig copyWith({String? name, int? volume, int? repeatSeconds}) => BoxConfig(
        name: name ?? this.name,
        volume: volume ?? this.volume,
        repeatSeconds: repeatSeconds ?? this.repeatSeconds,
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

class BoxDisconnected extends BoxEvent {
  const BoxDisconnected();
}
