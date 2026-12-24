# aacbox

Pudełko z kartami, które mówią. Dziecko kładzie kartę z obrazkiem na pudełku,
a pudełko wypowiada komunikat przypisany do tej karty albo gra piosenkę
czy bajkę. Rodzic ustawia karty w aplikacji na telefonie (Android i iOS)
przez Bluetooth. Wybrane karty mogą też wysłać powiadomienie na telefon.

| Folder | Co to jest |
|---|---|
| `firmware/` | program pudełka: ESP32-S3 + czytnik PN532 + wzmacniacz MAX98357A (PlatformIO) |
| `app/` | aplikacja Flutter na Android i iOS |
| `app/packages/aacbox_native/` | jej wtyczka: odczyt MP3 i innych plików, powiadomienia w otwartej aplikacji |
| `supabase/` | serwer powiadomień: jedna funkcja i trzy tabele |
| `docs/protocol.md` | jak rozmawiają pudełko, aplikacja i serwer |

## Jak to działa

- Każda karta ma naklejkę NFC (NTAG213/215/216) z zapisanym numerem.
  Pudełko samo nadaje numer pustej karcie przy dodawaniu, więc każdy telefon
  (także bez NFC) może ustawiać karty.
- Karta gra głos syntezatora z telefonu, nagranie rodzica albo plik z telefonu
  (MP3, M4A, WAV…). Jeden dźwięk może mieć do 10 minut, a z pliku można wybrać
  fragment. Aplikacja zamienia dźwięk na 16 kHz mono i wysyła do pudełka.
- W pamięci pudełka mieści się razem ok. 25 minut dźwięku. Wysłanie
  4-minutowej piosenki trwa ok. 1,5 minuty.
- Krótki komunikat pudełko powtarza, dopóki karta leży (domyślnie co 15 s,
  można wyłączyć). Dźwięk dłuższy niż 15 s gra raz i milknie po zdjęciu karty.
- Obrazek na kartę to zdjęcie z aparatu, z galerii albo plik (np. PNG).
  Aplikacja drukuje z nich naklejki (PDF A4).
- Karta z włączonym „Powiadom opiekuna” wysyła powiadomienie na telefony
  (punkt 5).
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
| VIN | 3V3 (zob. niżej) |
| GND | GND |

Głośnik podłącz do zacisków + i − wzmacniacza. Jeśli masz kondensator
470–1000 µF, wepnij go między VIN a GND wzmacniacza (minus do GND).
Zmniejsza trzaski i ryzyko resetu płytki przy głośnym dźwięku.

**Skąd zasilać wzmacniacz.** Z 3V3 działa od razu. Z 5 V gra głośniej, ale
na klonie płytki (YD-ESP32-S3 / „DevKitC-1 N16R8” z Allegro) pin 5V bez
zmostkowanego pola **IN-OUT** nie dostaje napięcia z USB: zamiast 5 V jest
ok. 1,8 V i wzmacniacz milczy. Jeśli chcesz 5 V, zmostkuj to pole cyną.
Potem **nie podłączaj innego zasilania 5 V razem z kablem USB**, bo zasilanie
z USB wraca wtedy na pin 5V.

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
| pomarańczowa, mruga | powiadomienie wysłane, czekam na odpowiedź opiekuna |
| zielona, świeci | opiekun kliknął „Idę” |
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

**iOS:** potrzebny Mac z Xcode i iOS 15 lub nowszy. Otwórz
`app/ios/Runner.xcworkspace`, w Signing & Capabilities wybierz swój Team
i uruchom na iPhonie (`flutter run`). Powiadomienia, App Store i TestFlight
wymagają płatnego konta Apple Developer. Z darmowym kontem usuń najpierw
**Push Notifications** z Signing & Capabilities, bo inaczej Xcode nie podpisze
aplikacji; cała reszta będzie działać.

## 4. Pierwsze uruchomienie

1. Podłącz pudełko do zasilania (dioda mruga na niebiesko).
2. Otwórz aplikację. Znajdzie „AACBox-XXXX”. Stuknij je, a telefon
   zostanie dodany do pudełka.
3. **Dodaj kartę** i połóż pustą naklejkę NFC na czytniku.
   Pudełko zapisze w niej numer (1, 2, 3…).
4. Wybierz obrazek, wpisz podpis i tekst, nagraj głos albo wybierz plik.
   Potem **Zapisz w pudełku**. Przy długim dźwięku zostaw telefon blisko
   pudełka i nie zamykaj aplikacji, aż pasek dojdzie do końca.
5. Połóż kartę na pudełku: powie komunikat.
6. Ikona drukarki tworzy PDF z naklejkami na karty.

Zgubiona karta: w ustawieniach karty wybierz **Nowa karta z tym numerem**
i połóż nową naklejkę. Dostanie ten sam numer i ten sam komunikat.

Głośność zmienisz suwakiem nad kartami.

## 5. Powiadomienia na telefon

Karta z włączonym **Powiadom opiekuna** woła telefony, także poza domem.
Pudełko łączy się z internetem przez domowe Wi-Fi, a serwer przekazuje
wiadomość przez Firebase na Androida i iPhone'a. Bez tej konfiguracji działa
cała reszta.

### Firebase (raz)

