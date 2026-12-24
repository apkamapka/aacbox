import 'dart:convert';

import 'package:aacbox/audio/sound_import.dart';
import 'package:aacbox/box/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

int bytes(Object? value) => utf8.encode(value is String ? value : jsonEncode(value)).length;

void main() {
  test('komenda card mieści się w limicie pudełka', () {
    final long = '"\\ Zażółć „gęślą” jaźń 🦊 ' * 20;
    final command = cardCommand(id: 'U04A1B2C3D4E5F6', label: long, text: long, kind: SoundKind.file, notify: true);
    expect(bytes(command), lessThanOrEqualTo(BoxLimits.maxCommandBytes));
    expect(bytes(command['label']), lessThanOrEqualTo(BoxLimits.maxLabelBytes));
    expect(command['text'], isNotEmpty);
    expect(long.startsWith(command['text'] as String), isTrue);
  });

  test('zwykłe teksty zostają bez zmian', () {
    final command = cardCommand(id: '7', label: 'Pić', text: 'Chcę pić', kind: SoundKind.speech, notify: false);
    expect(command, {'op': 'card', 'id': '7', 'label': 'Pić', 'text': 'Chcę pić', 'kind': 'tts', 'ntf': 0});
  });

  test('skracanie nie rozcina znaków', () {
    expect(clipUtf8('żółw', 8), 'żółw');
    expect(clipUtf8('żółw', 5), 'żó');
    expect(clipUtf8('a👨‍👩‍👧b', 10), 'a');
  });

  group('fragment pliku', () {
    const minute = Duration(minutes: 1);

    test('długi plik: na początek pierwsze 10 minut', () {
      final file = ImportedSound.whole(path: 'x', name: 'x', total: minute * 25);
      expect((file.start, file.end), (Duration.zero, minute * 10));
    });

    test('dłuższy niż 10 minut przesuwa drugi koniec', () {
      final file = ImportedSound.whole(path: 'x', name: 'x', total: minute * 25);
      final later = file.withRange(Duration.zero, minute * 20);
      expect((later.start, later.end), (minute * 10, minute * 20));
      final earlier = later.withRange(minute * 5, minute * 20);
      expect((earlier.start, earlier.end), (minute * 5, minute * 15));
    });

    test('czasy co do sekundy, koniec pliku dokładnie', () {
      const total = Duration(minutes: 4, seconds: 7, milliseconds: 300);
      final file = ImportedSound.whole(path: 'x', name: 'x', total: total);
      final part = file.withRange(const Duration(milliseconds: 61750), total);
      expect((part.start, part.end), (const Duration(seconds: 62), total));
    });

    test('za krótki fragment nic nie zmienia', () {
      final file = ImportedSound.whole(path: 'x', name: 'x', total: const Duration(seconds: 5));
      final part = file.withRange(const Duration(seconds: 2), const Duration(milliseconds: 2100));
      expect((part.start, part.end), (file.start, file.end));
    });
  });
}
