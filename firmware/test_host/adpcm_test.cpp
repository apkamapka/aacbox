// Test dekodera dźwięku na komputerze: g++ -std=c++17 -I../src adpcm_test.cpp && ./a.out [plik.aax plik.pcm]
// Bez argumentów sprawdza koder i dekoder na sinusie. Z argumentami rozpakowuje plik z aplikacji do PCM.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include <vector>

#include "adpcm.h"

#define CHECK(x)                                              \
  do {                                                        \
    if (!(x)) {                                               \
      printf("BŁĄD %s:%d: %s\n", __FILE__, __LINE__, #x);     \
      exit(1);                                                \
    }                                                         \
  } while (0)

static std::vector<int16_t> decodeFile(const std::vector<uint8_t>& file) {
  uint32_t samples = 0;
  CHECK(adpcm::parseHeader(file.data(), file.size(), samples));
  CHECK(adpcm::fileBytes(samples) == file.size());
  std::vector<int16_t> out;
  int16_t block[adpcm::BLOCK_SAMPLES];
  for (size_t at = adpcm::HEADER_BYTES; at < file.size(); at += adpcm::BLOCK_BYTES) {
    size_t n = file.size() - at < adpcm::BLOCK_BYTES ? file.size() - at : adpcm::BLOCK_BYTES;
    size_t got = adpcm::decodeBlock(file.data() + at, n, block);
    for (size_t i = 0; i < got && out.size() < samples; i++) out.push_back(block[i]);
  }
  CHECK(out.size() == samples);
  return out;
}

// Najprostszy koder (wzorzec dla app/lib/audio/adpcm.dart).
static std::vector<uint8_t> encode(const std::vector<int16_t>& pcm) {
  std::vector<uint8_t> out = {'A', 'A', 'X', '1'};
  uint32_t total = pcm.size();
  for (int i = 0; i < 4; i++) out.push_back(total >> (8 * i));
  out.push_back(0x00);
  out.push_back(0x02);
  for (int i = 0; i < 6; i++) out.push_back(0);
  int32_t index = 0;
  for (size_t start = 0; start < pcm.size(); start += adpcm::BLOCK_SAMPLES) {
    size_t end = start + adpcm::BLOCK_SAMPLES < pcm.size() ? start + adpcm::BLOCK_SAMPLES : pcm.size();
    int32_t predictor = pcm[start];
    out.push_back(predictor & 0xFF);
    out.push_back((predictor >> 8) & 0xFF);
    out.push_back(index);
    out.push_back(0);
    uint8_t low = 0;
    bool half = false;
    for (size_t i = start + 1; i < end; i++) {
      int best = 0;
      int bestError = 1 << 30;
      for (int nibble = 0; nibble < 16; nibble++) {
        int32_t p = predictor, k = index;
        int error = abs(adpcm::decodeNibble(nibble, p, k) - pcm[i]);
        if (error < bestError) {
          bestError = error;
          best = nibble;
        }
      }
      adpcm::decodeNibble(best, predictor, index);
      if (half) {
        out.push_back(low | best << 4);
      } else {
        low = best;
      }
      half = !half;
    }
    if (half) out.push_back(low);
  }
  return out;
}

int main(int argc, char** argv) {
  if (argc == 3) {
    FILE* f = fopen(argv[1], "rb");
    CHECK(f);
    std::vector<uint8_t> file;
    int c;
    while ((c = fgetc(f)) != EOF) file.push_back(c);
    fclose(f);
    std::vector<int16_t> pcm = decodeFile(file);
    f = fopen(argv[2], "wb");
    fwrite(pcm.data(), 2, pcm.size(), f);
    fclose(f);
    return 0;
  }
  for (size_t n : {1u, 2u, 3u, 4u, 1016u, 1017u, 1018u, 1019u, 2034u, 2035u, 48000u}) {
    std::vector<int16_t> pcm(n);
    for (size_t i = 0; i < n; i++) pcm[i] = static_cast<int16_t>(12000 * sin(i * 0.17) + 6000 * sin(i * 0.031));
    std::vector<int16_t> back = decodeFile(encode(pcm));
    double signal = 0, noise = 0;
    for (size_t i = 0; i < n; i++) {
      signal += double(pcm[i]) * pcm[i];
      noise += double(pcm[i] - back[i]) * (pcm[i] - back[i]);
    }
    if (n > 40000) {
      double snr = 10 * log10(signal / noise);
      printf("adpcm: %.1f dB odstępu od szumu\n", snr);
      CHECK(snr > 25);
    }
  }
  uint32_t samples = 0;
  uint8_t raw[16] = {0};
  CHECK(!adpcm::parseHeader(raw, 16, samples));  // stary plik PCM
  CHECK(adpcm::fileBytes(600u * 16000) == 4833056u);  // 10 minut
  printf("adpcm: wszystkie testy OK\n");
  return 0;
}
