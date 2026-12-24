# Protokół aacbox (wersja 2)

Wspólny kontrakt między pudełkiem (`firmware/`), aplikacją (`app/`) i serwerem
powiadomień (`supabase/`). Zmiana czegokolwiek tutaj wymaga zmiany po każdej
stronie, której dotyczy.

Wersję podaje pole `pv` w odpowiedzi na `hello`. Pudełko z programem 1.0 ma
`pv` = 1: przyjmuje tylko surowy PCM do 15 s i nie zna Wi-Fi ani powiadomień.
Aplikacja działa z oboma.

## Bluetooth LE (GATT)

Pudełko ogłasza się jako `AACBox-XXXX` (XXXX = koniec adresu MAC), nazwa jest
w odpowiedzi na skanowanie, UUID usługi w ogłoszeniu.

| Element | UUID | Właściwości | Kierunek |
|---|---|---|---|
| Usługa | `a7c80001-5b1e-4e2c-9f4a-3d6b8e1aacb0` | | |
| CMD | `a7c80002-5b1e-4e2c-9f4a-3d6b8e1aacb0` | Write | telefon → pudełko, komenda JSON (do 512 B, long write) |
| EVT | `a7c80003-5b1e-4e2c-9f4a-3d6b8e1aacb0` | Notify | pudełko → telefon, zdarzenie JSON (jedno na powiadomienie) |
| DATA | `a7c80004-5b1e-4e2c-9f4a-3d6b8e1aacb0` | Write Without Response + Notify | pliki w obie strony |

Pakiet DATA: 4 bajty przesunięcia (little-endian) + dane. Rozmiar danych:
`MTU − 3 − 4`, najwyżej 508. Aplikacja zaczyna rozmowę dopiero po ustaleniu
MTU ≥ 100.

Jedna komenda naraz: aplikacja czeka na odpowiedź końcową
(`ok`, `err` albo zdarzenie opisane przy komendzie), zanim wyśle następną.

## Komendy (CMD)

Każda komenda to obiekt JSON z polem `op`. Odpowiedź końcowa:
`{"ev":"ok","op":"<op>"}` albo `{"ev":"err","op":"<op>","code":"<kod>"}`.
Bez parowania działają tylko `hello` i `pair`.

| op | Pola | Odpowiedź |
|---|---|---|
| `hello` | `tok`, `os` (`a` = Android, `i` = iPhone) | `{"ev":"hello","pv":2,"fw":"1.1.0","box":"AACBox-1A2B","name":"…","auth":0/1,"pair":0/1,"nfc":0/1}` |
| `pair` | `tok`, `ph` (nazwa telefonu) | ok / err `closed` |
| `get` | `what`: `cfg`, `img` (+ `id`), `net`, `scan` | `{"ev":"file","size":N,"crc":"8 hex"}`, pakiety DATA, potem ok |
| `set` | dowolne z: `name`, `vol` (0–100), `rep` (s, 0 = bez powtarzania), `nrep` i `nack` (s, zob. Wezwania) | ok |
| `learn` | opcjonalnie `num` (zapisz ten numer na karcie) | ok, a potem zdarzenie `learn` |
| `unlearn` | | ok |
| `card` | `id`, opcjonalnie `label` (do 80 B), `text` (do 300 B), `kind` (`tts`/`rec`/`file`), `ntf` (0/1) | ok |
| `put` | `what`: `audio`/`img`, `id`, `size`, `crc` | ok = gotowe na DATA |
| `end` | | ok / err `gap` (+`at`) / `crc` / `size` / `format` / `fs` |
| `abort` | | ok (porzuca zaczęty plik) |
| `del` | `id`, opcjonalnie `what`:`img` (sam obrazek) | ok |
| `play` | opcjonalnie `id` (bez `id` = dźwięk testowy, chyba że coś już gra) | ok |
| `stop` | | ok |
| `key` | `pk` (klucz publiczny telefonu, 64 hex) | `{"ev":"key","pk":"64 hex"}` |
| `wifi` | `ssid`, opcjonalnie `pw` (zaszyfrowane); pusty `ssid` = zapomnij sieć | ok, a potem zdarzenia `net` |
| `srv` | `url` serwera powiadomień (tylko `https://`; pusty = brak) | ok |
| `scan` | | ok, a potem zdarzenie `scan` |
| `ntest` | | ok (pudełko wysyła próbne powiadomienie) |
| `forget` | | ok (zostaje tylko ten telefon; pudełko losuje nowy identyfikator i klucz na serwerze) |

