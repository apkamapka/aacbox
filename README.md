# aacbox

Pudełko z kartami, które mówią. Dziecko kładzie kartę z obrazkiem na pudełku,
a pudełko wypowiada komunikat przypisany do tej karty. Rodzic ustawia karty
w aplikacji na telefonie (Android i iOS) przez Bluetooth.

| Folder | Co to jest |
|---|---|
| `firmware/` | program pudełka: ESP32-S3 + czytnik PN532 + wzmacniacz MAX98357A (PlatformIO) |
| `app/` | aplikacja Flutter na Android i iOS |
| `docs/protocol.md` | protokół Bluetooth między aplikacją a pudełkiem |

## Jak to działa

- Każda karta ma naklejkę NFC (NTAG213/215/216) z zapisanym numerem.
  Pudełko samo nadaje numer pustej karcie przy dodawaniu, więc każdy telefon
  (także bez NFC) może ustawiać karty.
- Komunikat to głos syntezatora z telefonu albo nagranie rodzica.
  Aplikacja zamienia go na dźwięk 16 kHz i wysyła do pamięci pudełka
  (ok. 12 MB, czyli kilkaset krótkich komunikatów).
- Karta mówi raz po położeniu. Jeśli leży dalej, pudełko powtarza komunikat
  co ustawiony czas (domyślnie 15 s, można wyłączyć).
- Obrazki: symbole z godoMyAAC albo zdjęcie z aparatu. Aplikacja drukuje
  z nich naklejki na karty (PDF A4).
- Nowy telefon można dodać tylko przez 2 minuty od włączenia pudełka
  (albo gdy pudełko nie zna jeszcze żadnego telefonu). Obcy telefon
  w pobliżu nie zmieni kart.

## 1. Połączenia

**Czytnik PN532 V3**: przełączniki w tryb SPI: **1 = OFF, 2 = ON**.

| PN532 | ESP32-S3 |
|---|---|
| SCK | GPIO 12 |
| MISO | GPIO 13 |
| MOSI | GPIO 11 |
| SS (NSS) | GPIO 10 |
| VCC | 3V3 |
| GND | GND |
| IRQ, RSTO | niepodłączone |

**Wzmacniacz MAX98357A**

| MAX98357A | ESP32-S3 |
|---|---|
| BCLK | GPIO 5 |
| LRC | GPIO 6 |
| DIN | GPIO 7 |
| SD | GPIO 8 |
| GAIN | niepodłączony (9 dB) |
| VIN | 5V (zob. niżej) |
| GND | GND |

Głośnik podłącz do zacisków + i − wzmacniacza. Jeśli masz kondensator
470–1000 µF, wepnij go między VIN a GND wzmacniacza (minus do GND).
Zmniejsza trzaski i ryzyko resetu płytki przy głośnym dźwięku.

**Pin 5V na klonie płytki (YD-ESP32-S3 / „DevKitC-1 N16R8” z Allegro).**
Bez zmostkowanego pola **IN-OUT** pin 5V nie dostaje napięcia z USB
(zamiast 5 V jest ok. 1,8 V) i wzmacniacz milczy. Zmostkuj to pole cyną.
Po zmostkowaniu **nie podłączaj innego zasilania 5 V razem z kablem USB**,
bo zasilanie z USB wraca wtedy na pin 5V. Jeśli nie chcesz lutować,
podłącz VIN do 3V3: zadziała, tylko ciszej.

Dioda RGB na płytce (GPIO 48) pokazuje stan pudełka. Jeśli nie świeci,
zmostkuj pole **RGB**. Wszystko działa też bez diody.

## 2. Program pudełka

1. Zainstaluj VS Code i rozszerzenie **PlatformIO IDE**.
2. Otwórz folder `firmware/` (File → Open Folder).
3. Podłącz płytkę kablem do gniazda **COM** (nie „USB”).
4. Kliknij strzałkę **Upload** na dolnym pasku. Pierwsze budowanie pobiera
   narzędzia ESP32 (kilka GB), więc trwa kilkanaście minut.
5. **Monitor** (ikona wtyczki) pokazuje, co robi pudełko.

Po włączeniu pudełko gra krótki sygnał. Niski, długi dźwięk i czerwone
mruganie oznaczają, że czytnik NFC nie odpowiada.

| Dioda | Znaczenie |
|---|---|
| niebieska, mruga | można dodać nowy telefon (2 min od włączenia) |
| niebieska, słaba | telefon połączony |
| żółta, mruga | czekam na kartę (dodawanie karty) |
| zielony błysk | karta rozpoznana |
| czerwony błysk | karta nieprzypisana |
| czerwona, mruga | brak czytnika NFC albo pamięci |

## 3. Aplikacja

Wymaga Fluttera 3.35 lub nowszego.

```bash
cd app
flutter pub get
flutter run
```

**Android:** telefon z włączonym debugowaniem USB. Wersja do sklepu:
`flutter build appbundle` z kluczem w `android/key.properties`
(jak w godoMyAAC). Bez klucza wersja release podpisuje się kluczem debug,
co wystarczy do testów.

**iOS:** potrzebny Mac z Xcode. Otwórz `app/ios/Runner.xcworkspace`,
w Signing & Capabilities wybierz swój Team i uruchom na iPhonie
(`flutter run`). App Store i TestFlight wymagają konta Apple Developer.

## 4. Pierwsze uruchomienie

1. Podłącz pudełko do zasilania (dioda mruga na niebiesko).
2. Otwórz aplikację. Znajdzie „AACBox-XXXX”. Stuknij je, a telefon
   zostanie dodany do pudełka.
3. **Dodaj kartę** i połóż pustą naklejkę NFC na czytniku.
   Pudełko zapisze w niej numer (1, 2, 3…).
4. Wybierz obrazek, wpisz podpis i tekst albo nagraj głos.
   Potem **Zapisz w pudełku**.
5. Połóż kartę na pudełku: powie komunikat.
6. Ikona drukarki tworzy PDF z naklejkami na karty.

Zgubiona karta: w ustawieniach karty wybierz **Nowa karta z tym numerem**
i połóż nową naklejkę. Dostanie ten sam numer i ten sam komunikat.

## 5. Gdy coś nie działa

- **Aplikacja nie widzi pudełka.** Sprawdź, czy Bluetooth jest włączony,
  a aplikacja ma zgodę na „Urządzenia w pobliżu” (Android) lub Bluetooth (iOS).
- **„To pudełko nie zna tego telefonu”.** Odłącz zasilanie pudełka,
  podłącz je ponownie i połącz się w ciągu 2 minut.
- **Czytnik nie odpowiada.** Sprawdź przewody SPI. Na części płytek opisy
  przełączników są zamienione, więc spróbuj ustawienia odwrotnego.
- **Cisza.** Sprawdź napięcie na pinie 5V (pole IN-OUT), przewód SD
  i głośność w ustawieniach aplikacji.
- **Karta nie reaguje.** Połóż ją na środku anteny. Metal (akumulator,
  magnes głośnika) trzymaj z dala od czytnika.

## Testy

Parser numeru karty (NDEF) można sprawdzić na komputerze:

```bash
g++ -std=c++17 -I firmware/src firmware/test_host/ndef_test.cpp -o ndef_test && ./ndef_test
```
