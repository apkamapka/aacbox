// aacbox — pudełko z kartami NFC, które mówią.
// Dziecko kładzie kartę na czytniku, pudełko odtwarza komunikat przypisany w aplikacji.
// Protokół z aplikacją: docs/protocol.md

#include <Arduino.h>
#include <ArduinoJson.h>
#include <esp_mac.h>

#include "audio.h"
#include "ble_link.h"
#include "config.h"
#include "crc32.h"
#include "led.h"
#include "nfc.h"
#include "store.h"

namespace {

String boxId;  // AACBox-XXXX
bool nfcOk = false;
bool storeOk = false;

// ---- sesja z telefonem ----
bool sessionAuth = false;
String sessionToken;

// ---- odbiór pliku ----
enum class UploadKind : uint8_t { None, Audio, Image };
UploadKind uploadKind = UploadKind::None;
String uploadId;
uint32_t uploadCrc = 0;
uint32_t uploadStartedAt = 0;

// ---- tryb nauki ----
bool learning = false;
int learnNum = 0;  // 0 = nadaj kolejny wolny numer
uint32_t learnUntil = 0;

// ---- karta na czytniku ----
bool present = false;
nfc::Tag presentTag;
String presentId;
uint8_t misses = 0;
uint32_t nextPoll = 0;
bool repeatEnabled = false;
uint32_t repeatAt = 0;

bool timeReached(uint32_t t) { return static_cast<int32_t>(millis() - t) >= 0; }

bool pairingOpen() { return store::phoneCount() == 0 || millis() < PAIR_WINDOW_MS; }

// Przycina tekst UTF-8 do maxBytes bez rozcinania znaku.
String clipUtf8(const String& value, size_t maxBytes) {
  if (value.length() <= maxBytes) return value;
  size_t cut = maxBytes;
  while (cut > 0 && (static_cast<uint8_t>(value[cut]) & 0xC0) == 0x80) cut--;
  return value.substring(0, cut);
}

// ---- odpowiedzi ----
void sendJson(JsonDocument& doc) {
  String out;
  serializeJson(doc, out);
  blelink::sendEvent(out);
}

void sendOk(const char* op) {
  JsonDocument doc;
  doc["ev"] = "ok";
  doc["op"] = op;
  sendJson(doc);
}

void sendErr(const char* op, const char* code) {
  JsonDocument doc;
  doc["ev"] = "err";
  doc["op"] = op;
  doc["code"] = code;
  sendJson(doc);
  Serial.printf("[cmd] %s: błąd %s\n", op, code);
}

// Wysyła plik: nagłówek "file", pakiety DATA, potem ok.
void streamBuffer(const char* op, const uint8_t* data, size_t size) {
  JsonDocument head;
  head["ev"] = "file";
  head["size"] = size;
  head["crc"] = crcHex(crc32Of(data, size));
  sendJson(head);
  size_t chunk = blelink::maxDataChunk();
  for (size_t off = 0; off < size; off += chunk) {
    size_t n = size - off < chunk ? size - off : chunk;
    if (!blelink::sendData(off, data + off, n)) {
      Serial.println("[ble] wysyłanie pliku przerwane");
      return;
    }
  }
  sendOk(op);
}

void freeUpload() {
  blelink::freeUpload();
  uploadKind = UploadKind::None;
  uploadId = "";
}

// ---- komendy ----
void cmdHello(JsonDocument& doc) {
  sessionToken = doc["tok"] | "";
  sessionAuth = store::isPhoneKnown(sessionToken);
  JsonDocument r;
  r["ev"] = "hello";
  r["pv"] = PROTOCOL_VERSION;
  r["fw"] = FW_VERSION;
  r["box"] = boxId;
  r["name"] = store::settings().name;
  r["auth"] = sessionAuth ? 1 : 0;
  r["pair"] = pairingOpen() ? 1 : 0;
  r["nfc"] = nfcOk ? 1 : 0;
  sendJson(r);
}

void cmdPair(JsonDocument& doc) {
  String token = doc["tok"] | "";
  String phone = clipUtf8(doc["ph"] | "", 32);
  if (token.length() != 32) return sendErr("pair", "args");
  if (!store::isPhoneKnown(token)) {
    if (!pairingOpen()) return sendErr("pair", "closed");
    if (!store::addPhone(token, phone)) return sendErr("pair", "fs");
    audio::playTone(audio::Tone::Success);
    Serial.printf("[pair] dodano telefon: %s\n", phone.c_str());
  }
  sessionToken = token;
  sessionAuth = true;
  sendOk("pair");
}

void cmdGet(JsonDocument& doc) {
  const char* what = doc["what"] | "";
  if (!strcmp(what, "cfg")) {
    String cfg = store::configJson();
    streamBuffer("get", reinterpret_cast<const uint8_t*>(cfg.c_str()), cfg.length());
  } else if (!strcmp(what, "img")) {
    String id = doc["id"] | "";
    store::Card* card = store::find(id);
    if (!card || card->imageCrc == 0) return sendErr("get", "nocard");
    size_t size = 0;
    uint8_t* buf = store::readFile(store::imagePath(id), size);
    if (!buf) return sendErr("get", "fs");
    streamBuffer("get", buf, size);
    free(buf);
  } else {
    sendErr("get", "args");
  }
}

void cmdSet(JsonDocument& doc) {
  store::Settings& s = store::settings();
  if (doc["name"].is<const char*>()) s.name = clipUtf8(doc["name"].as<String>(), MAX_NAME_BYTES);
  if (doc["vol"].is<int>()) {
    s.volume = constrain(doc["vol"].as<int>(), 0, 100);
    audio::setVolume(s.volume);
  }
  if (doc["rep"].is<int>()) s.repeatS = constrain(doc["rep"].as<int>(), 0, 3600);
  if (!store::save()) return sendErr("set", "fs");
  sendOk("set");
}

void cmdLearn(JsonDocument& doc) {
  int num = doc["num"] | 0;
  if (num < 0 || num > 9999) return sendErr("learn", "args");
  learning = true;
  learnNum = num;
  learnUntil = millis() + LEARN_TIMEOUT_MS;
  present = false;  // karta leżąca już na czytniku też się liczy
  audio::stop();
  sendOk("learn");
}

void cmdCard(JsonDocument& doc) {
  String id = doc["id"] | "";
  if (!store::validId(id)) return sendErr("card", "args");
  store::Card* card = store::upsert(id);
  if (!card) return sendErr("card", "full");
  if (doc["label"].is<const char*>()) card->label = clipUtf8(doc["label"].as<String>(), MAX_LABEL_BYTES);
  if (doc["text"].is<const char*>()) card->text = clipUtf8(doc["text"].as<String>(), MAX_TEXT_BYTES);
  if (doc["sym"].is<const char*>()) card->sym = clipUtf8(doc["sym"].as<String>(), MAX_SYMBOL_BYTES);
  if (doc["kind"].is<const char*>()) {
    String kind = doc["kind"].as<String>();
    if (kind == "tts" || kind == "rec") card->kind = kind;
  }
  if (!store::save()) return sendErr("card", "fs");
  sendOk("card");
}

void cmdPut(JsonDocument& doc) {
  freeUpload();
  const char* what = doc["what"] | "";
  String id = doc["id"] | "";
  size_t size = doc["size"] | 0;
  store::Card* card = store::find(id);
  if (!card) return sendErr("put", "nocard");
  UploadKind kind;
  size_t limit;
  String path;
  if (!strcmp(what, "audio")) {
    kind = UploadKind::Audio;
    limit = MAX_AUDIO_BYTES;
    path = store::audioPath(id);
  } else if (!strcmp(what, "img")) {
    kind = UploadKind::Image;
    limit = MAX_IMAGE_BYTES;
    path = store::imagePath(id);
  } else {
    return sendErr("put", "args");
  }
  if (size == 0 || size > limit || size % (kind == UploadKind::Audio ? 2 : 1) != 0) return sendErr("put", "size");
  if (!parseCrcHex(doc["crc"] | "", uploadCrc)) return sendErr("put", "args");
  // Plik zapisujemy obok starego, więc potrzebne jest miejsce na całość (z zapasem).
  if (size + 16384 > store::freeBytes()) return sendErr("put", "full");
  if (!blelink::startUpload(size)) return sendErr("put", "mem");
  uploadKind = kind;
  uploadId = id;
  uploadStartedAt = millis();
  sendOk("put");
}

void cmdEnd() {
  if (!blelink::uploadActive() || uploadKind == UploadKind::None) return sendErr("end", "args");
  blelink::setAccepting(false);
  if (blelink::uploadOverflow()) {
    freeUpload();
    return sendErr("end", "size");
  }
  size_t got = blelink::uploadReceived();
  size_t size = blelink::uploadSize();
  if (got < size) {
    // Brakuje końcówki: telefon dośle od "at" i znów wyśle end.
    blelink::setAccepting(true);
    JsonDocument r;
    r["ev"] = "err";
    r["op"] = "end";
    r["code"] = "gap";
    r["at"] = got;
    sendJson(r);
    return;
  }
  const uint8_t* data = blelink::uploadData();
  uint32_t crc = crc32Of(data, size);
  if (crc != uploadCrc) {
    freeUpload();
    return sendErr("end", "crc");
  }
  store::Card* card = store::find(uploadId);
  if (!card) {
    freeUpload();
    return sendErr("end", "nocard");
  }
  bool ok;
  if (uploadKind == UploadKind::Audio) {
    audio::stopAndWait();  // nie podmieniamy pliku w trakcie grania
    ok = store::writeFileAtomic(store::audioPath(uploadId), data, size);
    if (ok) {
      card->audioLen = size;
      card->audioCrc = crc;
    }
  } else {
    ok = store::writeFileAtomic(store::imagePath(uploadId), data, size);
    if (ok) card->imageCrc = crc;
  }
  Serial.printf("[put] %s %s: %u B, %lu ms\n", uploadKind == UploadKind::Audio ? "dźwięk" : "obrazek",
                uploadId.c_str(), static_cast<unsigned>(size), static_cast<unsigned long>(millis() - uploadStartedAt));
  freeUpload();
  if (!ok || !store::save()) return sendErr("end", "fs");
  sendOk("end");
}

void cmdDel(JsonDocument& doc) {
  String id = doc["id"] | "";
  const char* what = doc["what"] | "";
  store::Card* card = store::find(id);
  if (!card) return sendErr("del", "nocard");
  if (!strcmp(what, "img")) {
    store::removeFile(store::imagePath(id));
    card->imageCrc = 0;
    if (!store::save()) return sendErr("del", "fs");
    return sendOk("del");
  }
  audio::stopAndWait();
  if (!store::removeCard(id)) return sendErr("del", "fs");
  sendOk("del");
}

void cmdPlay(JsonDocument& doc) {
  String id = doc["id"] | "";
  if (id.length() == 0) {
    audio::playTone(audio::Tone::Test);
    return sendOk("play");
  }
  store::Card* card = store::find(id);
  if (!card) return sendErr("play", "nocard");
  if (card->audioLen == 0) return sendErr("play", "noaudio");
  audio::playFile(store::audioPath(id));
  sendOk("play");
}

void handleCommand(const String& json) {
  JsonDocument doc;
  if (deserializeJson(doc, json)) return sendErr("", "json");
  const char* op = doc["op"] | "";
  Serial.printf("[cmd] %s\n", op);

  if (!strcmp(op, "hello")) return cmdHello(doc);
  if (!strcmp(op, "pair")) return cmdPair(doc);
  if (!sessionAuth) return sendErr(op, "auth");

  if (!strcmp(op, "get")) return cmdGet(doc);
  if (!strcmp(op, "set")) return cmdSet(doc);
  if (!strcmp(op, "learn")) return cmdLearn(doc);
  if (!strcmp(op, "unlearn")) {
    learning = false;
    return sendOk("unlearn");
  }
  if (!strcmp(op, "card")) return cmdCard(doc);
  if (!strcmp(op, "put")) return cmdPut(doc);
  if (!strcmp(op, "end")) return cmdEnd();
  if (!strcmp(op, "del")) return cmdDel(doc);
  if (!strcmp(op, "play")) return cmdPlay(doc);
  if (!strcmp(op, "stop")) {
    audio::stop();
    return sendOk("stop");
  }
  if (!strcmp(op, "forget")) {
    store::forgetOtherPhones(sessionToken);
    return sendOk("forget");
  }
  sendErr(op, "op");
}

// ---- karty ----
void finishLearn(JsonDocument& result, bool success) {
  learning = false;
  repeatEnabled = false;  // w trybie nauki karta nie mówi
  if (success) {
    audio::playTone(audio::Tone::Success);
    led::flashOk();
  } else {
    audio::playTone(audio::Tone::Error);
    led::flashUnknown();
  }
  sendJson(result);
}

void handleLearn(const nfc::Tag& tag, int num, bool type2) {
  JsonDocument r;
  r["ev"] = "learn";
  store::Settings& s = store::settings();
  String id;
  bool wrote = false;

  if (learnNum > 0) {
    // Zapis konkretnego numeru (zastąpienie zgubionej karty).
    if (!type2) {
      r["err"] = "tag";
      return finishLearn(r, false);
    }
    if (num != learnNum) {
      if (!nfc::writeNumber(learnNum)) {
        r["err"] = "write";
        return finishLearn(r, false);
      }
      wrote = true;
    }
    num = learnNum;
    id = String(num);
  } else if (num > 0) {
    id = String(num);  // karta ma już numer
  } else if (type2) {
    int next = s.nextNumber;
    while (store::find(String(next))) next++;
    if (!nfc::writeNumber(next)) {
      r["err"] = "write";
      return finishLearn(r, false);
    }
    wrote = true;
    num = next;
    id = String(num);
  } else {
    num = 0;
    id = "U" + tag.uidHex();  // np. brelok MIFARE Classic: tylko UID
  }

  if (num >= s.nextNumber) {
    s.nextNumber = num + 1;
    store::save();
  }
  presentId = id;
  r["id"] = id;
  r["num"] = num;
  r["known"] = store::find(id) ? 1 : 0;
  r["wrote"] = wrote ? 1 : 0;
  Serial.printf("[learn] karta %s (zapis: %d)\n", id.c_str(), wrote);
  finishLearn(r, true);
}

void onCardPlaced(const nfc::Tag& tag) {
  int num = -1;
  bool type2 = false;
  nfc::readNumber(num, type2);
  if (learning) return handleLearn(tag, num, type2);

  String id = num > 0 ? String(num) : "U" + tag.uidHex();
  presentId = id;
  store::Card* card = store::find(id);
  bool hasAudio = card && card->audioLen > 0;
  Serial.printf("[nfc] karta %s%s\n", id.c_str(), hasAudio ? "" : " (nieprzypisana)");

  JsonDocument ev;
  ev["ev"] = "tap";
  ev["id"] = id;
  ev["known"] = card ? 1 : 0;
  sendJson(ev);

  if (hasAudio) {
    audio::playFile(store::audioPath(id));
    led::flashOk();
    repeatEnabled = true;
    repeatAt = 0;
  } else {
    audio::playTone(audio::Tone::Unknown);
    led::flashUnknown();
    repeatEnabled = false;
  }
}

// Karta leży dalej: powtórz po ustawionym czasie od końca poprzedniego komunikatu.
void onCardStillThere() {
  uint16_t rep = store::settings().repeatS;
  if (!repeatEnabled || learning || rep == 0) return;
  if (audio::busy()) {
    repeatAt = 0;
    return;
  }
  if (repeatAt == 0) {
    repeatAt = millis() + static_cast<uint32_t>(rep) * 1000;
    if (repeatAt == 0) repeatAt = 1;
    return;
  }
  if (!timeReached(repeatAt)) return;
  repeatAt = 0;
  store::Card* card = store::find(presentId);
  if (card && card->audioLen > 0) audio::playFile(store::audioPath(presentId));
}

void nfcTick() {
  if (!nfcOk || !timeReached(nextPoll)) return;
  nextPoll = millis() + NFC_POLL_MS;

  if (learning && timeReached(learnUntil)) {
    learning = false;
    JsonDocument r;
    r["ev"] = "learn";
    r["err"] = "timeout";
    sendJson(r);
  }

  nfc::Tag tag;
  if (nfc::poll(tag)) {
    if (present && tag.sameAs(presentTag)) {
      misses = 0;
      onCardStillThere();
      return;
    }
    present = true;
    presentTag = tag;
    misses = 0;
    onCardPlaced(tag);
  } else if (present && ++misses >= NFC_MISSES_TO_REMOVE) {
    present = false;
    presentId = "";
    repeatEnabled = false;
  }
}

void updateLed() {
  if (!nfcOk || !storeOk) {
    led::setMode(led::Mode::Error);
  } else if (learning) {
    led::setMode(led::Mode::Learning);
  } else if (blelink::connected()) {
    led::setMode(led::Mode::Connected);
  } else if (pairingOpen()) {
    led::setMode(led::Mode::Pairing);
  } else {
    led::setMode(led::Mode::Idle);
  }
}

}  // namespace

