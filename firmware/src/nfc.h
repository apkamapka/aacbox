#pragma once
#include <Arduino.h>

// Czytnik PN532 (SPI). Numer karty siedzi w naklejce NTAG jako rekord NDEF Text.
namespace nfc {

struct Tag {
  uint8_t uid[10] = {0};
  uint8_t uidLen = 0;

  bool sameAs(const Tag& other) const;
  String uidHex() const;
};

bool begin();
bool ready();

// Szuka karty w polu czytnika. true = karta jest (i jest wybrana do odczytu/zapisu).
bool poll(Tag& tag);

// Odczyt numeru z karty wybranej przez poll().
// type2 = karta ma pamięć NTAG/Ultralight; num = -1, gdy nie ma numeru aacbox.
bool readNumber(int& num, bool& type2);

// Zapis numeru (rekord NDEF Text) na karcie wybranej przez poll() i sprawdzenie.
bool writeNumber(int num);

// "7" albo "aacbox:7" -> 7; inaczej -1.
int parseNumber(const String& text);

}  // namespace nfc