Kody błędów: `json`, `op`, `auth`, `args`, `closed`, `nocard`, `noaudio`,
`size`, `mem`, `full`, `fs`, `crc`, `gap`, `format`, `key`.

## Zdarzenia asynchroniczne (EVT)

| Zdarzenie | Kiedy |
|---|---|
| `{"ev":"tap","id":"7","known":1}` | dziecko położyło kartę (tryb zwykły) |
| `{"ev":"learn","id":"7","num":7,"known":0/1,"wrote":0/1}` | karta przyłożona w trybie nauki |
| `{"ev":"learn","err":"timeout"/"write"/"tag"}` | nauka nieudana (30 s bez karty / zapis się nie udał / karta bez pamięci NTAG, a trzeba było zapisać numer) |
| `{"ev":"gap","at":N}` | zgubiony pakiet DATA, wysyłaj dalej od bajtu N |
| `{"ev":"abort","code":"fs"}` | pudełko przerwało odbiór pliku |
| `{"ev":"net"}` | zmienił się stan Wi-Fi albo serwera: przeczytaj `get net` |
| `{"ev":"scan"}` | lista sieci gotowa: przeczytaj `get scan` |
| `{"ev":"coming","by":"Mama"}` | opiekun kliknął „Idę” |

## Przesyłanie pliku do pudełka

1. `{"op":"put","what":"audio","id":"7","size":32000,"crc":"1a2b3c4d"}` → ok.
2. Pakiety DATA po kolei (`offset` rośnie). Pudełko przyjmuje tylko pakiet
   z oczekiwanym przesunięciem; przy luce albo pełnym buforze (256 kB)
   wysyła `gap` i czeka na powtórkę.
3. `{"op":"end"}` → pudełko sprawdza rozmiar i CRC-32 (jak zlib), podmienia
   plik i odpowiada ok. Przy `err gap` aplikacja wysyła resztę od `at`
   i znów `end`.

Nowy plik powstaje obok starego, więc przerwane wysyłanie niczego nie psuje.
Tylko gdy na oba brakuje miejsca, pudełko usuwa stary dźwięk od razu.
Po 30 s ciszy pudełko porzuca zaczęty plik.

Limity: dźwięk do 5 000 000 B (10 minut to 4,83 MB), obrazek do 65 536 B.

## Formaty

- **Dźwięk:** IMA ADPCM, mono, 16 000 Hz, 4 bity na próbkę. Nagłówek 16 B:
  `AAX1`, liczba próbek (u32), rozmiar bloku 512 (u16), zera. Potem bloki po
  512 B: pierwsza próbka (i16), indeks kroku (u8), 0 i 508 B półbajtów
  (młodszy pierwszy), czyli 1017 próbek na blok. Liczby są little-endian.
  Plik bez nagłówka to surowy PCM 16 bit z programu 1.0.
- **Obrazek karty:** JPEG 256 × 256.
- **Konfiguracja (`get cfg`):**

```json
{"v":1,"name":"Pudełko","vol":60,"rep":15,"nrep":120,"nack":300,"next":9,
 "free":11500000,"fw":"1.1.0",
 "cards":[{"id":"7","num":7,"label":"Pić","text":"Chcę pić","kind":"tts",
           "ntf":1,"alen":11297,"ms":1400,"acrc":"1a2b3c4d","img":""}]}
```

  `img` to CRC obrazka (hex) albo pusty tekst; `acrc` to CRC dźwięku albo pusty
  tekst, gdy karta nie ma jeszcze dźwięku; `ms` to długość dźwięku. Przy
  `kind` = `file` pole `text` to nazwa pliku.

- **Wi-Fi i serwer (`get net`):** `{"ssid":"…","st":"none"/"wait"/"ok"/"fail",
  "why":"pass"/"noap"/"other","url":"…","srv":""/"ok"/"fail","code":200,
  "id":"16 hex","key":"…"}`. `id` i `key` to dane pudełka na serwerze.
  `key` jest zaszyfrowany i pojawia się tylko raz po komendzie `key`.
- **Sieci (`get scan`):** `[{"s":"nazwa","r":-60,"o":0}]`; `r` = siła w dBm,
  `o` = 1 dla sieci bez hasła.

## Szyfrowanie hasła Wi-Fi i klucza powiadomień

Bluetooth nie jest tu szyfrowany, więc te dwie rzeczy szyfruje aplikacja
z pudełkiem (`firmware/src/seal.h`, `app/lib/box/seal.dart`):

