import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Obrazki kart. Oryginał trzyma pudełko (żeby widział je każdy telefon),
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

  /// Zdjęcie z aparatu albo galerii, gotowe dla pudełka.
  static Future<Uint8List?> pick(ImageSource source) async {
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 92,
    );
    if (picked == null) return null;
    return compute(cardJpeg, await picked.readAsBytes());
  }

  /// Obrazek z pliku, np. pobrany symbol PNG.
  static Future<Uint8List?> pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'],
    );
    final path = result?.files.single.path;
    if (path == null) return null;
    return compute(cardJpeg, await File(path).readAsBytes());
  }
}

/// Obrazek karty: kwadrat 256 × 256, JPEG do 60 kB. Zdjęcie wypełnia cały
/// kwadrat, a rysunek z przezroczystym tłem mieści się w nim cały, na bieli.
Uint8List cardJpeg(Uint8List bytes) {
  const size = 256;
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Nie umiem odczytać tego obrazka');
  final upright = img.bakeOrientation(decoded);
  final img.Image square;
  if (_hasTransparency(upright)) {
    square = img.Image(width: size, height: size)..clear(img.ColorRgb8(255, 255, 255));
    const inside = size - 16; // wąski margines
    final scale = inside / (upright.width > upright.height ? upright.width : upright.height);
    img.compositeImage(
      square,
      img.copyResize(
        upright.convert(numChannels: 4),
        width: (upright.width * scale).round().clamp(1, inside),
        height: (upright.height * scale).round().clamp(1, inside),
        interpolation: img.Interpolation.average,
      ),
      center: true,
    );
  } else {
    square = img.copyResizeCropSquare(upright, size: size, interpolation: img.Interpolation.average);
  }
  var quality = 85;
  var out = img.encodeJpg(square, quality: quality);
  while (out.length > 60000 && quality > 40) {
    quality -= 15;
    out = img.encodeJpg(square, quality: quality);
  }
  return out;
}

bool _hasTransparency(img.Image image) {
  if (!image.hasAlpha && !(image.palette?.numChannels == 4)) return false;
  final limit = image.maxChannelValue * 0.9;
  for (final pixel in image) {
    if (pixel.a < limit) return true;
  }
  return false;
}
