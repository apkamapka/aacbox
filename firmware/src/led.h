#pragma once
#include <Arduino.h>

// Dioda RGB na płytce jako wskaźnik stanu.
namespace led {

enum class Mode : uint8_t {
  Idle,       // zgaszona
  Pairing,    // niebieskie mruganie: można dodać nowy telefon
  Connected,  // słaby niebieski: telefon połączony
  Learning,   // żółte mruganie: czekam na kartę
  Calling,    // pomarańczowe mruganie: powiadomienie wysłane, czekam na „Idę”
  Coming,     // zielony: opiekun kliknął „Idę”
  Error,      // czerwone mruganie: brak czytnika NFC albo pamięci
};

void begin();
void setMode(Mode mode);
void flashOk();       // zielony błysk: karta rozpoznana
void flashUnknown();  // czerwony błysk: nieznana karta
void tick();          // wołać często z loop()

}  // namespace led
