#pragma once
// Wezwanie opiekuna: kiedy wysłać powiadomienie, kiedy zapytać serwer o „Idę”,
// kiedy zgłosić zdjęcie karty. Czyste C++ bez Arduino (testy: firmware/test_host).
//
// Karta leży  -> powiadomienie od razu, potem przypomnienia co `remindMs`.
// „Idę”       -> cisza przez `snoozeMs`; jeśli karta dalej leży, przypominamy znowu.
// Karta zdjęta -> koniec (powrót tej samej karty w ciągu 15 s to ciąg dalszy).
#include <stdint.h>
#include <string.h>

namespace calls {

constexpr uint32_t LINGER_MS = 15000;         // chwilowe podniesienie karty nie kończy wezwania
constexpr uint32_t POLL_FAST_MS = 4000;       // jak często pytamy o „Idę”
constexpr uint32_t POLL_SLOW_MS = 30000;      // ...gdy od powiadomienia minęło 10 minut
constexpr uint32_t POLL_FAST_FOR_MS = 600000;
constexpr uint32_t GIVE_UP_MS = 180000;       // zdjęta karta: niewysłane wezwanie po 3 min jest nieaktualne
constexpr uint32_t RETRY_MIN_MS = 3000;
constexpr uint32_t RETRY_MAX_MS = 60000;

struct Settings {
  uint32_t remindMs = 120000;  // 0 = bez przypomnień
  uint32_t snoozeMs = 300000;  // 0 = po „Idę” już nie przypominaj
};

enum class Action : uint8_t { None, Push, Poll, End };

// millis() przekręca się po 49 dniach: porównujemy różnice, nie wartości.
inline bool reached(uint32_t now, uint32_t at) { return static_cast<int32_t>(now - at) >= 0; }

class Machine {
 public:
  // Karta na pudełku. newId: identyfikator nowego wezwania (16 znaków hex).
  // Zwraca true, gdy zaczyna się nowe wezwanie.
  bool placed(const char* card, const char* newId, uint32_t now) {
    if (active_ && !lying_ && now - removedAt_ < LINGER_MS && !strcmp(card, card_)) {
      lying_ = true;
      return false;
    }
    if (active_ && pushes_ > 0) copy(endId_, id_, sizeof(endId_));  // poprzednia karta: zgłoś koniec
    copy(card_, card, sizeof(card_));
    copy(id_, newId, sizeof(id_));
    active_ = true;
    lying_ = true;
    acked_ = false;
    pushes_ = 0;
    acks_ = 0;
    placedAt_ = now;
    retryAt_ = now;
    fails_ = 0;
    return true;
  }

  void removed(uint32_t now) {
    if (!active_ || !lying_) return;
    lying_ = false;
    removedAt_ = now;
  }

  // Co teraz wysłać. Wołane często; wynik trzeba zgłosić przez done().
  Action next(uint32_t now, const Settings& s) {
    if (!reached(now, retryAt_)) return Action::None;
    if (active_ && pushes_ == 0) {
      // Także po szybkim zdjęciu karty: dziecko o coś prosiło.
      if (lying_ || now - placedAt_ <= GIVE_UP_MS) return Action::Push;
      clear();
    }
    if (endId_[0]) return Action::End;
    if (!active_) return Action::None;
    if (!lying_) {
      if (now - removedAt_ < LINGER_MS) return Action::None;
      copy(endId_, id_, sizeof(endId_));
      clear();
      return Action::End;
    }
    uint32_t wait = acked_ ? s.snoozeMs : s.remindMs;
    if (wait > 0 && now - since_ >= wait) return Action::Push;
    if (!acked_ && reached(now, pollAt_)) return Action::Poll;
    return Action::None;
  }

  // Wynik wysyłki dla wezwania forId (w trakcie wysyłania karta mogła się zmienić).
  // acks: ile razy ktoś kliknął „Idę” w tym wezwaniu.
  // Zwraca true, gdy właśnie przyszło nowe „Idę”.
  bool done(Action action, const char* forId, bool ok, uint32_t acks, uint32_t now) {
    if (!ok) {
      uint32_t wait = RETRY_MIN_MS << (fails_ < 5 ? fails_ : 5);
      if (wait > RETRY_MAX_MS) wait = RETRY_MAX_MS;
      if (fails_ < 250) fails_++;
      retryAt_ = now + wait;
      return false;
    }
    fails_ = 0;
    retryAt_ = now;
    if (action == Action::End) {
      if (!strcmp(endId_, forId)) endId_[0] = 0;
      return false;
    }
    if (!active_ || strcmp(id_, forId)) {
      // Powiadomienie poszło, a na pudełku leży już inna karta: tamto trzeba zakończyć.
      if (action == Action::Push) copy(endId_, forId, sizeof(endId_));
      return false;
    }
    if (action == Action::Push && acks <= acks_) {
      pushes_++;
      acked_ = false;
      since_ = now;
      pollAt_ = now + POLL_FAST_MS;
      return false;
    }
    if (acks > acks_) {
      if (pushes_ == 0) pushes_ = 1;
      acks_ = acks;
      acked_ = true;
      since_ = now;
      return true;
    }
    pollAt_ = now + (now - since_ < POLL_FAST_FOR_MS ? POLL_FAST_MS : POLL_SLOW_MS);
    return false;
  }

  void clear() {
    active_ = false;
    lying_ = false;
    acked_ = false;
    pushes_ = 0;
    acks_ = 0;
  }

  bool active() const { return active_; }
  bool lying() const { return lying_; }
  bool acked() const { return active_ && acked_; }
  bool waiting() const { return active_ && lying_ && pushes_ > 0 && !acked_; }
  bool idle() const { return !active_ && !endId_[0]; }
  uint32_t acks() const { return acks_; }
  uint32_t pushNumber() const { return pushes_ + 1; }  // numer następnego powiadomienia
  const char* id() const { return id_; }
  const char* card() const { return card_; }
  const char* endId() const { return endId_; }

 private:
  static void copy(char* to, const char* from, size_t size) {
    strncpy(to, from, size - 1);
    to[size - 1] = 0;
  }

  char card_[24] = {0};
  char id_[20] = {0};
  char endId_[20] = {0};  // wezwanie, którego koniec trzeba jeszcze zgłosić
  bool active_ = false;
  bool lying_ = false;
  bool acked_ = false;
  uint32_t pushes_ = 0;
  uint32_t acks_ = 0;
  uint32_t placedAt_ = 0;
  uint32_t removedAt_ = 0;
  uint32_t since_ = 0;   // ostatnie powiadomienie albo „Idę”
  uint32_t pollAt_ = 0;
  uint32_t retryAt_ = 0;
  uint32_t fails_ = 0;
};

}  // namespace calls
