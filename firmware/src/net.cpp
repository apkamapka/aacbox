#include "net.h"

#include <ArduinoJson.h>
#include <WiFi.h>
#include <esp_crt_bundle.h>
#include <esp_http_client.h>
#include <esp_wifi.h>

#include <algorithm>
#include <vector>

#include "calls.h"
#include "config.h"
#include "store.h"

namespace net {
namespace {

constexpr const char* NET_PATH = "/net.json";
constexpr size_t REPLY_MAX = 1024;
constexpr uint32_t CONNECT_TIMEOUT_MS = 20000;
constexpr uint32_t CLIENT_IDLE_MS = 20000;  // potem zwalniamy pamięć połączenia
constexpr uint32_t PING_RETRY_MS = 60000;   // serwer nie odpowiadał: sprawdź znowu
constexpr size_t MAX_NETWORKS = 20;

struct Config {
  String ssid;
  String password;
  String url;
  String id;   // 16 znaków hex: identyfikator pudełka na serwerze
  String key;  // 32 znaki hex: znają go tylko pudełko i sparowane telefony
};

enum class Wifi : uint8_t { None, Connecting, Online, Failed };
enum class Server : uint8_t { Unknown, Ok, Error };

struct Network {
  String ssid;
  int rssi;
  bool open;
};

// Wszystko poniżej do `lock` włącznie czytają i zmieniają dwa wątki.
SemaphoreHandle_t lock = nullptr;
Config config;
calls::Machine machine;
calls::Settings reminders;
String callLabel, callBoxName;
bool testPending = false;
String testBoxName;
bool scanWanted = false;
bool wifiChanged = false;    // nowe dane sieci: połącz od nowa
bool serverChanged = false;  // sprawdź serwer jeszcze raz
Wifi wifi = Wifi::None;
Server server = Server::Unknown;
int serverCode = 0;
std::vector<Network> networks;
String comingName;

volatile bool stateFlag = false;
volatile bool scanFlag = false;
volatile bool comingFlag = false;

// Zdarzenia z wątku Wi-Fi.
volatile bool gotIp = false;
volatile bool lostLink = false;
volatile uint8_t lostReason = 0;

TaskHandle_t taskHandle = nullptr;

struct Guard {
  Guard() { xSemaphoreTake(lock, portMAX_DELAY); }
  ~Guard() { xSemaphoreGive(lock); }
};

void wake() {
  if (taskHandle) xTaskNotifyGive(taskHandle);
}

String randomHex(size_t bytes) {
  String s;
  char b[3];
  for (size_t i = 0; i < bytes; i++) {
    snprintf(b, sizeof(b), "%02x", static_cast<unsigned>(esp_random() & 0xFF));
    s += b;
  }
  return s;
}

void load() {
  size_t size = 0;
  uint8_t* data = store::readFile(NET_PATH, size);
  if (!data) return;
  JsonDocument doc;
  if (!deserializeJson(doc, data, size)) {
    config.ssid = doc["ssid"] | "";
    config.password = doc["pass"] | "";
    config.url = doc["url"] | "";
    config.id = doc["id"] | "";
    config.key = doc["key"] | "";
  }
  free(data);
}

bool save(const Config& c) {
  JsonDocument doc;
  doc["ssid"] = c.ssid;
  doc["pass"] = c.password;
  doc["url"] = c.url;
  doc["id"] = c.id;
  doc["key"] = c.key;
  String out;
  serializeJson(doc, out);
  return store::writeFileAtomic(NET_PATH, reinterpret_cast<const uint8_t*>(out.c_str()), out.length());
}

const char* wifiName(Wifi state) {
  switch (state) {
    case Wifi::Connecting: return "wait";
    case Wifi::Online: return "ok";
    case Wifi::Failed: return "fail";
    default: return "none";
  }
}

const char* reasonName(uint8_t reason) {
  switch (reason) {
    case 0:
      return "";
    case WIFI_REASON_NO_AP_FOUND:
    case WIFI_REASON_NO_AP_FOUND_W_COMPATIBLE_SECURITY:
    case WIFI_REASON_NO_AP_FOUND_IN_AUTHMODE_THRESHOLD:
    case WIFI_REASON_NO_AP_FOUND_IN_RSSI_THRESHOLD:
      return "noap";
    case WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT:
    case WIFI_REASON_HANDSHAKE_TIMEOUT:
    case WIFI_REASON_AUTH_FAIL:
    case WIFI_REASON_MIC_FAILURE:
      return "pass";
    default:
      return "other";
  }
}

void onWifiEvent(arduino_event_id_t event, arduino_event_info_t info) {
  if (event == ARDUINO_EVENT_WIFI_STA_GOT_IP) {
    gotIp = true;
    wake();
  } else if (event == ARDUINO_EVENT_WIFI_STA_DISCONNECTED) {
    uint8_t reason = info.wifi_sta_disconnected.reason;
    if (reason == WIFI_REASON_ASSOC_LEAVE) return;  // sami się rozłączyliśmy (zob. leave)
    lostReason = reason;
    lostLink = true;
    wake();
  }
}

// ---------------------------------------------------------------------------
// Wi-Fi (tylko wątek sieciowy)
// ---------------------------------------------------------------------------

bool radioOn = false;
bool linkUp = false;
bool linking = false;
uint32_t linkingSince = 0;
uint32_t nextTry = 0;
uint32_t downSince = 0;
uint8_t failedTries = 0;
bool scanning = false;
uint32_t scanSince = 0;
uint8_t scanTries = 0;

void setWifiState(Wifi state) {
  {
    Guard g;
    if (wifi == state) return;
    wifi = state;
    if (state != Wifi::Online) server = Server::Unknown;
  }
  stateFlag = true;
}

void radio(bool on) {
  if (radioOn == on) return;
  radioOn = on;
  if (on) {
    WiFi.persistent(false);
    WiFi.setAutoReconnect(false);  // próbami rządzi wifiTick
    WiFi.mode(WIFI_STA);
    esp_wifi_set_country_code("PL", true);  // w Europie także kanały 12 i 13
  } else {
    WiFi.mode(WIFI_OFF);
  }
}

// Rozłączenie na własne życzenie; następna próba za chwilę.
void leave() {
  if (radioOn) WiFi.disconnect();
  linkUp = linking = false;
  gotIp = false;
  lostLink = false;
  nextTry = millis() + 500;
}

void linkFailed(uint8_t reason) {
  linking = false;
  linkUp = false;
  if (failedTries < 250) failedTries++;
  uint32_t wait = failedTries < 3 ? 1000 : failedTries < 6 ? 10000 : 60000;
  nextTry = millis() + wait;
  Serial.printf("[net] Wi-Fi: brak połączenia (powód %u), próba %u\n", reason, failedTries);
  // Pierwsza próba czasem nie wychodzi mimo dobrego hasła, więc błąd pokazujemy po drugiej.
  setWifiState(failedTries >= 2 ? Wifi::Failed : Wifi::Connecting);
}

void wifiTick() {
  String ssid, password;
  bool restart;
  {
    Guard g;
    ssid = config.ssid;
    password = config.password;
    restart = wifiChanged;
    wifiChanged = false;
  }
  if (restart) {
    leave();
    failedTries = 0;
    lostReason = 0;
    setWifiState(ssid.length() > 0 ? Wifi::Connecting : Wifi::None);
    stateFlag = true;
  }
  if (gotIp) {
    gotIp = false;
    lostLink = false;
    linking = false;
    linkUp = true;
    downSince = 0;
    failedTries = 0;
    lostReason = 0;
    Serial.printf("[net] Wi-Fi %s, adres %s, sygnał %d dBm\n", ssid.c_str(), WiFi.localIP().toString().c_str(),
                  static_cast<int>(WiFi.RSSI()));
    setWifiState(Wifi::Online);
    Guard g;
    serverChanged = true;
  }
  if (lostLink) {
    lostLink = false;
    if (linkUp || linking) linkFailed(lostReason);
  }
  if (linking && millis() - linkingSince > CONNECT_TIMEOUT_MS) {
    leave();
    linkFailed(lostReason);
  }
  if (linkUp && WiFi.status() != WL_CONNECTED) {
    // Zdarzenie mogło przepaść: po 5 s bez sieci łączymy od nowa.
    if (downSince == 0) downSince = millis() | 1;
    if (millis() - downSince > 5000) {
      leave();
      linkFailed(lostReason);
    }
  } else {
    downSince = 0;
  }
  if (ssid.length() == 0) {
    if (!scanning) radio(false);
    return;
  }
  if (!linkUp && !linking && !scanning && calls::reached(millis(), nextTry)) {
    radio(true);
    linking = true;
    linkingSince = millis();
    WiFi.begin(ssid.c_str(), password.length() > 0 ? password.c_str() : nullptr);
  }
}

void scanTick() {
  if (!scanning) {
    {
      Guard g;
      if (!scanWanted) return;
      scanWanted = false;
    }
    radio(true);
    if (linking) leave();  // w trakcie łączenia skanowanie się nie uda
    scanning = true;
    scanTries = 0;
    scanSince = millis();
    WiFi.scanDelete();
    WiFi.scanNetworks(true);
    return;
  }
  int16_t count = WiFi.scanComplete();
  if (count == WIFI_SCAN_RUNNING && millis() - scanSince < 15000) return;
  if (count < 0 && scanTries < 3) {
    if (millis() - scanSince < 700u * (scanTries + 1)) return;
    scanTries++;
    WiFi.scanNetworks(true);
    return;
  }
  std::vector<Network> found;
  for (int16_t i = 0; i < count; i++) {
    String name = WiFi.SSID(i);
    if (name.length() == 0) continue;  // sieć ukryta
    int rssi = WiFi.RSSI(i);
    bool known = false;
    for (Network& n : found) {
      if (n.ssid != name) continue;
      known = true;
      if (rssi > n.rssi) n.rssi = rssi;
    }
    if (!known) found.push_back({name, rssi, WiFi.encryptionType(i) == WIFI_AUTH_OPEN});
  }
  WiFi.scanDelete();
  std::sort(found.begin(), found.end(), [](const Network& a, const Network& b) { return a.rssi > b.rssi; });
  if (found.size() > MAX_NETWORKS) found.resize(MAX_NETWORKS);
  {
    Guard g;
    networks = found;
  }
  scanning = false;
  scanFlag = true;
}

// ---------------------------------------------------------------------------
// Serwer (tylko wątek sieciowy)
// ---------------------------------------------------------------------------

esp_http_client_handle_t client = nullptr;
String clientUrl;
uint32_t clientUsedAt = 0;
uint32_t pingAt = 0;
char replyBuf[REPLY_MAX + 1];
size_t replyLen = 0;

esp_err_t onHttp(esp_http_client_event_t* event) {
  if (event->event_id == HTTP_EVENT_ON_DATA && event->data_len > 0) {
    size_t n = event->data_len;
    if (n > REPLY_MAX - replyLen) n = REPLY_MAX - replyLen;
    memcpy(replyBuf + replyLen, event->data, n);
    replyLen += n;
  }
  return ESP_OK;
}

void closeClient() {
  if (!client) return;
  esp_http_client_cleanup(client);
  client = nullptr;
}

// Wysyła JSON i czyta odpowiedź. false = brak połączenia z serwerem.
bool post(const String& url, const String& body, JsonDocument& reply, int& status) {
  if (client && clientUrl != url) closeClient();
  for (int attempt = 0; attempt < 2; attempt++) {
    bool reused = client != nullptr;
    if (!client) {
      esp_http_client_config_t cfg = {};
      cfg.url = url.c_str();
      cfg.method = HTTP_METHOD_POST;
      cfg.timeout_ms = 10000;
      cfg.event_handler = onHttp;
      cfg.crt_bundle_attach = esp_crt_bundle_attach;
      cfg.buffer_size = 2048;
      cfg.buffer_size_tx = 1024;
      cfg.keep_alive_enable = true;
      client = esp_http_client_init(&cfg);
      if (!client) return false;
      clientUrl = url;
      esp_http_client_set_header(client, "Content-Type", "application/json");
    }
    replyLen = 0;
    esp_http_client_set_post_field(client, body.c_str(), body.length());
    esp_err_t err = esp_http_client_perform(client);
    clientUsedAt = millis();
    if (err == ESP_OK) {
      status = esp_http_client_get_status_code(client);
      replyBuf[replyLen] = 0;
      return !deserializeJson(reply, replyBuf, replyLen);
    }
    Serial.printf("[net] serwer nie odpowiada: %s\n", esp_err_to_name(err));
    closeClient();
    if (!reused) return false;  // stare połączenie mógł zamknąć serwer: jeszcze raz od nowa
  }
  return false;
}

void setServerState(bool ok, int code) {
  {
    Guard g;
    Server state = ok ? Server::Ok : Server::Error;
    if (server == state && serverCode == code) return;
    server = state;
    serverCode = code;
  }
  stateFlag = true;
}

enum class Job : uint8_t { None, Ping, Test, Push, Poll, End };

void serverTick() {
  if (!linkUp) {
    closeClient();
    return;
  }
  Job job = Job::None;
  String url, callId;
  JsonDocument body;
  {
    Guard g;
    if (config.url.length() == 0) return;
    calls::Action action = machine.next(millis(), reminders);
    if (action == calls::Action::Push) {
      job = Job::Push;
      callId = machine.id();
      body["op"] = "call";
      body["card"] = machine.card();
      body["label"] = callLabel;
      body["name"] = callBoxName;
      body["n"] = machine.pushNumber();
      body["acks"] = machine.acks();
    } else if (action == calls::Action::End) {
      job = Job::End;
      callId = machine.endId();
      body["op"] = "end";
    } else if (testPending) {
      testPending = false;
      job = Job::Test;
      callId = randomHex(8);
      body["op"] = "call";
      body["card"] = "";
      body["label"] = "";
      body["name"] = testBoxName;
      body["n"] = 1;
      body["acks"] = 0;
      body["test"] = 1;
    } else if (serverChanged || (server == Server::Error && action == calls::Action::None &&
                                 millis() - pingAt > PING_RETRY_MS)) {
      serverChanged = false;
      pingAt = millis();
      job = Job::Ping;
      body["op"] = "ping";
    } else if (action == calls::Action::Poll) {
      job = Job::Poll;
      callId = machine.id();
      body["op"] = "state";
    }
    if (job != Job::None) {
      url = config.url;
      body["box"] = config.id;
      body["key"] = config.key;
      if (callId.length() > 0) body["call"] = callId;
    }
  }
  if (job == Job::None) {
    if (client && millis() - clientUsedAt > CLIENT_IDLE_MS) closeClient();
    return;
  }

  String out;
  serializeJson(body, out);
  JsonDocument reply;
  int status = 0;
  bool answered = post(url, out, reply, status);
  bool ok = answered && status == 200 && (reply["ok"] | false);
  setServerState(ok, status);
  if (job == Job::Ping || job == Job::Test) {
    static bool stackReported = false;
    if (ok && !stackReported) {
      stackReported = true;
      Serial.printf("[net] serwer odpowiada, zapas stosu %u B, wolna pamięć %u B\n",
                    static_cast<unsigned>(uxTaskGetStackHighWaterMark(nullptr)), static_cast<unsigned>(ESP.getFreeHeap()));
    }
    return;
  }

  calls::Action action = job == Job::Push ? calls::Action::Push
                         : job == Job::End ? calls::Action::End
                                           : calls::Action::Poll;
  Guard g;
  if (machine.done(action, callId.c_str(), ok, reply["acks"] | 0u, millis())) {
    comingName = reply["by"] | "";
    comingFlag = true;
    Serial.printf("[net] idzie: %s\n", comingName.c_str());
  } else if (ok && job == Job::Push) {
    Serial.printf("[net] powiadomienie wysłane, telefonów: %d\n", reply["sent"] | 0);
  }
}

void task(void*) {
  for (;;) {
    wifiTick();
    scanTick();
    serverTick();
    ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(100));
  }
}

}  // namespace

