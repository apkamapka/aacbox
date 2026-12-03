import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Zdjęcia kart. Oryginał trzyma pudełko (żeby widział je każdy telefon),
/// a telefon ma kopię w pamięci podręcznej pod nazwą = CRC pliku.
class CardImages {
  CardImages._();

  static Directory? _dir;

  static Future<Directory> _directory() async {
    final cached = _dir;
    if (cached != null) return cached;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/card_images');
    if (!await dir.exists()) await dir.create(recursive: true);
    return _dir = dir;
  }

  static Future<File> fileFor(String crc) async => File('${(await _directory()).path}/$crc.jpg');

  static Future<bool> has(String crc) async => crc.isNotEmpty && await (await fileFor(crc)).exists();

  static Future<File> save(String crc, Uint8List bytes) async {
    final file = await fileFor(crc);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Zdjęcie z aparatu albo galerii → kwadrat 256 × 256 JPEG (do 60 kB).
  static Future<Uint8List?> pick(ImageSource source) async {
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 92,
    );
    if (picked == null) return null;
    final bytes = await picked.readAsBytes();
    return compute(_toCardJpeg, bytes);
  }
}

Uint8List _toCardJpeg(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Nie umiem odczytać tego zdjęcia');
  final upright = img.bakeOrientation(decoded);
  final square = img.copyResizeCropSquare(upright, size: 256, interpolation: img.Interpolation.average);
  var quality = 85;
  var out = img.encodeJpg(square, quality: quality);
  while (out.length > 60000 && quality > 40) {
    quality -= 15;
    out = img.encodeJpg(square, quality: quality);
  }
  return out;
}
