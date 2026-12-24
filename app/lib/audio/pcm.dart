import 'dart:math' as math;
import 'dart:typed_data';

import 'adpcm.dart';

/// Dźwięk mono w pamięci: próbki -1…1.
class PcmAudio {
  final Float32List samples;
  final int sampleRate;

  const PcmAudio(this.samples, this.sampleRate);

  double get seconds => samples.length / sampleRate;
}

/// Odczyt plików WAV (PCM 8/16/24/32 bit i float – tak zapisują TTS i mikrofon
/// na Androidzie i iOS) oraz zapis WAV 16 bit do odsłuchu.
class Wav {
  Wav._();

  static PcmAudio decode(Uint8List bytes) {
    final info = _read(bytes);
    final data = ByteData.sublistView(bytes);
    // Kopie: zmienne przechwycone w funkcji read() muszą być lokalne.
    final fmt = info.format;
    final channelCount = info.channels;
    final bitDepth = info.bits;
    final start = info.start;
    final bytesPerSample = bitDepth ~/ 8;
    final frameBytes = bytesPerSample * channelCount;
    final frames = info.length ~/ frameBytes;
    final out = Float32List(frames);

    double read(int offset) {
      if (fmt == 3) {
        return bitDepth == 64 ? data.getFloat64(offset, Endian.little) : data.getFloat32(offset, Endian.little);
      }
      switch (bitDepth) {
        case 8:
          return (data.getUint8(offset) - 128) / 128.0;
        case 16:
          return data.getInt16(offset, Endian.little) / 32768.0;
        case 24:
          var v = data.getUint8(offset) | (data.getUint8(offset + 1) << 8) | (data.getUint8(offset + 2) << 16);
          if (v & 0x800000 != 0) v -= 0x1000000;
          return v / 8388608.0;
        case 32:
          return data.getInt32(offset, Endian.little) / 2147483648.0;
      }
      throw FormatException('Nieobsługiwany WAV: $bitDepth bit');
    }

    if (fmt != 1 && fmt != 3) throw FormatException('Nieobsługiwany WAV: format $fmt');
    for (var f = 0; f < frames; f++) {
      final base = start + f * frameBytes;
      var sum = 0.0;
      for (var c = 0; c < channelCount; c++) {
        sum += read(base + c * bytesPerSample);
      }
      final v = sum / channelCount;
      out[f] = v.isFinite ? v.clamp(-1.0, 1.0).toDouble() : 0.0;
    }
    return PcmAudio(out, info.rate);
  }

  /// Próbki wprost z pliku, jeśli to już 16 kHz mono 16 bit (tak nagrywa
  /// aplikacja). null = trzeba przeliczyć przez [decode]. Dla długich nagrań
  /// oszczędza kilka razy więcej pamięci niż sam plik.
  static Int16List? samples16k(Uint8List bytes) {
    final info = _read(bytes);
    if (info.format != 1 || info.channels != 1 || info.rate != AudioPrep.targetRate || info.bits != 16) return null;
    return int16View(Uint8List.sublistView(bytes, info.start, info.start + info.length));
  }

