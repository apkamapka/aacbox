#pragma once
// Dźwięk kart: IMA ADPCM, 4 bity na próbkę, 16 kHz mono (10 minut = 4,8 MB).
// Czyste C++ bez Arduino (testy: firmware/test_host). Aplikacja koduje to samo
// w app/lib/audio/adpcm.dart.
//
// Plik: 16 B nagłówka ("AAX1", liczba próbek u32, rozmiar bloku u16, zera),
// potem bloki po 512 B: próbka startowa i16, indeks kroku u8, zero, 508 B danych
// (najpierw młodsza połówka bajtu). Ostatni blok może być krótszy.
// Plik bez "AAX1" na początku to surowy PCM 16 bit z programu 1.0.
#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace adpcm {

constexpr size_t HEADER_BYTES = 16;
constexpr size_t BLOCK_BYTES = 512;
constexpr size_t BLOCK_SAMPLES = 1 + (BLOCK_BYTES - 4) * 2;  // 1017

inline bool parseHeader(const uint8_t* h, size_t n, uint32_t& samples) {
  if (n < HEADER_BYTES || memcmp(h, "AAX1", 4) != 0) return false;
  samples = h[4] | (h[5] << 8) | (h[6] << 16) | (static_cast<uint32_t>(h[7]) << 24);
  return (h[8] | (h[9] << 8)) == static_cast<int>(BLOCK_BYTES);
}

// Rozmiar pliku dla podanej liczby próbek (do sprawdzenia nagłówka).
inline size_t fileBytes(uint32_t samples) {
  size_t full = samples / BLOCK_SAMPLES;
  size_t rest = samples % BLOCK_SAMPLES;
  return HEADER_BYTES + full * BLOCK_BYTES + (rest > 0 ? 4 + rest / 2 : 0);
}

inline int16_t decodeNibble(uint8_t nibble, int32_t& predictor, int32_t& index) {
  static const int16_t STEPS[89] = {
      7,     8,     9,     10,    11,    12,    13,    14,    16,    17,    19,    21,    23,    25,   28,
      31,    34,    37,    41,    45,    50,    55,    60,    66,    73,    80,    88,    97,    107,  118,
      130,   143,   157,   173,   190,   209,   230,   253,   279,   307,   337,   371,   408,   449,  494,
      544,   598,   658,   724,   796,   876,   963,   1060,  1166,  1282,  1411,  1552,  1707,  1878, 2066,
      2272,  2499,  2749,  3024,  3327,  3660,  4026,  4428,  4871,  5358,  5894,  6484,  7132,  7845, 8630,
      9493,  10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767};
  static const int8_t INDEX_CHANGE[8] = {-1, -1, -1, -1, 2, 4, 6, 8};
  int32_t step = STEPS[index];
  int32_t diff = step >> 3;
  if (nibble & 4) diff += step;
  if (nibble & 2) diff += step >> 1;
  if (nibble & 1) diff += step >> 2;
  predictor += (nibble & 8) ? -diff : diff;
  if (predictor > 32767) predictor = 32767;
  if (predictor < -32768) predictor = -32768;
  index += INDEX_CHANGE[nibble & 7];
  if (index < 0) index = 0;
  if (index > 88) index = 88;
  return static_cast<int16_t>(predictor);
}

// Rozpakowuje jeden blok (n bajtów, do BLOCK_BYTES). Zwraca liczbę próbek
// (do BLOCK_SAMPLES); przy nieparzystej liczbie próbek ostatnia bywa nadmiarowa,
// więc liczbę do zagrania wyznacza nagłówek pliku.
inline size_t decodeBlock(const uint8_t* block, size_t n, int16_t* out) {
  if (n < 4) return 0;
  int32_t predictor = static_cast<int16_t>(block[0] | (block[1] << 8));
  int32_t index = block[2] > 88 ? 88 : block[2];
  size_t count = 0;
  out[count++] = static_cast<int16_t>(predictor);
  for (size_t i = 4; i < n; i++) {
    out[count++] = decodeNibble(block[i] & 0x0F, predictor, index);
    out[count++] = decodeNibble(block[i] >> 4, predictor, index);
  }
  return count;
}

}  // namespace adpcm