1. Komenda `key`: obie strony losują jednorazowe klucze X25519 i wymieniają
   publiczne.
2. `root = HMAC-SHA256(token parowania, "aacbox-1" ‖ pk telefonu ‖ pk pudełka ‖ wspólny sekret)`.
3. Klucze na każdy kierunek: `HMAC(root, "phone enc")`, `"phone mac"`,
   `"box enc"`, `"box mac"`.
4. Wiadomość to `hex(dane xor strumień ‖ 16 B podpisu)`: strumień to
   `HMAC(enc, licznik u32)`, podpis to początek `HMAC(mac, zaszyfrowane dane)`.

Jedna wymiana kluczy wystarcza na jedną wiadomość w każdą stronę.

## Karty NFC

Numer karty jest zapisany w naklejce NTAG (213/215/216) jako rekord NDEF Text,
np. `7` (akceptowane też `aacbox:7`). Pudełko samo zapisuje kolejny wolny numer,
gdy w trybie nauki przyłożysz pustą kartę. Numery nie są używane ponownie.
Kartom bez pamięci NTAG (np. brelok MIFARE Classic z zestawu PN532) pudełko
nadaje identyfikator z UID (`U04A1B2C3`); takiej karty nie da się podmienić.

## Parowanie

- Aplikacja przy pierwszym uruchomieniu losuje token (16 bajtów, hex).
- Pudełko pamięta do 8 telefonów. Nowy telefon dodasz tylko przez 2 minuty
  od włączenia zasilania albo gdy pudełko nie zna jeszcze żadnego telefonu.

## Wezwania

Wezwanie zaczyna się, gdy na pudełku ląduje karta z `ntf` = 1, i kończy 15 s po
jej zdjęciu (`firmware/src/calls.h`).

- Powiadomienie idzie od razu, potem co `nrep` sekund (0 = bez przypomnień).
- Pudełko pyta serwer o „Idę” co 4 s, a po 10 minutach co 30 s.
- „Idę” zatrzymuje przypomnienia na `nack` sekund (0 = na dobre) i powtarzanie
  komunikatu. Pudełko gra sygnał i świeci na zielono.
- Bez internetu próbuje dalej co 3–60 s. Gdy karta już zdjęta, po 3 minutach
  rezygnuje.

## Serwer powiadomień

Jeden adres, `POST` z JSON-em. Każde zapytanie ma `box` (16 hex) i `key`
(32 hex); serwer trzyma tylko skrót klucza. Odpowiedź: `{"ok":true,…}` albo
`{"ok":false,"err":"<kod>"}`.

| Kto | op | Pola | Odpowiedź |
|---|---|---|---|
| pudełko | `ping` | | `fcm` (czy serwer ma klucz Firebase) |
| pudełko | `call` | `call` (16 hex), `card`, `label`, `name`, `n` (które powiadomienie), `acks`, `test` (0/1) | `acks`, `by`, `fcm`, `sent` |
| pudełko | `state` | `call` | `acks`, `by` |
| pudełko | `end` | `call` | |
| telefon | `register` | `phone` (16 hex), `token` (Firebase), `lang` (`pl`/`en`), `name` | `phones`, `fcm` |
| telefon | `unregister` | `phone` | |
| telefon | `drop` | | usuwa pudełko z serwera (po `forget`) |
| telefon | `calls` | opcjonalnie `call` | `calls`: trwające wezwania albo to jedno |
| telefon | `ack` | `phone`, `call` | `first`, `by`, `ended` |

`acks` to liczba „Idę” w tym wezwaniu: pudełko porównuje ją ze swoją. Pudełko
poznaje serwer przy pierwszym `register`; wcześniej `call` zwraca `nobox`.
Do jednego pudełka można dopisać 10 telefonów.

Kody błędów: `nobox` (404), `auth` (403), `busy` (429), `args`, `op`, `json`
(400), `size` (413), `server` (500).

Do powiadomienia dołączone są dane: `type` = `call` z polami `box`, `call`,
`card`, `label`, `name`, `test` albo `type` = `ack` („Idę”) z polami `box`,
`call`, `by`. Identyfikator wezwania jest też oznaczeniem
powiadomienia (tag na Androidzie, collapse-id na iPhonie), więc przypomnienie
zastępuje poprzednie. `token` to adres telefonu w Firebase. Google przechodzi
z tokenów na identyfikatory instalacji (FID) i na razie przyjmuje oba w tym
samym polu.
