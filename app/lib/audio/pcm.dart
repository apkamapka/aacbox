import 'dart:math' as math;
import 'dart:typed_data';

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
    if (format == null || channels == null || rate == null || bits == null || dataStart == null) {
      throw const FormatException('Niepełny plik WAV');
    }
    // Kopie bez „?” – zmienne przechwycone w funkcji read() nie są promowane.
    final fmt = format;
    final channelCount = channels;
    final sampleRate = rate;
    final bitDepth = bits;
    final start = dataStart;
    final length = dataLength ?? 0;
    if (channelCount < 1 || sampleRate < 4000 || bitDepth < 8) throw const FormatException('Dziwny format WAV');
    final bytesPerSample = bitDepth ~/ 8;
    final frameBytes = bytesPerSample * channelCount;
    final frames = length ~/ frameBytes;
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
    return PcmAudio(out, sampleRate);
  }

  /// WAV 16 bit mono z surowego PCM (little-endian) – do odsłuchu w telefonie.
  static Uint8List encodePcm16(Uint8List pcm, int sampleRate) {
    final out = Uint8List(44 + pcm.length);
    final d = ByteData.sublistView(out);
    void tag(int at, String s) {
      for (var i = 0; i < 4; i++) {
        out[at + i] = s.codeUnitAt(i);
      }
    }

    tag(0, 'RIFF');
    d.setUint32(4, 36 + pcm.length, Endian.little);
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
    d.setUint32(40, pcm.length, Endian.little);
    out.setRange(44, out.length, pcm);
    return out;
  }

  static String _tag(Uint8List b, int at) => String.fromCharCodes(b.sublist(at, at + 4));
}

/// Przygotowanie dźwięku dla pudełka: 16 kHz mono, bez ciszy na brzegach,
/// wyrównana głośność, łagodny początek i koniec, maks. 15 s.
class AudioPrep {
  AudioPrep._();

  static const targetRate = 16000;
  static const maxSeconds = 15;

  /// Zwraca surowy PCM 16 bit LE. Pusta lista = sama cisza.
  static Uint8List forBox(PcmAudio input, {double maxGain = 6.0}) {
    var samples = resample(input.samples, input.sampleRate, targetRate);
    samples = _removeDc(samples);
    samples = trimSilence(samples, targetRate);
    if (samples.isEmpty) return Uint8List(0);
    final maxLength = targetRate * maxSeconds;
    if (samples.length > maxLength) samples = Float32List.sublistView(samples, 0, maxLength);
    samples = normalize(samples, maxGain: maxGain);
    _fade(samples, targetRate ~/ 125); // 8 ms
    return toPcm16(samples);
  }

  /// Zmiana częstotliwości próbkowania (okienkowany sinc z filtrem
  /// dolnoprzepustowym przy zmniejszaniu – bez „metalicznego” aliasingu).
  static Float32List resample(Float32List x, int from, int to) {
    if (from == to || x.isEmpty) return Float32List.fromList(x);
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

  static Float32List _removeDc(Float32List x) {
    if (x.isEmpty) return x;
    var mean = 0.0;
    for (final v in x) {
      mean += v;
    }
    mean /= x.length;
    final out = Float32List(x.length);
    for (var i = 0; i < x.length; i++) {
      out[i] = x[i] - mean;
    }
    return out;
  }

  /// Obcina ciszę na początku i końcu (ramki 10 ms), zostawia 60 ms zapasu.
  static Float32List trimSilence(Float32List x, int rate) {
    final frame = rate ~/ 100;
    if (x.length < frame) return Float32List(0);
    final frames = x.length ~/ frame;
    final rms = List<double>.filled(frames, 0);
    var loudest = 0.0;
    for (var f = 0; f < frames; f++) {
      var sum = 0.0;
      for (var i = f * frame; i < (f + 1) * frame; i++) {
        sum += x[i] * x[i];
      }
      rms[f] = math.sqrt(sum / frame);
      loudest = math.max(loudest, rms[f]);
    }
    if (loudest < 0.003) return Float32List(0); // praktycznie cisza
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
    final start = math.max(0, (first - pad) * frame);
    final end = math.min(x.length, (last + 1 + pad) * frame);
    return Float32List.fromList(x.sublist(start, end));
  }

  /// Szczyt do -1 dBFS, ale bez podbijania szumu ponad [maxGain].
  static Float32List normalize(Float32List x, {double maxGain = 6.0}) {
    var peak = 0.0;
    for (final v in x) {
      peak = math.max(peak, v.abs());
    }
    if (peak < 1e-6) return x;
    final gain = math.min(maxGain, 0.89 / peak);
    final out = Float32List(x.length);
    for (var i = 0; i < x.length; i++) {
      out[i] = (x[i] * gain).clamp(-1.0, 1.0).toDouble();
    }
    return out;
  }

  static void _fade(Float32List x, int length) {
    final n = math.min(length, x.length ~/ 2);
    for (var i = 0; i < n; i++) {
      final g = i / n;
      x[i] *= g;
      x[x.length - 1 - i] *= g;
    }
  }

  static Uint8List toPcm16(Float32List x) {
    final out = Uint8List(x.length * 2);
    final d = ByteData.sublistView(out);
    for (var i = 0; i < x.length; i++) {
      final v = (x[i] * 32767).round().clamp(-32768, 32767).toInt();
      d.setInt16(i * 2, v, Endian.little);
    }
    return out;
  }
}
