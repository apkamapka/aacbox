#pragma once
// Pilnuje czytnika kart: kiedy uznać kartę za zdjętą, a kiedy czytnik uruchomić od nowa.
// PN532 po chwilowym spadku zasilania (Wi-Fi i głośnik naraz) milczy, dopóki się go
// nie skonfiguruje. Czyste C++ bez Arduino (testy: firmware/test_host).
#include <stdint.h>

class ReaderWatch {
 public:
  static constexpr uint8_t MISSES = 3;             // tyle razy „nie ma karty” = karta zdjęta
  static constexpr uint8_t SILENT_POLLS = 3;       // tyle pytań bez odpowiedzi = uruchom od nowa
  static constexpr uint8_t DEAD_RESTARTS = 3;      // tyle nieudanych uruchomień = awaria
  static constexpr uint32_t RESTART_EVERY_MS = 1000;
  static constexpr uint32_t SILENT_GONE_MS = 5000;  // czytnik milczy tak długo = nie wiemy nic o karcie
  static constexpr uint32_t REFRESH_MS = 10000;     // bez kart: zapobiegawcze odświeżenie

  void card(uint32_t now) {
    heard();
    misses_ = 0;
    quietSince_ = now;
  }

  void none(uint32_t) {
    heard();
    if (misses_ < 250) misses_++;
  }

  // Czytnik nie odpowiedział albo odpowiedział śmieciami. To nie znaczy, że karty nie ma.
  void silent(uint32_t now) {
    if (silent_ == 0) silentSince_ = now;
    if (silent_ < 250) silent_++;
  }

  bool cardGone(uint32_t now) const {
    return misses_ >= MISSES || (silent_ > 0 && now - silentSince_ >= SILENT_GONE_MS);
  }

  bool restartDue(uint32_t now) const {
    return silent_ >= SILENT_POLLS && (restarts_ == 0 || now - restartedAt_ >= RESTART_EVERY_MS);
  }

  void restarted(bool ok, uint32_t now) {
    restartedAt_ = now;
    quietSince_ = now;
    if (restarts_ < 250) restarts_++;
    if (ok) silent_ = 0;  // `restarts_` zeruje dopiero prawdziwa odpowiedź
  }

  bool refreshDue(uint32_t now) const { return silent_ == 0 && now - quietSince_ >= REFRESH_MS; }
  void refreshed(uint32_t now) { quietSince_ = now; }

  bool dead() const { return silent_ > 0 && restarts_ >= DEAD_RESTARTS; }

 private:
  void heard() {
    silent_ = 0;
    restarts_ = 0;
  }

  uint8_t misses_ = 0;
  uint8_t silent_ = 0;
  uint8_t restarts_ = 0;
  uint32_t silentSince_ = 0;
  uint32_t restartedAt_ = 0;
  uint32_t quietSince_ = 0;
};
