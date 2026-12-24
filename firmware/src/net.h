#pragma once
#include <Arduino.h>

// Wi-Fi i serwer powiadomień (supabase/functions/aacbox). Wszystko dzieje się
// we własnym wątku: karty, dźwięk i Bluetooth nigdy nie czekają na internet.
namespace net {

void begin();  // po Bluetooth: losowe klucze wymagają włączonego radia

// ---- ustawienia z aplikacji ----
bool setWifi(const String& ssid, const String& password);  // pusta nazwa = zapomnij sieć
bool setServer(const String& url);
bool resetIdentity();  // nowy identyfikator i klucz: usunięte telefony tracą dostęp
void setReminders(uint16_t remindS, uint16_t snoozeS);
void startScan();

String infoJson(const String& sealedKey);  // stan Wi-Fi i serwera dla aplikacji
String scanJson();                         // sieci w zasięgu, od najsilniejszej
String key();                              // klucz dla telefonu (wysyłać tylko zaszyfrowany)

// ---- wezwania ----
void cardPlaced(const String& card, const String& label, const String& boxName);
void cardRemoved();
void sendTest(const String& boxName);  // próbne powiadomienie na wszystkie telefony
bool waiting();                        // powiadomienie wysłane, nikt jeszcze nie kliknął „Idę”
bool coming();                         // ktoś kliknął „Idę”, karta dalej leży

// ---- zdarzenia dla loop(), każde zwraca true tylko raz ----
bool takeStateChange();
bool takeScanDone();
bool takeComing(String& who);

}  // namespace net
