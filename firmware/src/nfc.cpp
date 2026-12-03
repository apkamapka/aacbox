#include "nfc.h"

#include <Adafruit_PN532.h>

#include "config.h"
#include "ndef.h"

namespace nfc {
namespace {

// Programowe SPI na wybranych pinach (zalecane przez Adafruit dla PN532).
Adafruit_PN532 pn532(PIN_NFC_SCK, PIN_NFC_MISO, PIN_NFC_MOSI, PIN_NFC_SS);
bool isReady = false;

constexpr size_t MAX_READ = 64;  // pierwsze 16 stron pamięci użytkownika

bool readPage(uint8_t page, uint8_t* out4) { return pn532.ntag2xx_ReadPage(page, out4) == 1; }

bool writePage(uint8_t page, const uint8_t* data4) {
  uint8_t copy[4];
  memcpy(copy, data4, 4);
  return pn532.ntag2xx_WritePage(page, copy) == 1;
}

}  // namespace

bool Tag::sameAs(const Tag& other) const {
  return uidLen == other.uidLen && uidLen > 0 && memcmp(uid, other.uid, uidLen) == 0;
}

String Tag::uidHex() const {
  String s;
  char b[3];
  for (uint8_t i = 0; i < uidLen; i++) {
    snprintf(b, sizeof(b), "%02X", uid[i]);
    s += b;
  }
  return s;
}

bool begin() {
  pn532.begin();
  uint32_t version = 0;
  for (int attempt = 0; attempt < 3 && version == 0; attempt++) {
    version = pn532.getFirmwareVersion();
    if (version == 0) delay(150);
  }
  if (version == 0) {
    Serial.println("[nfc] czytnik PN532 nie odpowiada (przewody? przełączniki SPI?)");
    isReady = false;
    return false;
  }
  Serial.printf("[nfc] PN5%02X, firmware %lu.%lu\n", static_cast<unsigned>((version >> 24) & 0xFF),
                static_cast<unsigned long>((version >> 16) & 0xFF), static_cast<unsigned long>((version >> 8) & 0xFF));
  pn532.SAMConfig();
  // Mało prób na jedno pytanie: bez karty czytnik odpowiada od razu.
  pn532.setPassiveActivationRetries(0x02);
  isReady = true;
  return true;
}

bool ready() { return isReady; }

bool poll(Tag& tag) {
  if (!isReady) return false;
  uint8_t uid[10] = {0};
  uint8_t len = 0;
  if (!pn532.readPassiveTargetID(PN532_MIFARE_ISO14443A, uid, &len, 100)) return false;
  if (len == 0 || len > sizeof(tag.uid)) return false;
  memcpy(tag.uid, uid, len);
  tag.uidLen = len;
  return true;
}

int parseNumber(const String& text) { return ndef::parseNumber(text.c_str()); }

bool readNumber(int& num, bool& type2) {
  num = -1;
  type2 = false;
  uint8_t buf[MAX_READ] = {0};
  // Strona 4 = początek pamięci użytkownika. Brak odczytu = to nie jest NTAG/Ultralight.
  if (!readPage(4, buf)) return false;
  type2 = true;
  size_t have = 4;
  while (true) {
    char text[33];
    size_t need = 0;
    ndef::Parse result = ndef::findText(buf, have, text, sizeof(text), need);
    if (result == ndef::Parse::Found) {
      num = ndef::parseNumber(text);
      return true;
    }
    if (result == ndef::Parse::NotFound) return true;
    if (need > MAX_READ || have >= MAX_READ) return true;  // za długie, to nie nasza karta
    while (have < need && have < MAX_READ) {
      if (!readPage(4 + have / 4, buf + have)) return true;
      have += 4;
    }
  }
}

bool writeNumber(int num) {
  uint8_t msg[32];
  size_t total = ndef::buildNumber(num, msg, sizeof(msg));
  if (total == 0) return false;
  for (size_t off = 0; off < total; off += 4) {
    if (!writePage(4 + off / 4, msg + off)) {
      Serial.printf("[nfc] zapis strony %u nieudany\n", static_cast<unsigned>(4 + off / 4));
      return false;
    }
  }
  int check = -1;
  bool type2 = false;
  return readNumber(check, type2) && check == num;
}

}  // namespace nfc
