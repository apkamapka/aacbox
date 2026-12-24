#include "../src/reader_watch.h"

#include <assert.h>
#include <stdio.h>

int main() {
  {  // zwykłe zdjęcie karty
    ReaderWatch w;
    w.card(1000);
    w.none(1150);
    w.none(1300);
    assert(!w.cardGone(1300));
    w.none(1450);
    assert(w.cardGone(1450) && !w.restartDue(1450) && !w.dead());
  }
  {  // czytnik gubi się pod leżącą kartą: wznowienie, karta nie jest „zdjęta”
    ReaderWatch w;
    w.card(1000);
    w.silent(1250);
    w.silent(1500);
    assert(!w.restartDue(1500));
    w.silent(1750);
    assert(w.restartDue(1750) && !w.cardGone(1750));
    w.restarted(true, 1800);
    assert(!w.restartDue(1800) && !w.dead());
    w.card(1950);
    assert(!w.cardGone(1950));
  }
  {  // odłączony czytnik: próby co sekundę, awaria, a po podłączeniu powrót
    ReaderWatch w;
    w.card(1000);
    uint32_t now = 1000;
    int tries = 0;
    for (int i = 0; i < 40; i++) {
      now += 250;
      w.silent(now);
      if (w.restartDue(now)) {
        w.restarted(false, now);
        tries++;
      }
    }
    assert(tries >= 8 && tries <= 11);
    assert(w.dead() && w.cardGone(now));
    w.restarted(true, now);
    assert(!w.dead());
    w.none(now + 150);
    assert(!w.dead() && !w.restartDue(now + 150));
  }
  {  // uruchamia się, ale zaraz znów milczy: nie częściej niż co sekundę
    ReaderWatch w;
    uint32_t now = 5000;
    int tries = 0;
    for (int i = 0; i < 40; i++) {
      now += 100;
      w.silent(now);
      if (w.restartDue(now)) {
        w.restarted(true, now);
        tries++;
      }
    }
    assert(tries >= 3 && tries <= 5);
  }
  {  // odświeżanie w spokoju, także gdy millis() się przekręca
    ReaderWatch w;
    w.card(0xFFFFF000u);
    assert(!w.refreshDue(0xFFFFF000u + 9999));
    assert(w.refreshDue(0xFFFFF000u + 10000));
    w.refreshed(0xFFFFF000u + 10000);
    assert(!w.refreshDue(0xFFFFF000u + 10100));
  }
  puts("reader_watch: OK");
}
