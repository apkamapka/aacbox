import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aacbox/audio/adpcm.dart';
import 'package:aacbox/audio/pcm.dart';
import 'package:flutter_test/flutter_test.dart';

Int16List tone(int samples, {double freq = 440, double amp = 0.5}) => Int16List.fromList(
      List.generate(samples, (i) => (amp * 32767 * math.sin(2 * math.pi * freq * i / 16000)).round()),
    );

void main() {
  test('rozmiar pliku i nagłówek', () {
    for (final n in [1, 2, 3, 4, 1016, 1017, 1018, 1019, 2034, 2035, 48000]) {
      final bytes = Adpcm.encode(tone(n));
      expect(bytes.length, Adpcm.fileBytes(n), reason: '$n próbek');
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'AAX1');
      expect(ByteData.sublistView(bytes).getUint32(4, Endian.little), n);
    }
    expect(Adpcm.fileBytes(600 * 16000), 4833056); // 10 minut
  });

  // Dekoder z pudełka: firmware/test_host/adpcm_test.cpp zbudowany jako ADPCM_DECODER.
  final decoder = Platform.environment['ADPCM_DECODER'];
  test('pudełko odtwarza to, co zakodował telefon', () async {
    final random = math.Random(1);
    final sounds = {
      'ton': tone(48000),
      'cicho': tone(20000, amp: 0.01),
      'głośno i wysoko': tone(30001, freq: 3100, amp: 0.95),
      'szum': Int16List.fromList(List.generate(20000, (_) => random.nextInt(16000) - 8000)),
      'skoki': Int16List.fromList(List.generate(5000, (i) => (i ~/ 40).isEven ? 32767 : -32768)),
    };
    final dir = await Directory.systemTemp.createTemp('adpcm');
    for (final MapEntry(key: name, value: pcm) in sounds.entries) {
      await File('${dir.path}/a.aax').writeAsBytes(Adpcm.encode(pcm));
      final run = await Process.run(decoder!, ['${dir.path}/a.aax', '${dir.path}/a.pcm']);
      expect(run.exitCode, 0, reason: '${run.stdout}');
      final back = int16View(await File('${dir.path}/a.pcm').readAsBytes());
      expect(back.length, pcm.length);
      var signal = 0.0, noise = 0.0;
      for (var i = 0; i < pcm.length; i++) {
        signal += pcm[i] * pcm[i];
        noise += (pcm[i] - back[i]) * (pcm[i] - back[i]);
      }
      final snr = 10 * math.log(signal / noise) / math.ln10;
      printOnFailure('$name: ${snr.toStringAsFixed(1)} dB');
      expect(snr, greaterThan(name == 'szum' || name == 'skoki' ? 5 : 18), reason: name);
    }
    await dir.delete(recursive: true);
  }, skip: decoder == null ? 'ustaw ADPCM_DECODER' : false);
}