  static _WavInfo _read(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 12 || _tag(bytes, 0) != 'RIFF' || _tag(bytes, 8) != 'WAVE') {
      throw const FormatException('To nie jest plik WAV');
    }
    int? format, channels, rate, bits;
    int? dataStart, dataLength;
    var pos = 12;
    while (pos + 8 <= bytes.length) {
      final id = _tag(bytes, pos);
      var size = data.getUint32(pos + 4, Endian.little);
      final body = pos + 8;
      if (id == 'fmt ' && body + 16 <= bytes.length) {
        format = data.getUint16(body, Endian.little);
        channels = data.getUint16(body + 2, Endian.little);
        rate = data.getUint32(body + 4, Endian.little);
        bits = data.getUint16(body + 14, Endian.little);
        // WAVE_FORMAT_EXTENSIBLE: właściwy format w pierwszych bajtach GUID.
        if (format == 0xFFFE && size >= 26 && body + 26 <= bytes.length) {
          format = data.getUint16(body + 24, Endian.little);
        }
      } else if (id == 'data') {
        final available = bytes.length - body;
        // Nagłówek bywa niedomknięty (0 albo 0xFFFFFFFF) – bierzemy, co jest w pliku.
        if (size == 0 || size > available) size = available;
        dataStart = body;
        dataLength = size;
        break;
      }
      pos = body + size + (size & 1);
    }
    if (format == null || channels == null || rate == null || bits == null || dataStart == null || dataLength == null) {
      throw const FormatException('Niepełny plik WAV');
    }
    if (channels < 1 || rate < 4000 || bits < 8) throw const FormatException('Dziwny format WAV');
    return _WavInfo(format, channels, rate, bits, dataStart, dataLength);
  }

  /// WAV 16 bit mono – do odsłuchu w telefonie.
  static Uint8List encode(Int16List samples, int sampleRate) {
    final length = samples.length * 2;
    final out = Uint8List(44 + length);
    final d = ByteData.sublistView(out);
    void tag(int at, String s) {
      for (var i = 0; i < 4; i++) {
        out[at + i] = s.codeUnitAt(i);
      }
    }

    tag(0, 'RIFF');
    d.setUint32(4, 36 + length, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    d.setUint32(16, 16, Endian.little);
    d.setUint16(20, 1, Endian.little);
    d.setUint16(22, 1, Endian.little);
    d.setUint32(24, sampleRate, Endian.little);
    d.setUint32(28, sampleRate * 2, Endian.little);
    d.setUint16(32, 2, Endian.little);
    d.setUint16(34, 16, Endian.little);
    tag(36, 'data');
    d.setUint32(40, length, Endian.little);
    out.setRange(44, out.length, int16Bytes(samples));
    return out;
  }

  static String _tag(Uint8List b, int at) => String.fromCharCodes(b.sublist(at, at + 4));
}

class _WavInfo {
  final int format, channels, rate, bits, start, length;
  const _WavInfo(this.format, this.channels, this.rate, this.bits, this.start, this.length);
}

/// Bajty (little-endian, jak na każdym telefonie) jako próbki 16-bitowe.
Int16List int16View(Uint8List bytes) {
  final count = bytes.length ~/ 2;
  if (bytes.offsetInBytes.isEven) return Int16List.view(bytes.buffer, bytes.offsetInBytes, count);
  return Int16List.view(Uint8List.fromList(bytes).buffer, 0, count);
}

Uint8List int16Bytes(Int16List samples) =>
    Uint8List.view(samples.buffer, samples.offsetInBytes, samples.lengthInBytes);

/// Przygotowanie dźwięku dla pudełka: 16 kHz mono, wyrównana głośność,
/// łagodny początek i koniec, bez ciszy na brzegach (mowa).
class AudioPrep {
  AudioPrep._();

  static const targetRate = 16000;

