#pragma once
// Rekord NDEF Text z numerem karty. Czyste C++ bez Arduino (testy: firmware/test_host).
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

namespace ndef {

enum class Parse { Found, NotFound, NeedMore };

// Szuka pierwszego rekordu Text w obszarze TLV (od strony 4 tagu).
// Found: tekst w out (zakończony zerem). NeedMore: trzeba doczytać do `need` bajtów.
inline Parse findText(const uint8_t* buf, size_t n, char* out, size_t outCap, size_t& need) {
  size_t i = 0;
  while (i < n) {
    uint8_t type = buf[i];
    if (type == 0x00) {  // NULL TLV
      i++;
      continue;
    }
    if (type == 0xFE) return Parse::NotFound;  // Terminator TLV
    if (i + 1 >= n) {
      need = i + 2;
      return Parse::NeedMore;
    }
    size_t len, hdr;
    if (buf[i + 1] == 0xFF) {
      if (i + 3 >= n) {
        need = i + 4;
        return Parse::NeedMore;
      }
      len = (static_cast<size_t>(buf[i + 2]) << 8) | buf[i + 3];
      hdr = 4;
    } else {
      len = buf[i + 1];
      hdr = 2;
    }
    if (type != 0x03) {  // np. Lock Control / Memory Control TLV
      i += hdr + len;
      continue;
    }
    size_t start = i + hdr;
    size_t end = start + len;
    if (end > n) {
      need = end;
      return Parse::NeedMore;
    }
    // Rekord: nagłówek, długość typu, długość danych, [długość ID], typ, [ID], dane
    if (len < 3) return Parse::NotFound;
    uint8_t h = buf[start];
    uint8_t tnf = h & 0x07;
    bool shortRecord = h & 0x10;
    bool hasId = h & 0x08;
    uint8_t typeLen = buf[start + 1];
    size_t q;
    size_t payloadLen;
    if (shortRecord) {
      payloadLen = buf[start + 2];
      q = start + 3;
    } else {
      if (start + 6 > end) return Parse::NotFound;
      payloadLen = (static_cast<size_t>(buf[start + 2]) << 24) | (static_cast<size_t>(buf[start + 3]) << 16) |
                   (static_cast<size_t>(buf[start + 4]) << 8) | buf[start + 5];
      q = start + 6;
    }
    uint8_t idLen = 0;
    if (hasId) {
      if (q >= end) return Parse::NotFound;
      idLen = buf[q++];
    }
    if (tnf != 0x01 || typeLen != 1 || q >= end || buf[q] != 'T') return Parse::NotFound;
    q += typeLen + idLen;
    if (q >= end) return Parse::NotFound;
    uint8_t langLen = buf[q] & 0x3F;
    if (payloadLen < 1u + langLen) return Parse::NotFound;
    q += 1 + langLen;
    size_t textLen = payloadLen - 1 - langLen;
    if (q + textLen > end) return Parse::NotFound;
    if (outCap == 0) return Parse::NotFound;
    size_t copy = textLen < outCap - 1 ? textLen : outCap - 1;
    memcpy(out, buf + q, copy);
    out[copy] = 0;
    return Parse::Found;
  }
  need = n + 4;
  return Parse::NeedMore;
}

// "7", " 7 ", "aacbox:7", "AACBOX:0007" -> 7; wszystko inne -> -1.
inline int parseNumber(const char* text) {
  while (*text == ' ' || *text == '\t' || *text == '\r' || *text == '\n') text++;
  const char* prefix = "aacbox:";
  bool hasPrefix = true;
  for (size_t k = 0; prefix[k]; k++) {
    char c = text[k];
    if (c >= 'A' && c <= 'Z') c = c - 'A' + 'a';
    if (c != prefix[k]) {
      hasPrefix = false;
      break;
    }
  }
  if (hasPrefix) text += strlen(prefix);
  while (*text == ' ') text++;
  int value = 0;
  int digits = 0;
  while (*text >= '0' && *text <= '9') {
    value = value * 10 + (*text - '0');
    digits++;
    text++;
    if (digits > 4) return -1;
  }
  while (*text == ' ' || *text == '\t' || *text == '\r' || *text == '\n') text++;
  if (*text != 0 || digits == 0) return -1;
  return value >= 1 && value <= 9999 ? value : -1;
}

// Buduje TLV z rekordem Text "num" (język "pl"), dopełniony zerami do pełnych stron.
// Zwraca liczbę bajtów do zapisania od strony 4 (wielokrotność 4) albo 0.
inline size_t buildNumber(int num, uint8_t* out, size_t cap) {
  if (num < 1 || num > 9999 || cap < 32) return 0;
  char text[8];
  snprintf(text, sizeof(text), "%d", num);
  uint8_t n = static_cast<uint8_t>(strlen(text));
  memset(out, 0, cap);
  size_t i = 0;
  out[i++] = 0x03;       // NDEF Message TLV
  out[i++] = 4 + 3 + n;  // długość rekordu
  out[i++] = 0xD1;       // MB ME SR, TNF = well-known
  out[i++] = 0x01;       // długość typu
  out[i++] = 3 + n;      // długość danych
  out[i++] = 'T';        // rekord tekstowy
  out[i++] = 0x02;       // UTF-8, kod języka 2 znaki
  out[i++] = 'p';
  out[i++] = 'l';
  memcpy(out + i, text, n);
  i += n;
  out[i++] = 0xFE;  // Terminator TLV
  return (i + 3) / 4 * 4;
}

}  // namespace ndef
