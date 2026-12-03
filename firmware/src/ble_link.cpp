#include "ble_link.h"

#include <NimBLEDevice.h>
#include <freertos/queue.h>
#include <freertos/semphr.h>

#include "config.h"

namespace blelink {
namespace {

constexpr size_t CMD_MAX = 512;
struct CommandItem {
  uint16_t len;
  char data[CMD_MAX + 1];
};

NimBLEServer* server = nullptr;
NimBLECharacteristic* evtChr = nullptr;
NimBLECharacteristic* dataChr = nullptr;
QueueHandle_t commands = nullptr;
SemaphoreHandle_t uploadLock = nullptr;

volatile bool isConnected = false;
volatile bool connectedFlag = false;
volatile bool disconnectedFlag = false;
volatile uint16_t connHandle = BLE_HS_CONN_HANDLE_NONE;
volatile uint16_t currentMtu = 23;

struct Upload {
  uint8_t* buf = nullptr;
  size_t size = 0;
  size_t received = 0;
  bool accepting = false;
  bool gapPending = false;
  bool gapReported = false;
  bool overflow = false;
};
Upload up;

class ServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer* s, NimBLEConnInfo& info) override {
    connHandle = info.getConnHandle();
    currentMtu = info.getMTU();
    isConnected = true;
    connectedFlag = true;
    // 15–30 ms: szybsze przesyłanie nagrań (iOS akceptuje od 15 ms).
    s->updateConnParams(info.getConnHandle(), 12, 24, 0, 400);
    Serial.printf("[ble] połączono: %s\n", info.getAddress().toString().c_str());
  }

  void onDisconnect(NimBLEServer*, NimBLEConnInfo&, int reason) override {
    isConnected = false;
    connHandle = BLE_HS_CONN_HANDLE_NONE;
    currentMtu = 23;
    disconnectedFlag = true;
    Serial.printf("[ble] rozłączono (powód %d)\n", reason);
  }

  void onMTUChange(uint16_t value, NimBLEConnInfo&) override {
    currentMtu = value;
    Serial.printf("[ble] MTU %u\n", value);
  }
};

class CommandCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* chr, NimBLEConnInfo&) override {
    NimBLEAttValue value = chr->getValue();
    if (value.size() == 0 || value.size() > CMD_MAX) return;
    CommandItem item;
    item.len = value.size();
    memcpy(item.data, value.data(), value.size());
    item.data[value.size()] = 0;
    if (xQueueSend(commands, &item, 0) != pdTRUE) {
      Serial.println("[ble] kolejka komend pełna");
    }
  }
};

class DataCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* chr, NimBLEConnInfo&) override {
    NimBLEAttValue value = chr->getValue();
    if (value.size() < 4) return;
    const uint8_t* d = value.data();
    uint32_t offset = d[0] | (d[1] << 8) | (d[2] << 16) | (static_cast<uint32_t>(d[3]) << 24);
    size_t n = value.size() - 4;
    xSemaphoreTake(uploadLock, portMAX_DELAY);
    if (up.buf && up.accepting) {
      if (offset != up.received) {
        // Przyjmujemy tylko kolejny oczekiwany kawałek; o luce mówimy raz.
        if (!up.gapReported) {
          up.gapPending = true;
          up.gapReported = true;
        }
      } else if (up.received + n > up.size) {
        up.overflow = true;
      } else {
        memcpy(up.buf + up.received, d + 4, n);
        up.received += n;
        up.gapReported = false;
      }
    }
    xSemaphoreGive(uploadLock);
  }
};

}  // namespace

void begin(const String& advertisedName) {
  commands = xQueueCreate(4, sizeof(CommandItem));
  uploadLock = xSemaphoreCreateMutex();

  NimBLEDevice::init(advertisedName.c_str());
  NimBLEDevice::setMTU(517);
  NimBLEDevice::setPowerLevel(ESP_PWR_LVL_P9);

  server = NimBLEDevice::createServer();
  server->setCallbacks(new ServerCallbacks());
  server->advertiseOnDisconnect(true);

  NimBLEService* service = server->createService(BLE_SERVICE_UUID);
  NimBLECharacteristic* cmdChr = service->createCharacteristic(BLE_CMD_UUID, NIMBLE_PROPERTY::WRITE, CMD_MAX);
  cmdChr->setCallbacks(new CommandCallbacks());
  evtChr = service->createCharacteristic(BLE_EVT_UUID, NIMBLE_PROPERTY::NOTIFY);
  dataChr = service->createCharacteristic(BLE_DATA_UUID, NIMBLE_PROPERTY::WRITE_NR | NIMBLE_PROPERTY::NOTIFY, 512);
  dataChr->setCallbacks(new DataCallbacks());

  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  adv->enableScanResponse(true);  // nazwa w odpowiedzi na skan, UUID w ogłoszeniu
  adv->setName(advertisedName.c_str());
  adv->addServiceUUID(BLE_SERVICE_UUID);
  adv->start();
  Serial.printf("[ble] ogłaszam się jako %s\n", advertisedName.c_str());
}