void begin() {
  lock = xSemaphoreCreateMutex();
  load();
  if (config.id.length() != 16 || config.key.length() != 32) {
    config.id = randomHex(8);
    config.key = randomHex(16);
    save(config);
  }
  wifiChanged = true;
  WiFi.onEvent(onWifiEvent);
  xTaskCreatePinnedToCore(task, "net", 12288, nullptr, 1, &taskHandle, 0);
}

bool setWifi(const String& ssid, const String& password) {
  Config next;
  {
    Guard g;
    next = config;
  }
  next.ssid = ssid;
  next.password = password;
  if (!save(next)) return false;
  {
    Guard g;
    config = next;
    wifiChanged = true;
  }
  wake();
  return true;
}

bool setServer(const String& url) {
  Config next;
  {
    Guard g;
    if (config.url == url) return true;
    next = config;
  }
  next.url = url;
  if (!save(next)) return false;
  {
    Guard g;
    config = next;
    server = Server::Unknown;
    serverChanged = true;
  }
  wake();
  return true;
}

bool resetIdentity() {
  Config next;
  {
    Guard g;
    next = config;
  }
  next.id = randomHex(8);
  next.key = randomHex(16);
  if (!save(next)) return false;
  Guard g;
  config = next;
  machine.clear();
  return true;
}

