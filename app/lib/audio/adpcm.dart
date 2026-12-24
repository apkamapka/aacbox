import 'dart:typed_data';

/// Dźwięk dla pudełka: IMA ADPCM, 4 bity na próbkę (4 razy mniej niż PCM).
/// Opis formatu i dekoder: firmware/src/adpcm.h.
class Adpcm {
  Adpcm._();

  static const headerBytes = 16;
  static const blockBytes = 512;
  static const blockSamples = 1 + (blockBytes - 4) * 2; // 1017

  /// Rozmiar pliku dla podanej liczby próbek.
  static int fileBytes(int samples) {
    final rest = samples % blockSamples;
    return headerBytes + samples ~/ blockSamples * blockBytes + (rest > 0 ? 4 + rest ~/ 2 : 0);
  }

  /// Koduje próbki 16-bitowe.
  static Uint8List encode(Int16List pcm) {
    final total = pcm.length;
    final out = Uint8List(fileBytes(total));
    final view = ByteData.sublistView(out);
    out.setAll(0, const [0x41, 0x41, 0x58, 0x31]); // "AAX1"
    view.setUint32(4, total, Endian.little);
    view.setUint16(8, blockBytes, Endian.little);

    var at = headerBytes;
    var index = 0;
    for (var start = 0; start < total; start += blockSamples) {
      final end = start + blockSamples < total ? start + blockSamples : total;
      var predictor = pcm[start];
      view.setInt16(at, predictor, Endian.little);
      out[at + 2] = index;
      at += 4;
      var low = 0;
      var half = false;
      for (var i = start + 1; i < end; i++) {
        // Najbliższy krok z tabeli: kolejne bity to 1, 1/2 i 1/4 kroku.
        final step = _steps[index];
        var diff = pcm[i] - predictor;
        var nibble = 0;
        if (diff < 0) {
          nibble = 8;
          diff = -diff;
        }
        var change = step >> 3;
        if (diff >= step) {
          nibble |= 4;
          diff -= step;
          change += step;
        }
        if (diff >= step >> 1) {
          nibble |= 2;
          diff -= step >> 1;
          change += step >> 1;
        }
        if (diff >= step >> 2) {
          nibble |= 1;
          change += step >> 2;
        }
        predictor += nibble & 8 != 0 ? -change : change;
        if (predictor > 32767) predictor = 32767;
        if (predictor < -32768) predictor = -32768;
        index += _indexChange[nibble & 7];
        if (index < 0) index = 0;
        if (index > 88) index = 88;
        if (half) {
          out[at++] = low | nibble << 4;
        } else {
          low = nibble;
        }
        half = !half;
      }
      if (half) out[at++] = low;
    }
    return out;
  }

  static const _indexChange = [-1, -1, -1, -1, 2, 4, 6, 8];

  static final _steps = Int32List.fromList(const [
    7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, //
    118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963,
    1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894,
    6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794,
    32767,
  ]);
}
