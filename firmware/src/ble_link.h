#pragma once
#include <Arduino.h>

// Połączenie z aplikacją przez Bluetooth LE (NimBLE). Protokół: docs/protocol.md
namespace blelink {

void begin(const String& advertisedName);
bool connected();
uint16_t mtu();
void tuneFor(char os);  // 'a' Android, 'i' iPhone: najszybsze łącze, na jakie zgadza się telefon

// Zdarzenia połączenia (każde zwraca true tylko raz).
bool takeConnected();
bool takeDisconnected();

// Komendy JSON od telefonu, w kolejności przyjścia.
bool nextCommand(String& json);

// Wysyłka do telefonu.
bool sendEvent(const String& json);
bool sendData(uint32_t offset, const uint8_t* data, size_t len);
size_t maxDataChunk();

// Odbiór pliku: pakiety DATA trafiają do bufora kołowego w PSRAM, a loop()
// przepisuje je stamtąd do pliku. Dzięki temu plik może być większy niż pamięć.
bool startUpload(size_t size);
void freeUpload();
bool uploadActive();
void setAccepting(bool accepting);
size_t uploadReceived();
size_t uploadSize();
size_t uploadWaiting();                          // odebrane, jeszcze niezabrane
size_t readUpload(uint8_t* out, size_t max);     // zabiera kolejne bajty
bool uploadOverflow();
uint32_t uploadIdleMs();                         // ile czasu nic nie przyszło
bool takeGap(uint32_t& at);

}  // namespace blelink
