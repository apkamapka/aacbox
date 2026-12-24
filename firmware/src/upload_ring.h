#pragma once
// Odbiór dużego pliku z telefonu: pakiety trafiają do bufora kołowego, a loop()
// przepisuje je do pamięci flash. Telefon wysyła szybciej, niż bufor się opróżnia?
// Wtedy nadmiar przepada, a pudełko prosi o powtórkę od pierwszego brakującego bajtu.
// Czyste C++ bez Arduino i bez blokad (testy: firmware/test_host).
#include <stddef.h>
#include <stdint.h>
#include <string.h>

class UploadRing {
 public:
  void setMemory(uint8_t* memory, size_t capacity) {
    memory_ = memory;
    capacity_ = capacity;
  }

  bool start(size_t size) {
    stop();
    if (!memory_) return false;
    size_ = size;
    active_ = accepting_ = true;
    return true;
  }

  void stop() {
    active_ = accepting_ = false;
    size_ = received_ = taken_ = 0;
    gapPending_ = gapReported_ = overflow_ = false;
    lastOffset_ = 0;
  }

  void setAccepting(bool accepting) {
    accepting_ = accepting && active_;
    if (accepting) gapReported_ = gapPending_ = false;
  }

  // Pakiet od telefonu. Przyjmujemy tylko kolejny oczekiwany kawałek i tylko
  // gdy jest na niego miejsce. O luce mówimy raz, a potem znowu, gdy telefon
  // już się cofnął i mimo to coś zginęło.
  void add(uint32_t offset, const uint8_t* data, size_t n) {
    if (!active_ || !accepting_) return;
    if (offset == received_ && received_ + n > size_) {
      overflow_ = true;
    } else if (offset != received_ || received_ - taken_ + n > capacity_) {
      if (!gapReported_ || offset < lastOffset_) gapPending_ = gapReported_ = true;
    } else {
      size_t at = received_ % capacity_;
      size_t first = capacity_ - at < n ? capacity_ - at : n;
      memcpy(memory_ + at, data, first);
      if (n > first) memcpy(memory_, data + first, n - first);
      received_ += n;
      gapReported_ = gapPending_ = false;
    }
    lastOffset_ = offset;
  }

  // Luka: telefon ma wysyłać dalej od received(). Gdy powodem był pełny bufor,
  // czekamy z tym, aż połowa się opróżni.
  bool takeGap() {
    if (!gapPending_ || waiting() > capacity_ / 2) return false;
    gapPending_ = false;
    return true;
  }

  // Kopiuje do max kolejnych bajtów; zwalnia je dopiero drop(). Dzięki temu
  // kopiować można bez blokady: dopisujący nie rusza danych sprzed drop().
  size_t peek(uint8_t* out, size_t max) const {
    size_t n = waiting() < max ? waiting() : max;
    size_t at = capacity_ > 0 ? taken_ % capacity_ : 0;
    size_t first = capacity_ - at < n ? capacity_ - at : n;
    if (n > 0) memcpy(out, memory_ + at, first);
    if (n > first) memcpy(out + first, memory_, n - first);
    return n;
  }
  void drop(size_t n) { taken_ += n; }

  bool active() const { return active_; }
  bool overflow() const { return overflow_; }
  size_t size() const { return size_; }
  size_t received() const { return received_; }
  size_t waiting() const { return received_ - taken_; }  // odebrane, jeszcze niezapisane

 private:
  uint8_t* memory_ = nullptr;
  size_t capacity_ = 0;
  bool active_ = false;
  bool accepting_ = false;
  bool overflow_ = false;
  bool gapPending_ = false;
  bool gapReported_ = false;
  size_t size_ = 0;
  size_t received_ = 0;
  size_t taken_ = 0;
  uint32_t lastOffset_ = 0;
};
