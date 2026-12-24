import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Hasło Wi-Fi i klucz powiadomień przechodzą przez Bluetooth zaszyfrowane.
/// Opis i druga strona: firmware/src/seal.h.
///
/// Jedna wymiana kluczy = najwyżej jedna wiadomość w każdą stronę.
class SealSession {
  SealSession({Uint8List? privateKey}) : _private = privateKey ?? _randomKey();

  static const _tagBytes = 16;

  final Uint8List _private;
  late final Uint8List _public = X25519.publicKey(_private);
  List<int>? _root;

  /// Klucz publiczny telefonu do wysłania w komendzie `key`.
  String get publicHex => hexEncode(_public);

  /// Odpowiedź pudełka z jego kluczem publicznym. [token] – token parowania.
  void complete(String boxPublicHex, String token) {
    final box = hexDecode(boxPublicHex);
    if (box.length != 32) throw const FormatException('Zły klucz pudełka');
    final secret = X25519.sharedSecret(_private, box);
    _root = _hmac(utf8.encode(token), [...ascii.encode('aacbox-1'), ..._public, ...box, ...secret]);
  }

  /// Tekst dla pudełka: hex(szyfr + podpis).
  String seal(String text) {
    final data = _crypt(_key('phone enc'), utf8.encode(text));
    return hexEncode([...data, ..._hmac(_key('phone mac'), data).take(_tagBytes)]);
  }

  /// Odczytuje tekst od pudełka; [FormatException], gdy ktoś go zmienił.
  String open(String hex) {
    final bytes = hexDecode(hex);
    if (bytes.length < _tagBytes) throw const FormatException('Za krótka wiadomość');
    final data = Uint8List.sublistView(bytes, 0, bytes.length - _tagBytes);
    final expected = _hmac(_key('box mac'), data);
    var diff = 0;
    for (var i = 0; i < _tagBytes; i++) {
      diff |= expected[i] ^ bytes[data.length + i];
    }
    if (diff != 0) throw const FormatException('Zły podpis wiadomości');
    return utf8.decode(_crypt(_key('box enc'), data));
  }

  List<int> _key(String name) {
    final root = _root;
    if (root == null) throw StateError('Najpierw complete()');
    return _hmac(root, ascii.encode(name));
  }

  static List<int> _hmac(List<int> key, List<int> data) => Hmac(sha256, key).convert(data).bytes;

  static Uint8List _crypt(List<int> key, List<int> data) {
    final out = Uint8List.fromList(data);
    final counter = ByteData(4);
    for (var offset = 0; offset < out.length; offset += 32) {
      counter.setUint32(0, offset ~/ 32, Endian.little);
      final stream = _hmac(key, counter.buffer.asUint8List());
      for (var i = 0; i < 32 && offset + i < out.length; i++) {
        out[offset + i] ^= stream[i];
      }
    }
    return out;
  }

  static Uint8List _randomKey() {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  }
}

String hexEncode(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List hexDecode(String hex) {
  if (hex.length.isOdd) throw const FormatException('Zły zapis hex');
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// Wymiana kluczy X25519 (RFC 7748).
class X25519 {
  X25519._();

  static final BigInt _p = (BigInt.one << 255) - BigInt.from(19);
  static final BigInt _a24 = BigInt.from(121665);

  static Uint8List publicKey(Uint8List privateKey) => _multiply(privateKey, Uint8List(32)..[0] = 9);

  static Uint8List sharedSecret(Uint8List privateKey, Uint8List peerPublicKey) {
    final secret = _multiply(privateKey, peerPublicKey);
    if (secret.every((b) => b == 0)) throw const FormatException('Zły klucz drugiej strony');
    return secret;
  }

  static Uint8List _multiply(Uint8List scalar, Uint8List point) {
    final k = Uint8List.fromList(scalar);
    k[0] &= 248;
    k[31] = (k[31] & 127) | 64;
    final u = Uint8List.fromList(point)..[31] &= 127;
    final x1 = _toInt(u) % _p;
    var x2 = BigInt.one, z2 = BigInt.zero, x3 = x1, z3 = BigInt.one;
    var swap = 0;
    for (var t = 254; t >= 0; t--) {
      final bit = (k[t >> 3] >> (t & 7)) & 1;
      if (swap != bit) {
        (x2, x3) = (x3, x2);
        (z2, z3) = (z3, z2);
      }
      swap = bit;
      final a = x2 + z2, b = x2 - z2, c = x3 + z3, d = x3 - z3;
      final aa = a * a % _p, bb = b * b % _p;
      final e = aa - bb;
      final da = d * a % _p, cb = c * b % _p;
      final sum = da + cb, diff = da - cb;
      x3 = sum * sum % _p;
      z3 = x1 * (diff * diff % _p) % _p;
      x2 = aa * bb % _p;
      z2 = e * (aa + _a24 * e) % _p;
    }
    if (swap == 1) {
      (x2, x3) = (x3, x2);
      (z2, z3) = (z3, z2);
    }
    return _toBytes(x2 * z2.modPow(_p - BigInt.two, _p) % _p);
  }

  static BigInt _toInt(Uint8List littleEndian) {
    var value = BigInt.zero;
    for (var i = littleEndian.length - 1; i >= 0; i--) {
      value = (value << 8) | BigInt.from(littleEndian[i]);
    }
    return value;
  }

  static Uint8List _toBytes(BigInt value) {
    final out = Uint8List(32);
    var rest = value;
    final mask = BigInt.from(255);
    for (var i = 0; i < 32; i++) {
      out[i] = (rest & mask).toInt();
      rest >>= 8;
    }
    return out;
  }
}
