# Protokół aacbox (wersja 1)

Wspólny kontrakt między firmware pudełka (`firmware/`) a aplikacją (`app/`).
Zmiana czegokolwiek tutaj wymaga zmiany po obu stronach.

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
`MTU − 3 − 4`. Aplikacja zaczyna rozmowę dopiero po ustaleniu MTU ≥ 100.

Jedna komenda naraz: aplikacja czeka na odpowiedź końcową
(`ok`, `err` albo zdarzenie opisane przy komendzie), zanim wyśle następną.

## Komendy (CMD)

Każda komenda to obiekt JSON z polem `op`. Odpowiedź końcowa:
`{"ev":"ok","op":"<op>"}` albo `{"ev":"err","op":"<op>","code":"<kod>"}`.

| op | Pola | Odpowiedź | Wymaga parowania |
|---|---|---|---|
| `hello` | `tok` | `{"ev":"hello","pv":1,"fw":"1.0.0","box":"AACBox-1A2B","name":"…","auth":0/1,"pair":0/1,"nfc":0/1}` | nie |
| `pair` | `tok`, `ph` (nazwa telefonu) | ok / err `closed` | nie |
| `get` | `what`: `cfg` albo `img` (+ `id`) | `{"ev":"file","size":N,"crc":"8 hex"}`, pakiety DATA, potem ok | tak |
| `set` | dowolne z: `name`, `vol` (0–100), `rep` (s, 0 = bez powtarzania) | ok | tak |
| `learn` | opcjonalnie `num` (zapisz ten numer na karcie) | ok, a potem zdarzenie `learn` | tak |
| `unlearn` | | ok | tak |
| `card` | `id`, opcjonalnie `label`, `text`, `sym`, `kind` (`tts`/`rec`) | ok | tak |
| `put` | `what`: `audio`/`img`, `id`, `size`, `crc` | ok = gotowe na DATA | tak |
| `end` | | ok / err `gap` (+`at`) / `crc` / `fs` | tak |
| `del` | `id`, opcjonalnie `what`:`img` (sam obrazek) | ok | tak |
| `play` | opcjonalnie `id` (bez `id` = dźwięk testowy) | ok | tak |
| `stop` | | ok | tak |
| `forget` | | ok (zostaje tylko ten telefon) | tak |

Kody błędów: `json`, `op`, `auth`, `args`, `closed`, `nocard`, `noaudio`,
`busy`, `size`, `mem`, `full`, `fs`, `crc`, `gap`.

## Zdarzenia asynchroniczne (EVT)

| Zdarzenie | Kiedy |
|---|---|
| `{"ev":"tap","id":"7","known":1}` | dziecko położyło kartę (tryb zwykły) |
| `{"ev":"learn","id":"7","num":7,"known":0/1,"wrote":0/1}` | karta przyłożona w trybie nauki |
| `{"ev":"learn","err":"timeout"/"write"/"tag"}` | nauka nieudana (30 s bez karty / zapis się nie udał / karta bez pamięci NTAG, a trzeba było zapisać numer) |
| `{"ev":"gap","at":N}` | zgubiony pakiet DATA, wysyłaj dalej od bajtu N |

## Przesyłanie pliku do pudełka

1. `{"op":"put","what":"audio","id":"7","size":32000,"crc":"1a2b3c4d"}` → ok.
2. Pakiety DATA po kolei (`offset` rośnie). Pudełko przyjmuje tylko pakiet
   z oczekiwanym przesunięciem; przy luce wysyła `gap` i czeka na powtórkę.
3. `{"op":"end"}` → pudełko sprawdza rozmiar i CRC-32 (jak zlib), zapisuje
   plik i odpowiada ok. Przy `err gap` aplikacja wysyła resztę od `at`
   i znów `end`.

Limity: dźwięk do 512 000 B, obrazek do 65 536 B.

## Formaty

- **Dźwięk:** surowy PCM, 16 bit ze znakiem, little-endian, mono, 16 000 Hz,
  bez nagłówka (maks. 15 s = 480 000 B). Aplikacja przycina ciszę, normalizuje
  i robi łagodne wejście i wyjście.
- **Obrazek karty:** JPEG 256 × 256.
- **Konfiguracja (`get cfg`):**

```json
{"v":1,"name":"Pudełko","vol":60,"rep":15,"next":9,"free":11500000,
 "cards":[{"id":"7","num":7,"label":"Pić","text":"Chcę pić","sym":"pić",
           "kind":"tts","alen":32000,"acrc":"1a2b3c4d","img":""}]}
```

`img` to CRC obrazka (hex) albo pusty tekst; `acrc` to CRC dźwięku albo pusty
tekst, gdy karta nie ma jeszcze dźwięku. `sym` to nazwa symbolu z biblioteki
aplikacji.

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
- Bez parowania działają tylko `hello` i `pair`.
