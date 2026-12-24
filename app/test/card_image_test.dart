import 'dart:typed_data';

import 'package:aacbox/images/card_images.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

img.Image card(Uint8List source) {
  final jpeg = cardJpeg(source);
  expect(jpeg.length, lessThanOrEqualTo(60000));
  final image = img.decodeJpg(jpeg)!;
  expect([image.width, image.height], [256, 256]);
  return image;
}

void expectColor(img.Image image, int x, int y, List<int> rgb) {
  final p = image.getPixel(x, y);
  for (final (i, v) in [p.r, p.g, p.b].indexed) {
    expect(v, closeTo(rgb[i], 14), reason: '($x, $y) = $p');
  }
}

void main() {
  test('zdjęcie wypełnia kwadrat', () {
    final photo = img.Image(width: 600, height: 300)..clear(img.ColorRgb8(200, 30, 30));
    img.fillRect(photo, x1: 0, y1: 0, x2: 100, y2: 299, color: img.ColorRgb8(0, 0, 255));
    final out = card(img.encodeJpg(photo));
    expectColor(out, 5, 128, [200, 30, 30]); // niebieski brzeg odcięty
    expectColor(out, 250, 250, [200, 30, 30]);
  });

  test('symbol PNG z przezroczystym tłem: cały, na białym tle', () {
    final symbol = img.Image(width: 500, height: 250, numChannels: 4);
    img.fillRect(symbol, x1: 0, y1: 0, x2: 499, y2: 249, color: img.ColorRgba8(20, 160, 60, 255));
    img.fillRect(symbol, x1: 200, y1: 100, x2: 299, y2: 149, color: img.ColorRgba8(0, 0, 0, 0), alphaBlend: false);
    final out = card(img.encodePng(symbol));
    expectColor(out, 128, 10, [255, 255, 255]); // nad rysunkiem biel, nie czerń
    expectColor(out, 128, 128, [255, 255, 255]); // dziura w rysunku
    expectColor(out, 14, 128, [20, 160, 60]); // lewy brzeg rysunku nie jest obcięty
    expectColor(out, 241, 128, [20, 160, 60]);
  });

  test('PNG z paletą i nieprzezroczysty PNG', () {
    final flat = img.Image(width: 300, height: 300, numChannels: 4)..clear(img.ColorRgba8(10, 90, 200, 255));
    expectColor(card(img.encodePng(flat)), 2, 2, [10, 90, 200]);
    final palette = img.quantize(flat, numberOfColors: 4);
    expectColor(card(img.encodePng(palette)), 128, 128, [10, 90, 200]);
  });

  test('to nie jest obrazek', () {
    expect(() => cardJpeg(Uint8List.fromList(List.filled(50, 7))), throwsFormatException);
  });
}
