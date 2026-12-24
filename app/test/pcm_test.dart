import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aacbox/audio/pcm.dart';
import 'package:flutter_test/flutter_test.dart';

/// Cisza, ton, cisza (16 kHz).
Int16List speechLike({int before = 8000, int sound = 16000, int after = 8000, double amp = 0.2, int dc = 0}) =>
    Int16List.fromList([
      ...List.filled(before, dc),
      for (var i = 0; i < sound; i++) (amp * 32767 * math.sin(i * 0.2)).round() + dc,
      ...List.filled(after, dc),
    ]);

int peak(Int16List x) => x.fold(0, (p, v) => math.max(p, v.abs()));

void main() {
  test('mowa: bez ciszy na brzegach, głośno, z łagodnym początkiem i końcem', () {
    final out = AudioPrep.finish(speechLike(dc: 300), maxGain: 8);
    expect(out.length, closeTo(16000 + 2 * 960, 320));
    expect(peak(out), closeTo(0.89 * 32767, 400));
    expect(out.first, 0);
    expect(out.last.abs(), lessThan(5));
  });

  test('ciche nagranie nie jest podbijane bez końca, sama cisza daje pustą listę', () {
    expect(peak(AudioPrep.finish(speechLike(amp: 0.02), maxGain: 4)), closeTo(0.08 * 32767, 60));
    expect(AudioPrep.finish(Int16List(32000)), isEmpty);
    expect(AudioPrep.finish(Int16List(0)), isEmpty);
    expect(AudioPrep.finish(Int16List(32000), trim: false), isEmpty);
  });

  test('fragment pliku zostaje w całości', () {
    final out = AudioPrep.finish(speechLike(), trim: false, fadeMs: 30);
    expect(out.length, 32000);
    expect(AudioPrep.finish(speechLike(), maxSamples: 5000).length, 5000);
  });

  test('WAV: zapis, odczyt i szybka ścieżka dla 16 kHz', () {
    final samples = speechLike();
    final wav = Wav.encode(samples, 16000);
    expect(Wav.samples16k(wav), samples);
    expect(Wav.decode(wav).samples.length, samples.length);
    expect(Wav.samples16k(Wav.encode(samples, 22050)), isNull);
    expect(() => Wav.decode(Uint8List(100)), throwsFormatException);
    // Nagłówek z nieparzystym przesunięciem danych (dodatkowy blok w pliku).
    final odd = BytesBuilder()
      ..add(wav.sublist(0, 36))
      ..add([0x4C, 0x49, 0x53, 0x54, 1, 0, 0, 0, 7]) // LIST, 1 bajt, bez wyrównania
      ..add([0])
      ..add(wav.sublist(36));
    expect(Wav.samples16k(odd.takeBytes()), samples);
  });

  test('mowa z syntezatora 22 050 Hz trafia do pudełka jako 16 kHz', () {
    final x = Float32List.fromList(List.generate(22050, (i) => 0.5 * math.sin(2 * math.pi * 500 * i / 22050)));
    final out = AudioPrep.speech(PcmAudio(x, 22050));
    expect(out.length, closeTo(16000, 200));
    final packed = BoxSound.from(out, packed: true);
    final plain = BoxSound.from(out, packed: false);
    expect(packed.duration, plain.duration);
    expect(plain.bytes.length, out.length * 2);
    expect(packed.bytes.length, lessThan(plain.bytes.length / 3.9));
  });
}