void setup() {
  Serial.begin(115200);
  delay(200);
  Serial.printf("\n[aacbox] firmware %s\n", FW_VERSION);

  led::begin();
  storeOk = store::begin();
  audio::begin();
  audio::setVolume(store::settings().volume);
  nfcOk = nfc::begin();

  uint8_t mac[6] = {0};
  esp_read_mac(mac, ESP_MAC_BT);
  char name[16];
  snprintf(name, sizeof(name), "AACBox-%02X%02X", mac[4], mac[5]);
  boxId = name;
  blelink::begin(boxId);

  audio::playTone(nfcOk && storeOk ? audio::Tone::Success : audio::Tone::Error);
}

void loop() {
  if (blelink::takeConnected()) sessionAuth = false;
  if (blelink::takeDisconnected()) {
    sessionAuth = false;
    sessionToken = "";
    learning = false;
    freeUpload();
  }

  String command;
  while (blelink::nextCommand(command)) handleCommand(command);

  uint32_t gapAt = 0;
  if (blelink::uploadActive() && blelink::takeGap(gapAt)) {
    JsonDocument r;
    r["ev"] = "gap";
    r["at"] = gapAt;
    sendJson(r);
  }
  // Porzucony transfer (np. telefon zgubił zasięg) zwalnia pamięć po 3 minutach.
  if (blelink::uploadActive() && millis() - uploadStartedAt > 180000) freeUpload();

  nfcTick();
  updateLed();
  led::tick();
  delay(2);
}
