// Test parsera NDEF na komputerze: g++ -std=c++17 -I../src ndef_test.cpp && ./a.out
#include <assert.h>
#include <vector>

#include "ndef.h"

// Symulacja nfc::readNumber: doczytywanie po jednej stronie (4 B), maks. 64 B.
static int readLikeBox(const std::vector<uint8_t>& tag) {
  uint8_t buf[64] = {0};
  size_t have = 0;
  auto readPage = [&](size_t at) {
    for (size_t k = 0; k < 4; k++) buf[at + k] = at + k < tag.size() ? tag[at + k] : 0;
  };
  readPage(0);
  have = 4;
  while (true) {
    char text[33];
    size_t need = 0;
    ndef::Parse r = ndef::findText(buf, have, text, sizeof(text), need);
    if (r == ndef::Parse::Found) return ndef::parseNumber(text);
    if (r == ndef::Parse::NotFound) return -1;
    if (need > 64 || have >= 64) return -1;
    while (have < need && have < 64) {
      readPage(have);
      have += 4;
    }
  }
}

int main() {
  // 1. Zapis pudełka -> odczyt
  for (int n : {1, 7, 42, 999, 1234, 9999}) {
    uint8_t out[32];
    size_t len = ndef::buildNumber(n, out, sizeof(out));
    assert(len > 0 && len % 4 == 0 && len <= 16);
    assert(readLikeBox(std::vector<uint8_t>(out, out + len)) == n);
  }
  uint8_t tmp[32];
  assert(ndef::buildNumber(0, tmp, sizeof(tmp)) == 0);
  assert(ndef::buildNumber(10000, tmp, sizeof(tmp)) == 0);

  // 2. Karta zapisana np. aplikacją NFC Tools (język "en")
  assert(readLikeBox({0x03, 0x09, 0xD1, 0x01, 0x05, 'T', 0x02, 'e', 'n', '4', '2', 0xFE}) == 42);
  // 3. Lock Control TLV przed wiadomością
  assert(readLikeBox({0x01, 0x03, 0xA0, 0x0C, 0x34, 0x03, 0x08, 0xD1, 0x01, 0x04, 'T', 0x02, 'p', 'l', '5', 0xFE}) == 5);
  // 4. Pusta wiadomość NDEF (fabrycznie nowa karta)
  assert(readLikeBox({0x03, 0x00, 0xFE}) == -1);
  // 5. Same zera
  assert(readLikeBox(std::vector<uint8_t>(64, 0)) == -1);
  // 6. Rekord URI zamiast tekstu
  assert(readLikeBox({0x03, 0x0A, 0xD1, 0x01, 0x06, 'U', 0x04, 'a', '.', 'p', 'l', '/', 0xFE}) == -1);
  // 7. Tekst, który nie jest numerem
  assert(readLikeBox({0x03, 0x0B, 0xD1, 0x01, 0x07, 'T', 0x02, 'p', 'l', 'a', 'l', 'a', 'X', 0xFE}) == -1);
  // 8. Prefiks aacbox:
  assert(readLikeBox({0x03, 0x0F, 0xD1, 0x01, 0x0B, 'T', 0x02, 'p', 'l', 'a', 'a', 'c', 'b', 'o', 'x', ':', '3', 0xFE}) == 3);

  // 9. parseNumber
  assert(ndef::parseNumber("7") == 7);
  assert(ndef::parseNumber(" 12 ") == 12);
  assert(ndef::parseNumber("AACBOX:0007") == 7);
  assert(ndef::parseNumber("aacbox: 15") == 15);
  assert(ndef::parseNumber("0") == -1);
  assert(ndef::parseNumber("12345") == -1);
  assert(ndef::parseNumber("7a") == -1);
  assert(ndef::parseNumber("") == -1);
  assert(ndef::parseNumber("aacbox:") == -1);

  printf("ndef: wszystkie testy OK\n");
  return 0;
}