1. Na [console.firebase.google.com](https://console.firebase.google.com)
   utwórz projekt. Google Analytics nie jest potrzebne.
2. Dodaj aplikację **Android** o nazwie pakietu `pl.akapp.aacbox`.
   Pobrany `google-services.json` zapisz w `app/android/app/`.
3. Dodaj aplikację **Apple** o identyfikatorze `pl.akapp.aacbox`.
   Pobrany `GoogleService-Info.plist` zapisz w `app/ios/Runner/`.
4. Ustawienia projektu → Konta usługi → **Wygeneruj nowy klucz prywatny**.
   Ten plik JSON to klucz serwera. Nie wrzucaj go do repo i nikomu nie wysyłaj.

Pliki z punktów 2 i 3 są w `.gitignore`, ale wgrywanie przez stronę GitHuba
tego nie sprawdza, więc ich tam nie przeciągaj. Reszty kroków, które podpowiada
Firebase (Gradle, Podfile), nie rób: są już w projekcie.

### Serwer (raz)

Serwer to funkcja `aacbox` i tabele `aacbox_…`, więc może stać w istniejącym
projekcie Supabase obok innych rzeczy.

1. SQL Editor: wklej i uruchom `supabase/migrations/20261224150000_aacbox.sql`.
2. Edge Functions → Secrets: dodaj sekret **AACBOX_FIREBASE** i wklej w niego
   całą treść pliku z kluczem serwera.
3. W głównym folderze repo:

   ```bash
   npx supabase login
   npx supabase functions deploy aacbox --remote=TWOJ_PROJEKT
   ```

4. W `app/lib/cloud/cloud_client.dart` wpisz w `cloudUrl` adres
   `https://TWOJ_PROJEKT.supabase.co/functions/v1/aacbox` i zbuduj aplikację
   od nowa. Pudełko dostanie ten adres od aplikacji przy połączeniu.

### iPhone (raz)

1. developer.apple.com → Certificates, Identifiers & Profiles → **Keys** →
   nowy klucz z usługą **Apple Push Notifications service (APNs)**.
   Pobierz plik `.p8`.
2. Firebase → Ustawienia projektu → **Cloud Messaging** →
   **APNs authentication key** → Upload: plik `.p8`, Key ID i Team ID.

### W aplikacji

1. Ustawienia → **Powiadomienia** → wybierz sieć Wi-Fi dla pudełka.
   Pudełko widzi tylko sieci 2,4 GHz.
2. Włącz **Powiadamiaj mnie** i wpisz podpis, np. „Mama”. Zrób to na każdym
   telefonie, który ma dostawać powiadomienia (najpierw trzeba go połączyć
   z pudełkiem jak w punkcie 4).
3. **Wyślij próbę**.
4. Na wybranych kartach włącz **Powiadom opiekuna**.

Stuknięcie powiadomienia otwiera ekran z kartą i dużym **Idę**. Pudełko gra
wtedy trzy wznoszące się tony i świeci na zielono, a inne telefony widzą, kto
idzie. Dopóki nikt nie kliknie, powiadomienie wraca co 2 minuty (czas zmienisz
w ustawieniach). Zdjęcie karty kończy wezwanie.

**To nie jest urządzenie alarmowe.** Powiadomienie może przyjść z opóźnieniem
albo wcale: gdy nie ma internetu, telefon oszczędza baterię albo jest wyciszony.

## 6. Gdy coś nie działa

- **Aplikacja nie widzi pudełka.** Sprawdź, czy Bluetooth jest włączony,
  a aplikacja ma zgodę na „Urządzenia w pobliżu” (Android) lub Bluetooth (iOS).
- **„To pudełko nie zna tego telefonu”.** Odłącz zasilanie pudełka,
  podłącz je ponownie i połącz się w ciągu 2 minut.
- **Czytnik nie odpowiada.** Sprawdź przewody SPI. Na części płytek opisy
  przełączników są zamienione, więc spróbuj ustawienia odwrotnego.
- **Cisza.** Sprawdź, czy VIN wzmacniacza idzie z 3V3 (pin 5V na klonie nie
  działa bez mostka IN-OUT), przewód SD i suwak głośności w aplikacji.
- **„Pudełko ma starszy program”.** Wgraj nowy z `firmware/` (punkt 2).
  Karty i dźwięki zostają w pudełku.
- **Wysyłanie dźwięku się urywa.** Trzymaj telefon blisko pudełka i nie
  przełączaj aplikacji. Po zerwaniu kliknij **Połącz ponownie** i zapisz
  jeszcze raz.
- **Pudełko nie łączy się z Wi-Fi.** Router musi nadawać na 2,4 GHz.
  Sieci z logowaniem przez stronę (hotel, szkoła) nie działają.
- **Powiadomienia nie przychodzą.** W Ustawieniach → Powiadomieniach chmurka
  ma być zielona. Na telefonach Xiaomi, Samsung i podobnych wyłącz dla
  aplikacji oszczędzanie baterii. Co robi pudełko, widać w **Monitorze**
  (wiersze `[net]`), a serwer w Supabase → Edge Functions → Logs.
- **Karta nie reaguje.** Połóż ją na środku anteny. Metal (akumulator,
  magnes głośnika) trzymaj z dala od czytnika.

## Testy

Najważniejsze części pudełka można sprawdzić na komputerze, bez płytki:

```bash
for t in ndef adpcm calls upload; do
  g++ -std=c++17 -O2 -I firmware/src firmware/test_host/${t}_test.cpp -o /tmp/${t}_test && /tmp/${t}_test
done
```

`seal_test.cpp` (szyfrowanie hasła Wi-Fi) potrzebuje biblioteki mbedTLS,
polecenie jest na początku pliku. Aplikacja: `flutter test` w folderze `app`.
Serwer: `deno test --allow-all supabase/functions/tests`.
