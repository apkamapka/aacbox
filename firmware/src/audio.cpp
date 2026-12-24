#include "audio.h"

#include <ESP_I2S.h>
#include <LittleFS.h>
#include <math.h>

#include "adpcm.h"
#include "config.h"

namespace audio {
namespace {

enum class Kind : uint8_t { File, Tone };

struct Request {
  Kind kind;
  Tone tone;
  char path[48];
};

I2SClass i2s;
QueueHandle_t queue = nullptr;
volatile bool stopFlag = false;
volatile bool active = false;  // wątek właśnie gra albo kończy (cisza przed wyłączeniem)
volatile int32_t gainQ15 = 0;
char lastPath[48] = {0};  // ostatnio zlecony plik (pusty = sygnał)
int16_t lastOut = 0;  // ostatnia wysłana próbka (do łagodnego wyciszenia)

constexpr size_t FRAMES = 256;
int16_t inBuf[FRAMES];
int16_t outBuf[FRAMES * 2];  // stereo: ta sama próbka w lewym i prawym kanale

// Plik czytamy po 32 kB (4 s dźwięku), żeby zapis w tle nie zacinał odtwarzania.
constexpr size_t FILE_CHUNK = 64 * adpcm::BLOCK_BYTES;
uint8_t* fileBuf = nullptr;
int16_t blockBuf[adpcm::BLOCK_SAMPLES];

bool interrupted() { return stopFlag || uxQueueMessagesWaiting(queue) > 0; }

void writeFrames(const int16_t* mono, size_t frames) {
  for (size_t i = 0; i < frames; i++) {
    int32_t s = (static_cast<int32_t>(mono[i]) * gainQ15) >> 15;
    if (s > 32767) s = 32767;
    if (s < -32768) s = -32768;
    outBuf[2 * i] = static_cast<int16_t>(s);
    outBuf[2 * i + 1] = static_cast<int16_t>(s);
  }
  if (frames > 0) lastOut = outBuf[2 * (frames - 1)];
  i2s.write(reinterpret_cast<uint8_t*>(outBuf), frames * 4);
}

void writeSilence(uint32_t ms) {
  size_t total = SAMPLE_RATE * ms / 1000;
  memset(outBuf, 0, sizeof(outBuf));
  while (total > 0) {
    size_t n = total > FRAMES ? FRAMES : total;
    i2s.write(reinterpret_cast<uint8_t*>(outBuf), n * 4);
    total -= n;
  }
  lastOut = 0;
}

// Zjazd od ostatniej próbki do zera w 4 ms, żeby przerwanie nie trzaskało.
void fadeOutTail() {
  if (lastOut == 0) return;
  const size_t n = SAMPLE_RATE / 250;
  for (size_t i = 0; i < n && i < FRAMES; i++) {
    int16_t s = static_cast<int16_t>(static_cast<int32_t>(lastOut) * static_cast<int32_t>(n - i) / static_cast<int32_t>(n));
    outBuf[2 * i] = s;
    outBuf[2 * i + 1] = s;
  }
  i2s.write(reinterpret_cast<uint8_t*>(outBuf), n * 4);
  lastOut = 0;
}

// false = przerwane (inna karta, stop).
bool writeSamples(const int16_t* samples, size_t count) {
  for (size_t at = 0; at < count; at += FRAMES) {
    if (interrupted()) return false;
    writeFrames(samples + at, count - at < FRAMES ? count - at : FRAMES);
  }
  return true;
}

void streamFile(const char* path) {
  File f = LittleFS.open(path, "r");
  if (!f || !fileBuf) {
    Serial.printf("[audio] nie mogę otworzyć %s\n", path);
    return;
  }
  alignas(4) uint8_t head[adpcm::HEADER_BYTES];
  size_t got = f.read(head, sizeof(head));
  uint32_t left = 0;  // próbki do zagrania
  bool packed = adpcm::parseHeader(head, got, left);
  bool playing = true;
  if (!packed && got >= 2) playing = writeSamples(reinterpret_cast<int16_t*>(head), got / 2);
  while (playing) {
    size_t n = f.read(fileBuf, FILE_CHUNK);
    if (n < 2) break;
    if (!packed) {
      playing = writeSamples(reinterpret_cast<int16_t*>(fileBuf), n / 2);
      continue;
    }
    for (size_t at = 0; at < n && playing; at += adpcm::BLOCK_BYTES) {
      size_t count = adpcm::decodeBlock(fileBuf + at, n - at < adpcm::BLOCK_BYTES ? n - at : adpcm::BLOCK_BYTES, blockBuf);
      if (count > left) count = left;
      left -= count;
      playing = count > 0 && writeSamples(blockBuf, count);
    }
  }
  f.close();
}

struct Note {
  float freq;  // 0 = pauza
  uint16_t ms;
};

void playNotes(const Note* notes, size_t count) {
  for (size_t k = 0; k < count && !interrupted(); k++) {
    const Note& note = notes[k];
    size_t total = SAMPLE_RATE * note.ms / 1000;
    size_t ramp = SAMPLE_RATE / 200;  // 5 ms narastania i wygaszania
    float phase = 0;
    float step = 2.0f * PI * note.freq / SAMPLE_RATE;
    size_t done = 0;
    while (done < total && !interrupted()) {
      size_t n = total - done > FRAMES ? FRAMES : total - done;
      for (size_t i = 0; i < n; i++) {
        size_t pos = done + i;
        float env = 1.0f;
        if (pos < ramp) env = static_cast<float>(pos) / ramp;
        if (total - pos < ramp) env = static_cast<float>(total - pos) / ramp;
        inBuf[i] = note.freq > 0 ? static_cast<int16_t>(sinf(phase) * 12000.0f * env) : 0;
        phase += step;
        if (phase > 2.0f * PI) phase -= 2.0f * PI;
      }
      writeFrames(inBuf, n);
      done += n;
    }
  }
}

void playToneNow(Tone tone) {
  switch (tone) {
    case Tone::Unknown: {
      static const Note n[] = {{440, 90}, {0, 70}, {440, 90}};
      playNotes(n, 3);
      break;
    }
    case Tone::Success: {
      static const Note n[] = {{660, 110}, {0, 30}, {990, 160}};
      playNotes(n, 3);
      break;
    }
    case Tone::Test: {
      static const Note n[] = {{523, 140}, {659, 140}, {784, 220}};
      playNotes(n, 3);
      break;
    }
    case Tone::Error: {
      static const Note n[] = {{220, 300}};
      playNotes(n, 1);
      break;
    }
    case Tone::Coming: {
      static const Note n[] = {{660, 120}, {0, 20}, {830, 120}, {0, 20}, {990, 260}};
      playNotes(n, 5);
      break;
    }
  }
}

void task(void*) {
  Request req;
  for (;;) {
    if (xQueueReceive(queue, &req, portMAX_DELAY) != pdTRUE) continue;
    active = true;
    stopFlag = false;
    digitalWrite(PIN_AMP_SD, HIGH);
    writeSilence(15);
    if (req.kind == Kind::File) {
      streamFile(req.path);
    } else {
      playToneNow(req.tone);
    }
    fadeOutTail();
    // Kolejna prośba czeka? Gramy od razu, bez wyłączania wzmacniacza.
    if (uxQueueMessagesWaiting(queue) > 0) continue;
    // Bufor DMA trzyma ok. 90 ms dźwięku: dopiero cisza za nim pozwala wyłączyć wzmacniacz.
    writeSilence(120);
    if (uxQueueMessagesWaiting(queue) == 0) {
      digitalWrite(PIN_AMP_SD, LOW);
      active = false;
    }
  }
}

void enqueue(const Request& req) {
  if (!queue) return;
  xQueueOverwrite(queue, &req);
}

}  // namespace

void begin() {
  pinMode(PIN_AMP_SD, OUTPUT);
  digitalWrite(PIN_AMP_SD, LOW);
  i2s.setPins(PIN_I2S_BCLK, PIN_I2S_LRC, PIN_I2S_DIN);
  if (!i2s.begin(I2S_MODE_STD, SAMPLE_RATE, I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO)) {
    Serial.println("[audio] nie udało się uruchomić I2S");
  }
  fileBuf = static_cast<uint8_t*>(ps_malloc(FILE_CHUNK));
  queue = xQueueCreate(1, sizeof(Request));
  setVolume(DEFAULT_VOLUME);
  xTaskCreatePinnedToCore(task, "audio", 6144, nullptr, 5, nullptr, 1);
}

void setVolume(uint8_t volume) {
  if (volume > 100) volume = 100;
  // Krzywa kwadratowa: suwak w aplikacji działa „na ucho” równomiernie.
  gainQ15 = static_cast<int32_t>(volume) * volume * 32768 / 10000;
}

void playFile(const String& path) {
  Request req{};
  req.kind = Kind::File;
  strlcpy(req.path, path.c_str(), sizeof(req.path));
  strlcpy(lastPath, req.path, sizeof(lastPath));
  enqueue(req);
}

uint32_t fileMs(const String& path) {
  File f = LittleFS.open(path, "r");
  if (!f) return 0;
  size_t size = f.size();
  uint8_t head[adpcm::HEADER_BYTES];
  uint32_t samples = 0;
  if (adpcm::parseHeader(head, f.read(head, sizeof(head)), samples)) {
    if (adpcm::fileBytes(samples) != size) samples = 0;  // urwany albo zły plik
  } else {
    samples = size % 2 == 0 ? size / 2 : 0;
  }
  f.close();
  return static_cast<uint64_t>(samples) * 1000 / SAMPLE_RATE;
}

void playTone(Tone tone) {
  Request req{};
  req.kind = Kind::Tone;
  req.tone = tone;
  lastPath[0] = 0;
  enqueue(req);
}

void stop() {
  if (queue) xQueueReset(queue);
  stopFlag = true;
}

void stopAndWait(uint32_t timeoutMs) {
  stop();
  uint32_t start = millis();
  while (busy() && millis() - start < timeoutMs) delay(5);
}

bool busy() { return active || (queue && uxQueueMessagesWaiting(queue) > 0); }

bool isPlaying(const String& path) { return busy() && path == lastPath; }

}  // namespace audio