bool connected() { return isConnected; }

uint16_t mtu() { return currentMtu; }

bool takeConnected() {
  if (!connectedFlag) return false;
  connectedFlag = false;
  return true;
}

bool takeDisconnected() {
  if (!disconnectedFlag) return false;
  disconnectedFlag = false;
  return true;
}

bool nextCommand(String& json) {
  CommandItem item;
  if (!commands || xQueueReceive(commands, &item, 0) != pdTRUE) return false;
  json = String(item.data);
  return true;
}

bool sendEvent(const String& json) {
  if (!isConnected || !evtChr) return false;
  if (json.length() + 3 > currentMtu) {
    Serial.printf("[ble] zdarzenie dłuższe niż MTU (%u > %u)\n", json.length(), currentMtu - 3);
  }
  for (int attempt = 0; attempt < 50; attempt++) {
    if (evtChr->notify(reinterpret_cast<const uint8_t*>(json.c_str()), json.length(), connHandle)) return true;
    if (!isConnected) return false;
    delay(5);
  }
  return false;
}

size_t maxDataChunk() {
  int chunk = static_cast<int>(currentMtu) - 3 - 4;
  if (chunk < 16) chunk = 16;
  if (chunk > 508) chunk = 508;
  return chunk;
}

bool sendData(uint32_t offset, const uint8_t* data, size_t len) {
  if (!isConnected || !dataChr || len > 508) return false;
  uint8_t packet[512];
  packet[0] = offset & 0xFF;
  packet[1] = (offset >> 8) & 0xFF;
  packet[2] = (offset >> 16) & 0xFF;
  packet[3] = (offset >> 24) & 0xFF;
  memcpy(packet + 4, data, len);
  // Bufory Bluetooth bywają pełne: czekamy chwilę i próbujemy ponownie.
  for (int attempt = 0; attempt < 400; attempt++) {
    if (dataChr->notify(packet, len + 4, connHandle)) return true;
    if (!isConnected) return false;
    delay(3);
  }
  return false;
}

bool startUpload(size_t size) {
  freeUpload();
  uint8_t* buf = static_cast<uint8_t*>(ps_malloc(size > 0 ? size : 1));
  if (!buf) return false;
  xSemaphoreTake(uploadLock, portMAX_DELAY);
  up = Upload();
  up.buf = buf;
  up.size = size;
  up.accepting = true;
  xSemaphoreGive(uploadLock);
  return true;
}

void freeUpload() {
  if (!uploadLock) return;
  xSemaphoreTake(uploadLock, portMAX_DELAY);
  uint8_t* buf = up.buf;
  up = Upload();
  xSemaphoreGive(uploadLock);
  if (buf) free(buf);
}

bool uploadActive() { return up.buf != nullptr; }

void setAccepting(bool accepting) {
  xSemaphoreTake(uploadLock, portMAX_DELAY);
  up.accepting = accepting && up.buf;
  if (accepting) up.gapReported = false;
  xSemaphoreGive(uploadLock);
}

size_t uploadReceived() {
  xSemaphoreTake(uploadLock, portMAX_DELAY);
  size_t r = up.received;
  xSemaphoreGive(uploadLock);
  return r;
}

size_t uploadSize() { return up.size; }

bool uploadOverflow() { return up.overflow; }

bool takeGap(uint32_t& at) {
  xSemaphoreTake(uploadLock, portMAX_DELAY);
  bool pending = up.gapPending;
  up.gapPending = false;
  at = up.received;
  xSemaphoreGive(uploadLock);
  return pending;
}

const uint8_t* uploadData() { return up.buf; }

}  // namespace blelink
