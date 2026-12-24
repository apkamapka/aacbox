// Test odbioru dużego pliku na komputerze: g++ -std=c++17 -I../src upload_test.cpp && ./a.out
// Udawany telefon działa jak app/lib/box/box_client.dart, a radio gubi pakiety.
#include <stdio.h>
#include <stdlib.h>

#include <deque>
#include <random>
#include <vector>

#include "upload_ring.h"

#define CHECK(x)                                              \
  do {                                                        \
    if (!(x)) {                                               \
      printf("BŁĄD %s:%d: %s\n", __FILE__, __LINE__, #x);     \
      exit(1);                                                \
    }                                                         \
  } while (0)

struct Result {
  size_t sent = 0;
  int rounds = 0;
  std::vector<uint8_t> file;
};

// loss: jaki ułamek pakietów ginie. writeEvery: co ile pakietów loop() zapisuje 4 kB
// (większe = wolniejsza pamięć flash). lag: po ilu pakietach telefon dowiaduje się o luce.
static Result transfer(size_t size, size_t chunk, double loss, int writeEvery, int lag, size_t capacity, uint32_t seed) {
  std::mt19937 random(seed);
  std::uniform_real_distribution<double> dice(0, 1);
  std::vector<uint8_t> source(size), memory(capacity);
  for (size_t i = 0; i < size; i++) source[i] = static_cast<uint8_t>(random());

  UploadRing ring;
  CHECK(!ring.start(size));  // bez pamięci się nie uda
  ring.setMemory(memory.data(), capacity);
  CHECK(ring.start(size));

  Result r;
  uint8_t buf[4096];
  auto write = [&](bool all) {
    if (!all && ring.waiting() < sizeof(buf)) return false;
    size_t n = ring.peek(buf, sizeof(buf));
    ring.drop(n);
    r.file.insert(r.file.end(), buf, buf + n);
    return n > 0;
  };

  std::deque<std::pair<int, size_t>> news;  // (kiedy dotrze, od którego bajtu)
  size_t position = 0;
  int clock = 0;
  while (true) {
    while (position < size) {
      clock++;
      if (!news.empty() && news.front().first <= clock) {
        position = news.back().second;
        news.clear();
        continue;
      }
      size_t n = size - position < chunk ? size - position : chunk;
      if (dice(random) >= loss) ring.add(position, source.data() + position, n);
      position += n;
      r.sent += n;
      if (clock % writeEvery == 0) write(false);
      if (ring.takeGap()) news.push_back({clock + lag, ring.received()});
      CHECK(r.sent < size * 40 + 1000000);  // nie kręcimy się w kółko
    }
    // Komenda "end": albo komplet, albo wskazanie, od czego dosłać.
    r.rounds++;
    CHECK(r.rounds < 200);
    news.clear();
    ring.setAccepting(false);
    if (ring.received() == size) break;
    ring.setAccepting(true);
    position = ring.received();
  }
  while (write(true)) {
  }
  CHECK(r.file == source);
  CHECK(!ring.overflow());
  return r;
}

int main() {
  const size_t song = 1933000;    // 4 minuty
  const size_t story = 4833056;   // 10 minut
  Result clean = transfer(song, 508, 0, 1, 6, 262144, 1);
  CHECK(clean.sent == song && clean.rounds == 1);

  Result lossy = transfer(song, 508, 0.002, 4, 6, 262144, 2);
  printf("upload: gubione 0,2%%: wysłane %.2f razy więcej\n", double(lossy.sent) / song);
  CHECK(lossy.sent < song * 1.1);

  Result slow = transfer(story, 508, 0, 12, 6, 262144, 3);  // zapis wolniejszy od radia
  printf("upload: wolny zapis: wysłane %.2f razy więcej\n", double(slow.sent) / story);
  CHECK(slow.sent < story * 2.5);

  for (uint32_t seed = 10; seed < 40; seed++) {
    double loss = (seed % 5) * 0.01;
    size_t chunk = seed % 3 == 0 ? 175 : seed % 3 == 1 ? 508 : 16;
    transfer(20000 + seed * 977, chunk, loss, 1 + seed % 20, 1 + seed % 15, 16384, seed);
  }

  // Za dużo danych: błąd zamiast pisania poza plik.
  std::vector<uint8_t> memory(1024);
  UploadRing ring;
  ring.setMemory(memory.data(), memory.size());
  uint8_t data[200] = {0};
  CHECK(ring.start(100));
  ring.add(0, data, 200);
  CHECK(ring.overflow() && ring.received() == 0);
  ring.stop();
  ring.add(0, data, 50);
  CHECK(ring.received() == 0);
  printf("upload: wszystkie testy OK\n");
  return 0;
}
