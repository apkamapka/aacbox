#include "store.h"

#include <ArduinoJson.h>
#include <LittleFS.h>

#include "config.h"
#include "crc32.h"

namespace store {
namespace {

constexpr const char* CFG_PATH = "/cfg.json";
constexpr const char* AUTH_PATH = "/auth.json";
constexpr const char* UPLOAD_PATH = "/a/upload.tmp";

struct Phone {
  String token;
  String name;
};

Settings current;
std::vector<Card> list;
std::vector<Phone> phones;
File uploadFile;

// Niedokończone zapisy sprzed zaniku zasilania.
void removeTemporaryFiles(const char* dir) {
  std::vector<String> found;
  File d = LittleFS.open(dir);
  if (!d) return;
  for (File f = d.openNextFile(); f; f = d.openNextFile()) {
    String path = f.path();
    if (!f.isDirectory() && path.endsWith(".tmp")) found.push_back(path);
  }
  d.close();
  for (const String& path : found) LittleFS.remove(path);
}

void loadConfig() {
  File f = LittleFS.open(CFG_PATH, "r");
  if (!f) return;
  JsonDocument doc;
  DeserializationError err = deserializeJson(doc, f);
  f.close();
  if (err) {
    Serial.printf("[store] uszkodzony cfg.json: %s\n", err.c_str());
    return;
  }
  current.name = doc["name"] | "";
  current.volume = doc["vol"] | DEFAULT_VOLUME;
  current.repeatS = doc["rep"] | DEFAULT_REPEAT_S;
  current.remindS = doc["nrep"] | DEFAULT_REMIND_S;
  current.snoozeS = doc["nack"] | DEFAULT_SNOOZE_S;
  current.nextNumber = doc["next"] | 1;
  for (JsonObject o : doc["cards"].as<JsonArray>()) {
    Card c;
    c.id = o["id"] | "";
    if (!validId(c.id)) continue;
    c.num = o["num"] | 0;
    c.label = o["label"] | "";
    c.text = o["text"] | "";
    c.kind = o["kind"] | "tts";
    c.notify = (o["ntf"] | 0) == 1;
    c.audioLen = o["alen"] | 0;
    c.audioMs = o["ms"] | c.audioLen / (SAMPLE_RATE * 2 / 1000);  // program 1.0 nie zapisywał długości
    parseCrcHex(o["acrc"] | "", c.audioCrc);
    parseCrcHex(o["img"] | "", c.imageCrc);
    list.push_back(c);
  }
}

void loadPhones() {
  File f = LittleFS.open(AUTH_PATH, "r");
  if (!f) return;
  JsonDocument doc;
  DeserializationError err = deserializeJson(doc, f);
  f.close();
  if (err) return;
  for (JsonObject o : doc.as<JsonArray>()) {
    Phone p;
    p.token = o["t"] | "";
    p.name = o["n"] | "";
    if (p.token.length() == 32) phones.push_back(p);
  }
}

bool savePhones() {
  JsonDocument doc;
  JsonArray arr = doc.to<JsonArray>();
  for (const Phone& p : phones) {
    JsonObject o = arr.add<JsonObject>();
    o["t"] = p.token;
    o["n"] = p.name;
  }
  String out;
  serializeJson(doc, out);
  return writeFileAtomic(AUTH_PATH, reinterpret_cast<const uint8_t*>(out.c_str()), out.length());
}

void fillConfig(JsonDocument& doc, bool forApp) {
  doc["v"] = 1;
  doc["name"] = current.name;
  doc["vol"] = current.volume;
  doc["rep"] = current.repeatS;
  doc["nrep"] = current.remindS;
  doc["nack"] = current.snoozeS;
  doc["next"] = current.nextNumber;
  if (forApp) {
    doc["free"] = freeBytes();
    doc["fw"] = FW_VERSION;
  }
  JsonArray arr = doc["cards"].to<JsonArray>();
  for (const Card& c : list) {
    JsonObject o = arr.add<JsonObject>();
    o["id"] = c.id;
    o["num"] = c.num;
    o["label"] = c.label;
    o["text"] = c.text;
    o["kind"] = c.kind;
    o["ntf"] = c.notify ? 1 : 0;
    o["alen"] = c.audioLen;
    o["ms"] = c.audioMs;
    o["acrc"] = c.audioCrc ? crcHex(c.audioCrc) : String();
    o["img"] = c.imageCrc ? crcHex(c.imageCrc) : String();
  }
}

}  // namespace

bool begin() {
  if (!LittleFS.begin(true)) {
    Serial.println("[store] nie udało się zamontować LittleFS");
    return false;
  }
  if (!LittleFS.exists("/a")) LittleFS.mkdir("/a");
  if (!LittleFS.exists("/i")) LittleFS.mkdir("/i");
  for (const char* dir : {"/", "/a", "/i"}) removeTemporaryFiles(dir);
  loadConfig();
  loadPhones();
  if (current.nextNumber < 1) current.nextNumber = 1;
  for (const Card& c : list) {
    if (c.num >= current.nextNumber) current.nextNumber = c.num + 1;
  }
  Serial.printf("[store] kart: %u, telefonów: %u, wolne: %u kB\n", static_cast<unsigned>(list.size()),
                static_cast<unsigned>(phones.size()), static_cast<unsigned>(freeBytes() / 1024));
  return true;
}

Settings& settings() { return current; }

std::vector<Card>& cards() { return list; }

Card* find(const String& id) {
  for (Card& c : list) {
    if (c.id == id) return &c;
  }
  return nullptr;
}

Card* upsert(const String& id) {
  if (Card* existing = find(id)) return existing;
  if (list.size() >= MAX_CARDS) return nullptr;
  Card c;
  c.id = id;
  c.num = id[0] == 'U' ? 0 : id.toInt();
  list.push_back(c);
  return &list.back();
}

bool removeCard(const String& id) {
  for (size_t i = 0; i < list.size(); i++) {
    if (list[i].id == id) {
      list.erase(list.begin() + i);
      removeFile(audioPath(id));
      removeFile(imagePath(id));
      return save();
    }
  }
  return false;
}

bool save() {
  JsonDocument doc;
  fillConfig(doc, false);
  String out;
  serializeJson(doc, out);
  return writeFileAtomic(CFG_PATH, reinterpret_cast<const uint8_t*>(out.c_str()), out.length());
}

String configJson() {
  JsonDocument doc;
  fillConfig(doc, true);
  String out;
  serializeJson(doc, out);
  return out;
}

bool validId(const String& id) {
  size_t n = id.length();
  if (n == 0) return false;
  if (id[0] == 'U') {
    if (n < 9 || n > 21) return false;
    for (size_t i = 1; i < n; i++) {
      char ch = id[i];
      if (!((ch >= '0' && ch <= '9') || (ch >= 'A' && ch <= 'F'))) return false;
    }
    return true;
  }
  if (n > 4 || id[0] == '0') return false;
  for (size_t i = 0; i < n; i++) {
    if (!isDigit(id[i])) return false;
  }
  return true;
}

String audioPath(const String& id) { return "/a/" + id + ".pcm"; }

String imagePath(const String& id) { return "/i/" + id + ".jpg"; }

bool writeFileAtomic(const String& path, const uint8_t* data, size_t size) {
  String tmp = path + ".tmp";
  File f = LittleFS.open(tmp, "w");
  if (!f) return false;
  size_t written = 0;
  while (written < size) {
    size_t n = size - written > 4096 ? 4096 : size - written;
    size_t w = f.write(data + written, n);
    if (w != n) break;
    written += w;
  }
  f.close();
  if (written != size) {
    LittleFS.remove(tmp);
    return false;
  }
  if (LittleFS.rename(tmp, path)) return true;
  // Gdyby system plików nie nadpisywał przy zmianie nazwy.
  LittleFS.remove(path);
  return LittleFS.rename(tmp, path);
}

bool uploadOpen() {
  uploadAbort();
  uploadFile = LittleFS.open(UPLOAD_PATH, "w");
  return static_cast<bool>(uploadFile);
}

bool uploadWrite(const uint8_t* data, size_t size) { return uploadFile && uploadFile.write(data, size) == size; }

bool uploadCommit(const String& path, size_t expectedSize) {
  if (!uploadFile) return false;
  uploadFile.close();
  uploadFile = File();
  File check = LittleFS.open(UPLOAD_PATH, "r");
  bool complete = check && check.size() == expectedSize;  // brak miejsca wychodzi dopiero przy zamykaniu
  if (check) check.close();
  if (complete) {
    if (LittleFS.rename(UPLOAD_PATH, path)) return true;
    LittleFS.remove(path);
    if (LittleFS.rename(UPLOAD_PATH, path)) return true;
  }
  LittleFS.remove(UPLOAD_PATH);
  return false;
}

void uploadAbort() {
  if (!uploadFile) return;
  uploadFile.close();
  uploadFile = File();
  LittleFS.remove(UPLOAD_PATH);
}

bool removeFile(const String& path) { return LittleFS.exists(path) ? LittleFS.remove(path) : true; }

uint8_t* readFile(const String& path, size_t& size) {
  size = 0;
  File f = LittleFS.open(path, "r");
  if (!f) return nullptr;
  size_t total = f.size();
  uint8_t* buf = static_cast<uint8_t*>(ps_malloc(total > 0 ? total : 1));
  if (!buf) {
    f.close();
    return nullptr;
  }
  size_t got = f.read(buf, total);
  f.close();
  if (got != total) {
    free(buf);
    return nullptr;
  }
  size = total;
  return buf;
}

size_t freeBytes() {
  size_t total = LittleFS.totalBytes();
  size_t used = LittleFS.usedBytes();
  return total > used ? total - used : 0;
}

bool isPhoneKnown(const String& token) {
  if (token.length() != 32) return false;
  for (const Phone& p : phones) {
    if (p.token == token) return true;
  }
  return false;
}

bool addPhone(const String& token, const String& phoneName) {
  if (token.length() != 32) return false;
  if (isPhoneKnown(token)) return true;
  if (phones.size() >= MAX_PHONES) phones.erase(phones.begin());  // najstarszy wypada
  phones.push_back({token, phoneName});
  return savePhones();
}

void forgetOtherPhones(const String& keepToken) {
  std::vector<Phone> kept;
  for (const Phone& p : phones) {
    if (p.token == keepToken) kept.push_back(p);
  }
  phones = kept;
  savePhones();
}

size_t phoneCount() { return phones.size(); }

}  // namespace store
