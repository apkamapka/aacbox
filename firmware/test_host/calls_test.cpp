// Test wezwań na komputerze: g++ -std=c++17 -I../src calls_test.cpp && ./a.out
#include <stdio.h>
#include <stdlib.h>

#include <string>
#include <vector>

#include "calls.h"

using calls::Action;

#define CHECK(x)                                              \
  do {                                                        \
    if (!(x)) {                                               \
      printf("BŁĄD %s:%d: %s\n", __FILE__, __LINE__, #x);     \
      exit(1);                                                \
    }                                                         \
  } while (0)

// Udawany czas i serwer: co 100 ms pytamy maszynę, co wysłać.
struct Sim {
  calls::Machine m;
  calls::Settings s;
  uint32_t now;
  bool online = true;
  uint32_t serverAcks = 0;
  int polls = 0;
  int ackEvents = 0;
  std::vector<uint32_t> pushes;  // czasy powiadomień (ms od startu)
  std::vector<std::string> pushIds, ends;
  uint32_t t0;

  explicit Sim(uint32_t start) : now(start), t0(start) {}

  void step() {
    Action a = m.next(now, s);
    if (a == Action::None) return;
    std::string id = a == Action::End ? m.endId() : m.id();
    if (online) {
      if (a == Action::Push) {
        pushes.push_back(now - t0);
        pushIds.push_back(id);
      } else if (a == Action::End) {
        ends.push_back(id);
        serverAcks = 0;
      } else {
        polls++;
      }
    }
    if (m.done(a, id.c_str(), online, serverAcks, now)) ackEvents++;
  }

  void run(uint32_t ms) {
    for (uint32_t t = 0; t < ms; t += 100) {
      step();
      now += 100;
    }
  }
};

static void scenario(uint32_t start) {
  {  // 1. karta leży 5 min: od razu i co 2 min
    Sim x(start);
    CHECK(x.m.placed("7", "a1", x.now));
    x.run(5 * 60000);
    CHECK(x.pushes.size() == 3);
    CHECK(x.pushes[0] == 0 && x.pushes[1] == 120000 && x.pushes[2] == 240000);
    CHECK(x.m.waiting());
    x.m.removed(x.now);
    x.run(14000);
    CHECK(x.ends.empty());
    x.run(3000);
    CHECK(x.ends.size() == 1 && x.ends[0] == "a1" && x.m.idle());
    x.run(600000);
    CHECK(x.pushes.size() == 3 && x.ends.size() == 1);
  }
  {  // 2. „Idę” po 30 s: cisza 5 min od kliknięcia, potem znowu przypomina
    Sim x(start);
    x.m.placed("7", "a1", x.now);
    x.run(30000);
    x.serverAcks = 1;
    x.run(5000);
    CHECK(x.ackEvents == 1 && x.m.acked() && x.pushes.size() == 1);
    int polls = x.polls;
    x.run(290000);
    CHECK(x.pushes.size() == 1 && x.polls == polls);  // po „Idę” nie pytamy serwera
    x.run(10000);
    CHECK(x.pushes.size() == 2 && !x.m.acked());
    x.run(120000);
    CHECK(x.pushes.size() == 3);
    x.serverAcks = 2;
    x.run(5000);
    CHECK(x.ackEvents == 2 && x.m.acked());
  }
  {  // 3. bez przypomnień: jedno powiadomienie, ale „Idę” dalej działa
    Sim x(start);
    x.s.remindMs = 0;
    x.s.snoozeMs = 0;
    x.m.placed("7", "a1", x.now);
    x.run(3600000);
    CHECK(x.pushes.size() == 1);
    CHECK(x.polls > 200 && x.polls < 280);  // 10 min co 4 s, potem co 30 s
    x.serverAcks = 1;
    x.run(31000);
    CHECK(x.ackEvents == 1);
    x.run(3600000);
    CHECK(x.pushes.size() == 1);
  }
  {  // 4. szybkie położenie i zdjęcie: powiadomienie i tak wychodzi
    Sim x(start);
    x.online = false;
    x.m.placed("7", "a1", x.now);
    x.run(1000);
    x.m.removed(x.now);
    x.run(20000);
    CHECK(x.pushes.empty());
    x.online = true;
    x.run(30000);
    CHECK(x.pushes.size() == 1 && x.ends.size() == 1);
  }
  {  // 5. brak internetu ponad 3 min po zdjęciu karty: rezygnujemy
    Sim x(start);
    x.online = false;
    x.m.placed("7", "a1", x.now);
    x.run(1000);
    x.m.removed(x.now);
    x.run(300000);
    CHECK(x.m.idle());
    x.online = true;
    x.run(60000);
    CHECK(x.pushes.empty() && x.ends.empty());
  }
  {  // 6. ta sama karta wraca po 5 s: bez nowego powiadomienia
    Sim x(start);
    x.m.placed("7", "a1", x.now);
    x.run(10000);
    x.m.removed(x.now);
    x.run(5000);
    CHECK(!x.m.placed("7", "a2", x.now));
    x.run(60000);
    CHECK(x.pushes.size() == 1 && x.ends.empty());
    x.m.removed(x.now);
    x.run(20000);
    CHECK(x.m.placed("7", "a3", x.now));  // po 20 s to nowe wezwanie
    x.run(1000);
    CHECK(x.pushes.size() == 2 && x.pushIds[1] == "a3" && x.ends.size() == 1);
  }
  {  // 7. inna karta: nowe powiadomienie od razu, stare zakończone
    Sim x(start);
    x.m.placed("7", "a1", x.now);
    x.run(10000);
    x.m.removed(x.now);
    x.m.placed("8", "b1", x.now);
    x.run(1000);
    CHECK(x.pushes.size() == 2 && x.pushIds[1] == "b1");
    CHECK(x.ends.size() == 1 && x.ends[0] == "a1");
  }
  {  // 8. karta zmieniona w trakcie wysyłania: pierwsze wezwanie też zostaje zakończone
    Sim x(start);
    x.m.placed("7", "a1", x.now);
    CHECK(x.m.next(x.now, x.s) == Action::Push);
    x.m.removed(x.now);
    x.m.placed("8", "b1", x.now);
    CHECK(!x.m.done(Action::Push, "a1", true, 0, x.now));
    x.run(1000);
    CHECK(x.pushIds.size() == 1 && x.pushIds[0] == "b1");
    CHECK(x.ends.size() == 1 && x.ends[0] == "a1");
  }
  {  // 9. „Idę” kliknięte tuż przed przypomnieniem: serwer odsyła je zamiast powiadomienia
    Sim x(start);
    x.m.placed("7", "a1", x.now);
    CHECK(x.m.next(x.now, x.s) == Action::Push);
    x.m.done(Action::Push, "a1", true, 0, x.now);
    x.now += 120000;
    CHECK(x.m.next(x.now, x.s) == Action::Push);
    CHECK(x.m.pushNumber() == 2);
    CHECK(x.m.done(Action::Push, "a1", true, 1, x.now));
    CHECK(x.m.acked() && x.m.pushNumber() == 2);
  }
  {  // 10. przerwy w internecie: próby coraz rzadsze, najwyżej co minutę
    Sim x(start);
    x.online = false;
    x.m.placed("7", "a1", x.now);
    int tries = 0;
    for (uint32_t t = 0; t < 600000; t += 100) {
      Action a = x.m.next(x.now, x.s);
      if (a != Action::None) {
        tries++;
        x.m.done(a, x.m.id(), false, 0, x.now);
      }
      x.now += 100;
    }
    CHECK(tries >= 12 && tries <= 16);
  }
}

int main() {
  scenario(1000);
  scenario(0xFFFFFFFFu - 60000);  // licznik millis() przekręca się w trakcie
  printf("calls: wszystkie testy OK\n");
  return 0;
}
