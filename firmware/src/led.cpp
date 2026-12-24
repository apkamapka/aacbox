#include "led.h"

#include "config.h"

namespace led {
namespace {

Mode mode = Mode::Idle;
uint32_t flashUntil = 0;
uint8_t flashR = 0, flashG = 0, flashB = 0;
uint8_t lastR = 255, lastG = 255, lastB = 255;

void write(uint8_t r, uint8_t g, uint8_t b) {
  if (r == lastR && g == lastG && b == lastB) return;
  lastR = r;
  lastG = g;
  lastB = b;
  rgbLedWrite(PIN_RGB_LED, r, g, b);
}

}  // namespace

void begin() { write(0, 0, 0); }

void setMode(Mode m) { mode = m; }

void flashOk() {
  flashR = 0;
  flashG = 40;
  flashB = 0;
  flashUntil = millis() + 400;
}

void flashUnknown() {
  flashR = 40;
  flashG = 0;
  flashB = 0;
  flashUntil = millis() + 400;
}

void tick() {
  uint32_t now = millis();
  if (now < flashUntil) {
    write(flashR, flashG, flashB);
    return;
  }
  bool blinkOn = (now / 500) % 2 == 0;
  switch (mode) {
    case Mode::Idle:
      write(0, 0, 0);
      break;
    case Mode::Pairing:
      write(0, 0, blinkOn ? 40 : 0);
      break;
    case Mode::Connected:
      write(0, 0, 6);
      break;
    case Mode::Learning:
      write(blinkOn ? 40 : 0, blinkOn ? 30 : 0, 0);
      break;
    case Mode::Calling:
      write(blinkOn ? 40 : 0, blinkOn ? 12 : 0, 0);
      break;
    case Mode::Coming:
      write(0, 30, 0);
      break;
    case Mode::Error:
      write(blinkOn ? 40 : 0, 0, 0);
      break;
  }
}

}  // namespace led
