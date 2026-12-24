#pragma once
// Hasło Wi-Fi i klucz powiadomień przechodzą przez Bluetooth zaszyfrowane.
//
// Telefon i pudełko wymieniają jednorazowe klucze X25519 (komenda "key").
// Ze wspólnego sekretu i tokenu parowania powstają osobne klucze na każdy
// kierunek (HMAC-SHA256). Jedna wymiana = najwyżej jedna wiadomość w każdą stronę.
//   root   = HMAC(token, "aacbox-1" || klucz telefonu || klucz pudełka || sekret)
//   szyfr  = tekst XOR HMAC(HMAC(root, "<kto> enc"), licznik u32)
//   podpis = 16 B HMAC(HMAC(root, "<kto> mac"), szyfr)
// Wiadomość: hex(szyfr || podpis). To samo w app/lib/box/seal.dart.
//
// Tylko mbedTLS i standardowe C++ (testy: firmware/test_host).
#include <mbedtls/ecdh.h>
#include <mbedtls/ecp.h>
#include <mbedtls/md.h>
#include <stdint.h>
#include <string.h>

#include <string>

namespace seal {

constexpr size_t KEY_BYTES = 32;
constexpr size_t TAG_BYTES = 16;
constexpr size_t MAX_TEXT = 200;

inline std::string toHex(const uint8_t* data, size_t n) {
  static const char* digits = "0123456789abcdef";
  std::string out;
  out.reserve(n * 2);
  for (size_t i = 0; i < n; i++) {
    out += digits[data[i] >> 4];
    out += digits[data[i] & 15];
  }
  return out;
}

inline bool fromHex(const std::string& hex, uint8_t* out, size_t cap, size_t& n) {
  if (hex.size() % 2 != 0 || hex.size() / 2 > cap) return false;
  auto value = [](char c) -> int {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
  };
  n = hex.size() / 2;
  for (size_t i = 0; i < n; i++) {
    int hi = value(hex[2 * i]);
    int lo = value(hex[2 * i + 1]);
    if (hi < 0 || lo < 0) return false;
    out[i] = static_cast<uint8_t>(hi << 4 | lo);
  }
  return true;
}

inline bool hmac(const uint8_t* key, size_t keyLen, const uint8_t* data, size_t n, uint8_t out[32]) {
  return mbedtls_md_hmac(mbedtls_md_info_from_type(MBEDTLS_MD_SHA256), key, keyLen, data, n, out) == 0;
}

using Rng = int (*)(void*, unsigned char*, size_t);

class Session {
 public:
  // peerHex: klucz publiczny telefonu. ownHex: klucz publiczny pudełka do odesłania.
  bool start(const std::string& peerHex, const std::string& token, std::string& ownHex, Rng rng) {
    reset();
    uint8_t peer[KEY_BYTES];
    size_t n = 0;
    if (!fromHex(peerHex, peer, sizeof(peer), n) || n != KEY_BYTES) return false;

    mbedtls_ecp_group grp;
    mbedtls_mpi d, z;
    mbedtls_ecp_point own, other;
    mbedtls_ecp_group_init(&grp);
    mbedtls_mpi_init(&d);
    mbedtls_mpi_init(&z);
    mbedtls_ecp_point_init(&own);
    mbedtls_ecp_point_init(&other);
    uint8_t pub[KEY_BYTES];
    uint8_t secret[KEY_BYTES];
    size_t olen = 0;
    bool ok = mbedtls_ecp_group_load(&grp, MBEDTLS_ECP_DP_CURVE25519) == 0 &&
              mbedtls_ecdh_gen_public(&grp, &d, &own, rng, nullptr) == 0 &&
              mbedtls_ecp_point_write_binary(&grp, &own, MBEDTLS_ECP_PF_UNCOMPRESSED, &olen, pub, sizeof(pub)) == 0 &&
              olen == KEY_BYTES && mbedtls_ecp_point_read_binary(&grp, &other, peer, sizeof(peer)) == 0 &&
              mbedtls_ecdh_compute_shared(&grp, &z, &other, &d, rng, nullptr) == 0 &&
              mbedtls_mpi_write_binary_le(&z, secret, sizeof(secret)) == 0;
    mbedtls_ecp_point_free(&other);
    mbedtls_ecp_point_free(&own);
    mbedtls_mpi_free(&z);
    mbedtls_mpi_free(&d);
    mbedtls_ecp_group_free(&grp);
    if (!ok) return false;

    uint8_t msg[8 + 3 * KEY_BYTES];
    memcpy(msg, "aacbox-1", 8);
    memcpy(msg + 8, peer, KEY_BYTES);
    memcpy(msg + 8 + KEY_BYTES, pub, KEY_BYTES);
    memcpy(msg + 8 + 2 * KEY_BYTES, secret, KEY_BYTES);
    uint8_t root[32];
    ok = hmac(reinterpret_cast<const uint8_t*>(token.data()), token.size(), msg, sizeof(msg), root) &&
         label(root, "phone enc", phoneEnc_) && label(root, "phone mac", phoneMac_) && label(root, "box enc", boxEnc_) &&
         label(root, "box mac", boxMac_);
    memset(secret, 0, sizeof(secret));
    memset(msg, 0, sizeof(msg));
    memset(root, 0, sizeof(root));
    if (!ok) return false;
    canOpen_ = canClose_ = true;
    ownHex = toHex(pub, sizeof(pub));
    return true;
  }

