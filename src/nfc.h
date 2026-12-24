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

// Ponowne uruchomienie, gdy czytnik przestał odpowiadać (np. po spadku zasilania).
bool restart();

// Gdy długo nie ma karty: wyłącza i włącza pole czytnika, ustawia go od nowa.
void refresh();

enum class Poll : uint8_t {
  Card,    // karta jest i jest wybrana do odczytu/zapisu
  None,    // czytnik odpowiedział: nie ma karty
  Silent,  // czytnik nie odpowiedział
};
Poll poll(Tag& tag);

// Odczyt numeru z karty wybranej przez poll().
// type2 = karta ma pamięć NTAG/Ultralight; num = -1, gdy nie ma numeru aacbox.
// false = odczyt się nie udał (za krótko przyłożona) albo to inny rodzaj karty.
bool readNumber(int& num, bool& type2);

// Zapis numeru (rekord NDEF Text) na karcie wybranej przez poll() i sprawdzenie.
bool writeNumber(int num);

// "7" albo "aacbox:7" -> 7; inaczej -1.
int parseNumber(const String& text);

}  // namespace nfc
