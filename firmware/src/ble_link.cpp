#include "ble_link.h"

#include <NimBLEDevice.h>
#include <freertos/queue.h>
#include <freertos/semphr.h>

#include "config.h"
#include "upload_ring.h"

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

UploadRing up;  // pamięć: UPLOAD_RING_BYTES w PSRAM
volatile uint32_t uploadLastAt = 0;

struct UploadGuard {
  UploadGuard() { xSemaphoreTake(uploadLock, portMAX_DELAY); }
  ~UploadGuard() { xSemaphoreGive(uploadLock); }
};

class ServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer* s, NimBLEConnInfo& info) override {
    connHandle = info.getConnHandle();
    currentMtu = info.getMTU();
    isConnected = true;
    connectedFlag = true;
    // 15–30 ms na początek; po "hello" wiadomo, co to za telefon (tuneFor).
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

  void onConnParamsUpdate(NimBLEConnInfo& info) override {
    Serial.printf("[ble] odstęp %u.%02u ms\n", info.getConnInterval() * 125 / 100, info.getConnInterval() * 125 % 100);
  }

  void onPhyUpdate(NimBLEConnInfo&, uint8_t txPhy, uint8_t rxPhy) override {
    Serial.printf("[ble] łącze %uM/%uM\n", txPhy, rxPhy);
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
    UploadGuard g;
    up.add(offset, d + 4, n);
    uploadLastAt = millis();
  }
};

}  // namespace

void begin(const String& advertisedName) {
  commands = xQueueCreate(4, sizeof(CommandItem));
  uploadLock = xSemaphoreCreateMutex();
  uint8_t* memory = static_cast<uint8_t*>(ps_malloc(UPLOAD_RING_BYTES));
  up.setMemory(memory, memory ? UPLOAD_RING_BYTES : 0);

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

void tuneFor(char os) {
  uint16_t handle = connHandle;
  if (!isConnected || handle == BLE_HS_CONN_HANDLE_NONE) return;
  server->setDataLen(handle, 251);
  server->updatePhy(handle, BLE_GAP_LE_PHY_2M_MASK, BLE_GAP_LE_PHY_2M_MASK, 0);
  if (os == 'i') {
    server->updateConnParams(handle, 12, 12, 0, 400);  // iPhone: dokładnie 15 ms, inaczej odmawia
  } else if (os == 'a') {
    server->updateConnParams(handle, 6, 12, 0, 400);  // Android: 7,5–15 ms
  }
}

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
  UploadGuard g;
  uploadLastAt = millis();
  return up.start(size);
}

void freeUpload() {
  UploadGuard g;
  up.stop();
}

bool uploadActive() { return up.active(); }

void setAccepting(bool accepting) {
  UploadGuard g;
  up.setAccepting(accepting);
  uploadLastAt = millis();
}

size_t uploadReceived() {
  UploadGuard g;
  return up.received();
}

size_t uploadSize() { return up.size(); }

size_t uploadWaiting() {
  UploadGuard g;
  return up.waiting();
}

// Zabiera wyłącznie loop(), dopisuje wyłącznie wątek Bluetooth.
size_t readUpload(uint8_t* out, size_t max) {
  size_t n = up.peek(out, max);
  UploadGuard g;
  up.drop(n);
  return n;
}

bool uploadOverflow() { return up.overflow(); }

uint32_t uploadIdleMs() {
  uint32_t last = uploadLastAt;  // najpierw odczyt: w trakcie może przyjść nowszy pakiet
  return millis() - last;
}

bool takeGap(uint32_t& at) {
  UploadGuard g;
  at = up.received();
  return up.takeGap();
}

}  // namespace blelink
