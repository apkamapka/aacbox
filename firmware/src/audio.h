#pragma once
#include <Arduino.h>

// Odtwarzanie przez MAX98357A we własnym wątku, żeby Bluetooth i czytnik
// działały w trakcie mówienia.
namespace audio {

enum class Tone : uint8_t {
  Unknown,  // dwa niskie piknięcia: karta nieprzypisana
  Success,  // dwa rosnące dźwięki: karta dodana / telefon dodany
  Test,     // krótka melodia do sprawdzenia głośności
  Error,    // jeden niski dźwięk: coś poszło nie tak
};

void begin();
void setVolume(uint8_t volume);  // 0–100
void playFile(const String& path);  // surowy PCM 16 kHz / 16 bit / mono
void playTone(Tone tone);
void stop();
void stopAndWait(uint32_t timeoutMs = 600);
bool busy();

}  // namespace audio