  /// Mowa z syntezatora albo nagranie w dowolnym formacie. Pusta lista = cisza.
  static Int16List speech(PcmAudio input, {double maxGain = 4.0}) {
    final samples = resample(input.samples, input.sampleRate, targetRate);
    final pcm = Int16List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      pcm[i] = (samples[i] * 32767).round().clamp(-32768, 32767).toInt();
    }
    return finish(pcm, maxGain: maxGain);
  }

  /// Ostatni szlif próbek 16 kHz (zmienia [pcm] w miejscu). [trim] obcina ciszę
  /// na brzegach; przy fragmencie wybranym ręcznie zostawiamy go w całości.
  static Int16List finish(Int16List pcm, {double maxGain = 4.0, bool trim = true, int fadeMs = 8, int? maxSamples}) {
    _removeDc(pcm);
    var out = pcm;
    if (trim) {
      final range = soundRange(pcm, targetRate);
      if (range == null) return Int16List(0);
      out = Int16List.sublistView(pcm, range.$1, range.$2);
    }
    if (maxSamples != null && out.length > maxSamples) out = Int16List.sublistView(out, 0, maxSamples);
    var peak = 0;
    for (final v in out) {
      final a = v < 0 ? -v : v;
      if (a > peak) peak = a;
    }
    if (peak < 100) return Int16List(0); // praktycznie cisza
    // Szczyt do -1 dBFS, ale bez podbijania szumu ponad maxGain.
    final gain = math.min(maxGain, 0.89 * 32767 / peak);
    final fade = math.min(targetRate * fadeMs ~/ 1000, out.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      var g = gain;
      if (i < fade) g *= i / fade;
      final left = out.length - 1 - i;
      if (left < fade) g *= left / fade;
      out[i] = (out[i] * g).round().clamp(-32768, 32767).toInt();
    }
    // Kopia: wycinek trzymałby w pamięci cały bufor (i jechał z nim między wątkami).
    return out.length == pcm.length ? out : Int16List.fromList(out);
  }

  /// Zmiana częstotliwości próbkowania (okienkowany sinc z filtrem
  /// dolnoprzepustowym przy zmniejszaniu – bez „metalicznego” aliasingu).
  static Float32List resample(Float32List x, int from, int to) {
    if (from == to || x.isEmpty) return x;
    final ratio = from / to;
    final outLength = (x.length / ratio).floor();
    final out = Float32List(outLength);
    final cutoff = 0.92 * math.min(1.0, to / from);
    const zeroCrossings = 8;
    final halfWidth = zeroCrossings / cutoff;
    for (var i = 0; i < outLength; i++) {
      final t = i * ratio;
      final start = math.max(0, (t - halfWidth).ceil());
      final end = math.min(x.length - 1, (t + halfWidth).floor());
      var sum = 0.0;
      var weight = 0.0;
      for (var n = start; n <= end; n++) {
        final u = t - n;
        final window = 0.5 * (1 + math.cos(math.pi * u / halfWidth));
        final arg = math.pi * cutoff * u;
        final sinc = arg.abs() < 1e-9 ? 1.0 : math.sin(arg) / arg;
        final h = sinc * window;
        sum += x[n] * h;
        weight += h;
      }
      out[i] = weight.abs() > 1e-9 ? sum / weight : 0.0;
    }
    return out;
  }

  static void _removeDc(Int16List x) {
    if (x.isEmpty) return;
    var sum = 0;
    for (final v in x) {
      sum += v;
    }
    final mean = (sum / x.length).round();
    if (mean == 0) return;
    for (var i = 0; i < x.length; i++) {
      x[i] = (x[i] - mean).clamp(-32768, 32767).toInt();
    }
  }

  /// Gdzie zaczyna się i kończy dźwięk (ramki 10 ms, 60 ms zapasu).
  /// null = praktycznie cisza.
  static (int, int)? soundRange(Int16List x, int rate) {
    final frame = rate ~/ 100;
    final frames = x.length ~/ frame;
    if (frames == 0) return null;
    final rms = Float64List(frames);
    var loudest = 0.0;
    for (var f = 0; f < frames; f++) {
      var sum = 0.0;
      for (var i = f * frame; i < (f + 1) * frame; i++) {
        sum += x[i] * x[i];
      }
      rms[f] = math.sqrt(sum / frame) / 32768;
      loudest = math.max(loudest, rms[f]);
    }
    if (loudest < 0.003) return null;
    final threshold = math.max(0.004, loudest * 0.06);
    var first = 0;
    while (first < frames && rms[first] < threshold) {
      first++;
    }
    var last = frames - 1;
    while (last > first && rms[last] < threshold) {
      last--;
    }
    const pad = 6; // 60 ms
    return (math.max(0, (first - pad) * frame), math.min(x.length, (last + 1 + pad) * frame));
  }
}

/// Dźwięk gotowy do wysłania: plik dla pudełka i jego długość.
class BoxSound {
  final Uint8List bytes;
  final Duration duration;

  const BoxSound(this.bytes, this.duration);

  /// [packed] = ADPCM; pudełko z programem 1.0 rozumie tylko surowy PCM.
  factory BoxSound.from(Int16List samples, {required bool packed}) => BoxSound(
        packed ? Adpcm.encode(samples) : Uint8List.fromList(int16Bytes(samples)),
        Duration(milliseconds: samples.length * 1000 ~/ AudioPrep.targetRate),
      );
}
