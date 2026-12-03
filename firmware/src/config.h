#pragma once
#include <Arduino.h>

// ---- Wersje ----
constexpr const char* FW_VERSION = "1.0.0";
constexpr int PROTOCOL_VERSION = 1;  // docs/protocol.md

// ---- Piny ----
// Czytnik PN532 V3, tryb SPI (przełączniki na płytce: 1 OFF, 2 ON)
constexpr uint8_t PIN_NFC_SCK = 12;
constexpr uint8_t PIN_NFC_MISO = 13;
constexpr uint8_t PIN_NFC_MOSI = 11;
constexpr uint8_t PIN_NFC_SS = 10;

// Wzmacniacz MAX98357A (I2S)
constexpr int8_t PIN_I2S_BCLK = 5;
constexpr int8_t PIN_I2S_LRC = 6;
constexpr int8_t PIN_I2S_DIN = 7;
constexpr uint8_t PIN_AMP_SD = 8;  // LOW = wzmacniacz wyłączony (cisza), HIGH = gra

#ifndef PIN_RGB_LED
#define PIN_RGB_LED 48
#endif

// ---- Bluetooth (docs/protocol.md) ----
constexpr const char* BLE_SERVICE_UUID = "a7c80001-5b1e-4e2c-9f4a-3d6b8e1aacb0";
constexpr const char* BLE_CMD_UUID = "a7c80002-5b1e-4e2c-9f4a-3d6b8e1aacb0";
constexpr const char* BLE_EVT_UUID = "a7c80003-5b1e-4e2c-9f4a-3d6b8e1aacb0";
constexpr const char* BLE_DATA_UUID = "a7c80004-5b1e-4e2c-9f4a-3d6b8e1aacb0";

// ---- Dźwięk ----
constexpr uint32_t SAMPLE_RATE = 16000;        // PCM 16 bit mono
constexpr size_t MAX_AUDIO_BYTES = 512000;     // ok. 16 s
constexpr size_t MAX_IMAGE_BYTES = 65536;

// ---- Zachowanie ----
constexpr uint32_t PAIR_WINDOW_MS = 120000;    // nowy telefon tylko przez 2 min po włączeniu
constexpr uint32_t LEARN_TIMEOUT_MS = 30000;   // tyle czekamy na kartę w trybie nauki
constexpr uint32_t NFC_POLL_MS = 150;          // co ile pytamy czytnik o kartę
constexpr uint8_t NFC_MISSES_TO_REMOVE = 3;    // tyle pustych odczytów = karta zdjęta
constexpr uint8_t DEFAULT_VOLUME = 60;         // 0–100
constexpr uint16_t DEFAULT_REPEAT_S = 15;      // 0 = nie powtarzaj
constexpr size_t MAX_CARDS = 300;
constexpr size_t MAX_PHONES = 8;
constexpr size_t MAX_NAME_BYTES = 24;
constexpr size_t MAX_LABEL_BYTES = 80;
constexpr size_t MAX_TEXT_BYTES = 300;
constexpr size_t MAX_SYMBOL_BYTES = 64;
