import 'dart:typed_data';

import 'package:aacbox/box/seal.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('X25519 zgodne z RFC 7748 i z OpenSSL', () {
    // RFC 7748, punkt 5.2.
    expect(
      hexEncode(X25519.sharedSecret(
        hexDecode('a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4'),
        hexDecode('e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c'),
      )),
      'c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552',
    );
    // Klucze publiczne policzone też przez OpenSSL.
    final alice = hexDecode('77076d0a7318a57d3c16c17251b26645df4c2f92ebc0992ac177fba51db92c2a');
    final bob = hexDecode('5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb');
    expect(hexEncode(X25519.publicKey(alice)), 'f8a9535a2d2ff605e8e144d54f4ef5c62313a2055dbb21fddd3fd9c299eb015d');
    expect(hexEncode(X25519.publicKey(bob)), 'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f');
    expect(X25519.sharedSecret(alice, X25519.publicKey(bob)), X25519.sharedSecret(bob, X25519.publicKey(alice)));
    expect(() => X25519.sharedSecret(alice, Uint8List(32)), throwsFormatException);
  });

  // Te same dane co w firmware/test_host/seal_test.cpp.
  const token = '00112233445566778899aabbccddeeff';
  const boxKey = 'fc9fed1c49df34ee7d450ca04708faebc331d8373c25fc7902c5342e99b8044c';
  SealSession phone() => SealSession(privateKey: Uint8List.fromList(List.generate(32, (i) => 0x40 + i)))
    ..complete(boxKey, token);

  test('telefon i pudełko rozumieją się nawzajem', () {
    final session = phone();
    expect(session.publicHex, '79a631eede1bf9c98f12032cdeadd0e7a079398fc786b88cc846ec89af85a51a');
    expect(
      session.open('150349dc83487db8c97f27b9049163e2021a036a7f4f0b774ea85b11cfc7e02c6415b4dfa84dacb28c6ff20bb6d0a961'
          '613824a3c9a489987f5b123793998e'),
      'klucz-pudełka-0123456789abcdef0123456789abcdef',
    );
    expect(
      session.seal('hasło do Wi-Fi: zażółć gęślą jaźń 12345'),
      '35d080b3f33faf035601577559393a7fa1c42ad3ada3e07a12f17f4a6b2ceda7fce495f34d0fa210acabaaa45248c5ff'
      'dddf6d4db8356a773a800ab5f7de5c9342',
    );
  });

  test('zmieniona wiadomość jest odrzucana', () {
    expect(
      () => phone().open('150349dc83487db8c97f27b9049163e2021a036a7f4f0b774ea85b11cfc7e02c6415b4dfa84dacb28c6ff20bb6d0a961'
          '613824a3c9a489987f5b123793998f'),
      throwsFormatException,
    );
    expect(() => phone().open('00'), throwsFormatException);
  });
}