  // Wiadomość od telefonu.
  bool open(const std::string& hex, std::string& text) {
    if (!canOpen_) return false;
    canOpen_ = false;
    uint8_t buf[MAX_TEXT + TAG_BYTES];
    size_t n = 0;
    if (!fromHex(hex, buf, sizeof(buf), n) || n < TAG_BYTES) return false;
    n -= TAG_BYTES;
    uint8_t tag[32];
    if (!hmac(phoneMac_, 32, buf, n, tag) || !sameTag(tag, buf + n)) return false;
    if (!crypt(phoneEnc_, buf, n)) return false;
    text.assign(reinterpret_cast<const char*>(buf), n);
    memset(buf, 0, sizeof(buf));
    return true;
  }

  // Wiadomość do telefonu.
  bool close(const std::string& text, std::string& hex) {
    if (!canClose_ || text.size() > MAX_TEXT) return false;
    canClose_ = false;
    uint8_t buf[MAX_TEXT + 32];
    memcpy(buf, text.data(), text.size());
    if (!crypt(boxEnc_, buf, text.size())) return false;
    uint8_t tag[32];
    if (!hmac(boxMac_, 32, buf, text.size(), tag)) return false;
    memcpy(buf + text.size(), tag, TAG_BYTES);
    hex = toHex(buf, text.size() + TAG_BYTES);
    return true;
  }

  void reset() {
    canOpen_ = canClose_ = false;
    memset(phoneEnc_, 0, sizeof(phoneEnc_));
    memset(phoneMac_, 0, sizeof(phoneMac_));
    memset(boxEnc_, 0, sizeof(boxEnc_));
    memset(boxMac_, 0, sizeof(boxMac_));
  }

 private:
  static bool label(const uint8_t root[32], const char* name, uint8_t out[32]) {
    return hmac(root, 32, reinterpret_cast<const uint8_t*>(name), strlen(name), out);
  }

  // Porównanie bez przerywania na pierwszej różnicy.
  static bool sameTag(const uint8_t* a, const uint8_t* b) {
    uint8_t diff = 0;
    for (size_t i = 0; i < TAG_BYTES; i++) diff |= a[i] ^ b[i];
    return diff == 0;
  }

  static bool crypt(const uint8_t key[32], uint8_t* data, size_t n) {
    uint8_t stream[32];
    for (size_t off = 0; off < n; off += 32) {
      uint32_t block = off / 32;
      uint8_t counter[4] = {static_cast<uint8_t>(block), static_cast<uint8_t>(block >> 8),
                            static_cast<uint8_t>(block >> 16), static_cast<uint8_t>(block >> 24)};
      if (!hmac(key, 32, counter, sizeof(counter), stream)) return false;
      for (size_t i = 0; i < 32 && off + i < n; i++) data[off + i] ^= stream[i];
    }
    return true;
  }

  uint8_t phoneEnc_[32] = {0};
  uint8_t phoneMac_[32] = {0};
  uint8_t boxEnc_[32] = {0};
  uint8_t boxMac_[32] = {0};
  bool canOpen_ = false;
  bool canClose_ = false;
};

}  // namespace seal
