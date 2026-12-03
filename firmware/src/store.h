#pragma once
#include <Arduino.h>

#include <vector>

// Pamięć pudełka (LittleFS):
//   /cfg.json      ustawienia + lista kart
//   /auth.json     sparowane telefony
//   /a/<id>.pcm    dźwięk karty
//   /i/<id>.jpg    obrazek karty (własne zdjęcie)
namespace store {

struct Card {
  String id;      // "7" albo "U04A1B2C3"
  int num = 0;    // numer z naklejki (0 = karta rozpoznawana po UID)
  String label;   // podpis
  String text;    // tekst dla syntezatora
  String sym;     // symbol z biblioteki aplikacji
  String kind = "tts";  // "tts" albo "rec"
  uint32_t audioLen = 0;
  uint32_t audioCrc = 0;
  uint32_t imageCrc = 0;  // 0 = brak własnego obrazka
};

struct Settings {
  String name;
  uint8_t volume = 60;
  uint16_t repeatS = 15;
  int nextNumber = 1;
};

bool begin();
Settings& settings();
std::vector<Card>& cards();
Card* find(const String& id);
Card* upsert(const String& id);  // nullptr, gdy kart jest za dużo
bool removeCard(const String& id);
bool save();
String configJson();  // dla aplikacji (z wolnym miejscem)

bool validId(const String& id);
String audioPath(const String& id);
String imagePath(const String& id);
bool writeFileAtomic(const String& path, const uint8_t* data, size_t size);
bool removeFile(const String& path);
uint8_t* readFile(const String& path, size_t& size);  // bufor w PSRAM, zwolnij free()
size_t freeBytes();

// Sparowane telefony
bool isPhoneKnown(const String& token);
bool addPhone(const String& token, const String& phoneName);
void forgetOtherPhones(const String& keepToken);
size_t phoneCount();

}  // namespace store
