// Test szyfrowania na komputerze (potrzebne mbedTLS 3.6):
//   g++ -std=c++17 -I../src -I<mbedtls>/include seal_test.cpp <mbedtls>/library/libmbedcrypto.a -o seal_test && ./seal_test
// Te same dane sprawdza app/test/seal_test.dart, więc obie strony na pewno się rozumieją.
#include <stdio.h>
#include <stdlib.h>

#include "seal.h"

#define CHECK(x)                                              \
  do {                                                        \
    if (!(x)) {                                               \
      printf("BŁĄD %s:%d: %s\n", __FILE__, __LINE__, #x);     \
      exit(1);                                                \
    }                                                         \
  } while (0)

// Przewidywalne „losowe” bajty: 1, 2, 3… żeby wynik był zawsze ten sam.
static uint8_t counter = 0;
static int fakeRng(void*, unsigned char* out, size_t n) {
  for (size_t i = 0; i < n; i++) out[i] = ++counter;
  return 0;
}

int main(int argc, char**) {
  const std::string token = "00112233445566778899aabbccddeeff";
  // Klucz publiczny telefonu dla klucza prywatnego 0x40, 0x41 … 0x5f.
  const std::string phone = "79a631eede1bf9c98f12032cdeadd0e7a079398fc786b88cc846ec89af85a51a";

  seal::Session s;
  std::string own, hex, text;
  CHECK(!s.close("x", hex));  // bez wymiany kluczy nic nie działa
  CHECK(!s.start("abcd", token, own, fakeRng));
  CHECK(s.start(phone, token, own, fakeRng));
  CHECK(own.size() == 64);
  CHECK(s.close("klucz-pudełka-0123456789abcdef0123456789abcdef", hex));
  if (argc > 1) printf("box=%s\nsealed=%s\n", own.c_str(), hex.c_str());
  CHECK(!s.close("drugi raz", hex));  // jedna wymiana = jedna wiadomość

  // Wiadomość pudełka nie udaje wiadomości od telefonu.
  CHECK(!s.open(hex, text));

  // Wiadomość od telefonu policzona osobno w Pythonie (te same klucze, bo „losowe” bajty te same).
  const std::string message =
      "35d080b3f33faf035601577559393a7fa1c42ad3ada3e07a12f17f4a6b2ceda7fce495f34d0fa210acabaaa45248c5ff"
      "dddf6d4db8356a773a800ab5f7de5c9342";
  counter = 0;
  CHECK(s.start(phone, token, own, fakeRng));
  CHECK(s.open(message, text));
  CHECK(text == "hasło do Wi-Fi: zażółć gęślą jaźń 12345");
  CHECK(!s.open(message, text));  // drugi raz ta sama wiadomość nie przejdzie
  std::string changed = message;
  changed[3] = changed[3] == '0' ? '1' : '0';
  counter = 0;
  CHECK(s.start(phone, token, own, fakeRng));
  CHECK(!s.open(changed, text));

  // Sekret zerowy (klucz małego rzędu) ma być odrzucony.
  CHECK(!s.start(std::string(64, '0'), token, own, fakeRng));
  printf("seal: wszystkie testy OK\n");
  return 0;
}
