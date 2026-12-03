#pragma once
#include <Arduino.h>

// Połączenie z aplikacją przez Bluetooth LE (NimBLE). Protokół: docs/protocol.md
namespace blelink {

void begin(const String& advertisedName);
bool connected();
uint16_t mtu();

// Zdarzenia połączenia (każde zwraca true tylko raz).
bool takeConnected();
bool takeDisconnected();

// Komendy JSON od telefonu, w kolejności przyjścia.
bool nextCommand(String& json);

// Wysyłka do telefonu.
bool sendEvent(const String& json);
bool sendData(uint32_t offset, const uint8_t* data, size_t len);
size_t maxDataChunk();

// Odbiór pliku (pakiety DATA trafiają prosto do bufora w PSRAM).
bool startUpload(size_t size);
void freeUpload();
bool uploadActive();
void setAccepting(bool accepting);
size_t uploadReceived();
size_t uploadSize();
bool uploadOverflow();
bool takeGap(uint32_t& at);
const uint8_t* uploadData();

}  // namespace blelink
