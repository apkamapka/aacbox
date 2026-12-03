import 'dart:typed_data';

/// CRC-32 (jak zlib). Pudełko liczy go tak samo (firmware/src/crc32.h).
class Crc32 {
  Crc32._();

  static final Uint32List _table = _buildTable();

  static Uint32List _buildTable() {
    final table = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      table[i] = c;
    }
    return table;
  }

  static int of(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc = _table[(crc ^ byte) & 0xFF] ^ (crc >> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  /// 8 znaków hex, małe litery – tak jak w protokole.
  static String hex(int crc) => crc.toRadixString(16).padLeft(8, '0');

  static String hexOf(List<int> data) => hex(of(data));
}