void setReminders(uint16_t remindS, uint16_t snoozeS) {
  Guard g;
  reminders.remindMs = remindS * 1000u;
  reminders.snoozeMs = snoozeS * 1000u;
}

void startScan() {
  {
    Guard g;
    scanWanted = true;
  }
  wake();
}

String infoJson(const String& sealedKey) {
  JsonDocument doc;
  {
    Guard g;
    doc["ssid"] = config.ssid;
    doc["st"] = wifiName(wifi);
    doc["why"] = wifi == Wifi::Failed ? reasonName(lostReason) : "";
    doc["url"] = config.url;
    doc["srv"] = server == Server::Ok ? "ok" : server == Server::Error ? "fail" : "";
    doc["code"] = serverCode;
    doc["id"] = config.id;
  }
  if (sealedKey.length() > 0) doc["key"] = sealedKey;
  String out;
  serializeJson(doc, out);
  return out;
}

String scanJson() {
  JsonDocument doc;
  JsonArray list = doc.to<JsonArray>();
  {
    Guard g;
    for (const Network& n : networks) {
      JsonObject o = list.add<JsonObject>();
      o["s"] = n.ssid;
      o["r"] = n.rssi;
      o["o"] = n.open ? 1 : 0;
    }
  }
  String out;
  serializeJson(doc, out);
  return out;
}

String key() {
  Guard g;
  return config.key;
}

void cardPlaced(const String& card, const String& label, const String& boxName) {
  {
    Guard g;
    callLabel = label;
    callBoxName = boxName;
    machine.placed(card.c_str(), randomHex(8).c_str(), millis());
  }
  wake();
}

void cardRemoved() {
  Guard g;
  machine.removed(millis());
}

void sendTest(const String& boxName) {
  {
    Guard g;
    testPending = true;
    testBoxName = boxName;
  }
  wake();
}

bool waiting() {
  Guard g;
  return machine.waiting();
}

bool coming() {
  Guard g;
  return machine.acked() && machine.lying();
}

bool takeStateChange() {
  if (!stateFlag) return false;
  stateFlag = false;
  return true;
}

bool takeScanDone() {
  if (!scanFlag) return false;
  scanFlag = false;
  return true;
}

bool takeComing(String& who) {
  if (!comingFlag) return false;
  comingFlag = false;
  Guard g;
  who = comingName;
  return true;
}

}  // namespace net
