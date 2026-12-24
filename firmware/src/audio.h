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
  Coming,   // trzy rosnące dźwięki: opiekun kliknął „Idę”
};

void begin();
void setVolume(uint8_t volume);  // 0–100
void playFile(const String& path);  // ADPCM (adpcm.h) albo surowy PCM z programu 1.0
uint32_t fileMs(const String& path);  // długość dźwięku; 0 = nie da się odtworzyć
void playTone(Tone tone);
void stop();
void stopAndWait(uint32_t timeoutMs = 600);
bool busy();
bool isPlaying(const String& path);  // ten plik właśnie gra albo zaraz zagra

}  // namespace audio
