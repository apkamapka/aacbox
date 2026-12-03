#pragma once
#include <Arduino.h>

// CRC-32 (ten sam co zlib / Dart: polinom 0xEDB88320, start i koniec z ~).
// Aplikacja liczy go identycznie (app/lib/core/crc32.dart).
inline uint32_t crc32Update(uint32_t crc, const uint8_t* data, size_t len) {
  static uint32_t table[256];
  static bool ready = false;
  if (!ready) {
    for (uint32_t i = 0; i < 256; i++) {
      uint32_t c = i;
      for (int k = 0; k < 8; k++) c = (c & 1) ? 0xEDB88320u ^ (c >> 1) : c >> 1;
      table[i] = c;
    }
    ready = true;
  }
  crc = ~crc;
  for (size_t i = 0; i < len; i++) crc = table[(crc ^ data[i]) & 0xFF] ^ (crc >> 8);
  return ~crc;
}

inline uint32_t crc32Of(const uint8_t* data, size_t len) { return crc32Update(0, data, len); }

inline String crcHex(uint32_t crc) {
  char buf[9];
  snprintf(buf, sizeof(buf), "%08lx", static_cast<unsigned long>(crc));
  return String(buf);
}

inline bool parseCrcHex(const char* s, uint32_t& out) {
  if (!s || strlen(s) != 8) return false;
  char* end = nullptr;
  out = strtoul(s, &end, 16);
  return end && *end == 0;
}
