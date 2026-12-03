import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/app_colors.dart';

/// Jedna naklejka: obrazek, podpis i (opcjonalnie) numer karty.
class Sticker {
  final String label;
  final String number;
  final String? assetPath; // symbol z biblioteki
  final String? filePath; // zdjęcie

  const Sticker({required this.label, required this.number, this.assetPath, this.filePath});
}

// A4 przy 150 dpi (jak wydruk tablicy w godoMyAAC).
const int _pageW = 1240;
const int _pageH = 1754;
const double _pxPerMm = _pageW / 210.0;
const double _marginMm = 8;
const double _gapMm = 4;

/// PDF A4 z naklejkami [sizeMm] × [sizeMm] do wycięcia i naklejenia na karty.
/// Strony rysuje Flutter (polskie litery i obrazki jak w aplikacji).
Future<Uint8List> buildStickerPdf(List<Sticker> stickers, {required double sizeMm, required bool showNumbers}) async {
  final size = sizeMm * _pxPerMm;
  final gap = _gapMm * _pxPerMm;
  final margin = _marginMm * _pxPerMm;
  final cols = ((_pageW - 2 * margin + gap) / (size + gap)).floor().clamp(1, 10);
  final rows = ((_pageH - 2 * margin + gap) / (size + gap)).floor().clamp(1, 20);
  final perPage = cols * rows;
  // Siatka na środku strony.
  final left = (_pageW - (cols * size + (cols - 1) * gap)) / 2;
  final top = (_pageH - (rows * size + (rows - 1) * gap)) / 2;
  final pixelWidth = (size * 0.8).round().clamp(64, 1024);

  final pages = <Uint8List>[];
  for (var start = 0; start < stickers.length; start += perPage) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, _pageW.toDouble(), _pageH.toDouble()));
    canvas.drawRect(Rect.fromLTWH(0, 0, _pageW.toDouble(), _pageH.toDouble()), Paint()..color = Colors.white);
    for (var i = start; i < stickers.length && i < start + perPage; i++) {
      final slot = i - start;
      final rect = Rect.fromLTWH(left + (slot % cols) * (size + gap), top + (slot ~/ cols) * (size + gap), size, size);
      final sticker = stickers[i];
      final image = await _loadImage(sticker, pixelWidth);
      _drawSticker(canvas, rect, sticker, image, showNumbers: showNumbers);
      image?.dispose();
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(_pageW, _pageH);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    if (data == null) throw StateError('PDF: nie udało się narysować strony');
    final rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    pages.add(await _compressPage(rgba));
  }
  return _assemblePdf(pages, _pageW, _pageH);
}

Future<ui.Image?> _loadImage(Sticker sticker, int targetWidth) async {
  try {
    Uint8List? bytes;
    final file = sticker.filePath;
    final asset = sticker.assetPath;
    if (file != null && await File(file).exists()) {
      bytes = await File(file).readAsBytes();
    } else if (asset != null) {
      final data = await rootBundle.load(asset);
      bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    if (bytes == null) return null;
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: targetWidth);
    final frame = await codec.getNextFrame(); // animacja: pierwsza klatka
    codec.dispose();
    return frame.image;
  } catch (_) {
    return null;
  }
}

void _drawSticker(Canvas canvas, Rect r, Sticker sticker, ui.Image? image, {required bool showNumbers}) {
  final radius = Radius.circular(r.width * 0.07);
  final card = RRect.fromRectAndRadius(r, radius);
  canvas.drawRRect(card, Paint()..color = Colors.white);
  // Linia cięcia.
  canvas.drawRRect(
    card,
    Paint()
      ..color = const Color(0xFFB9C8D3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2,
  );

  final pad = r.width * 0.07;
  final hasLabel = sticker.label.trim().isNotEmpty;
  final labelH = hasLabel ? r.height * 0.2 : 0.0;
  final window = Rect.fromLTRB(r.left + pad, r.top + pad, r.right - pad, r.bottom - pad - labelH);

  if (image != null) {
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(window, Radius.circular(r.width * 0.05)));
    paintImage(
      canvas: canvas,
      rect: window,
      image: image,
      fit: sticker.filePath != null ? BoxFit.cover : BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
    canvas.restore();
  }

  if (hasLabel) {
    final labelWidth = r.width - 2 * pad;
    TextPainter layout(double fontSize, int lines) => TextPainter(
          text: TextSpan(
            text: sticker.label,
            style: TextStyle(
              fontFamily: 'Nunito',
              fontSize: fontSize,
              fontWeight: FontWeight.w900,
              color: AppColors.ink,
              height: 1.05,
            ),
          ),
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          maxLines: lines,
          ellipsis: '…',
        )..layout(maxWidth: labelWidth);
    var painter = layout(labelH * 0.55, 1);
    if (painter.didExceedMaxLines) {
      painter.dispose();
      painter = layout(labelH * 0.38, 2);
    }
    painter.paint(
      canvas,
      Offset(r.left + (r.width - painter.width) / 2, window.bottom + pad * 0.4 + (labelH - painter.height) / 2),
    );
    painter.dispose();
  }

  if (showNumbers && sticker.number.isNotEmpty) {
    final painter = TextPainter(
      text: TextSpan(
        text: sticker.number,
        style: TextStyle(
          fontFamily: 'Nunito',
          fontSize: r.width * 0.06,
          fontWeight: FontWeight.w800,
          color: AppColors.inkSoft,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, Offset(r.right - pad * 0.5 - painter.width, r.top + pad * 0.25));
    painter.dispose();
  }
}

/// Kompresja w osobnym wątku. Funkcja najwyższego poziomu: domknięcie widzi
/// tylko [rgba], a nie obiekty płótna (te nie przejdą do innego wątku).
Future<Uint8List> _compressPage(Uint8List rgba) => Isolate.run(() => _deflateRgb(rgba));

/// RGBA → RGB (strona jest nieprzezroczysta) i kompresja zlib (FlateDecode).
Uint8List _deflateRgb(Uint8List rgba) {
  final pixels = rgba.length ~/ 4;
  final rgb = Uint8List(pixels * 3);
  for (var p = 0, i = 0, o = 0; p < pixels; p++, i += 4, o += 3) {
    rgb[o] = rgba[i];
    rgb[o + 1] = rgba[i + 1];
    rgb[o + 2] = rgba[i + 2];
  }
  return Uint8List.fromList(zlib.encode(rgb));
}

/// Minimalny PDF 1.4: każda strona A4 z jednym obrazem na całą stronę.
Uint8List _assemblePdf(List<Uint8List> pages, int pixelWidth, int pixelHeight) {
  final out = BytesBuilder(copy: false);
  void write(String text) => out.add(latin1.encode(text));

  const w = '595.28';
  const h = '841.89';
  final n = pages.length;
  int pageObj(int i) => 3 + i * 3;
  int contentObj(int i) => 4 + i * 3;
  int imageObj(int i) => 5 + i * 3;
  final total = 2 + n * 3;
  final offsets = List<int>.filled(total + 1, 0);

  void begin(int number) {
    offsets[number] = out.length;
    write('$number 0 obj\n');
  }

  write('%PDF-1.4\n');
  out.add(const [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);

  begin(1);
  write('<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
  begin(2);
  final kids = List.generate(n, (i) => '${pageObj(i)} 0 R').join(' ');
  write('<< /Type /Pages /Kids [$kids] /Count $n >>\nendobj\n');

  for (var i = 0; i < n; i++) {
    begin(pageObj(i));
    write('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $w $h] '
        '/Resources << /XObject << /Im0 ${imageObj(i)} 0 R >> >> '
        '/Contents ${contentObj(i)} 0 R >>\nendobj\n');

    const content = 'q $w 0 0 $h 0 0 cm /Im0 Do Q';
    begin(contentObj(i));
    write('<< /Length ${content.length} >>\nstream\n$content\nendstream\nendobj\n');

    begin(imageObj(i));
    write('<< /Type /XObject /Subtype /Image /Width $pixelWidth /Height $pixelHeight '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode '
        '/Length ${pages[i].length} >>\nstream\n');
    out.add(pages[i]);
    write('\nendstream\nendobj\n');
  }

  final xref = out.length;
  write('xref\n0 ${total + 1}\n');
  write('0000000000 65535 f \n');
  for (var k = 1; k <= total; k++) {
    write('${offsets[k].toString().padLeft(10, '0')} 00000 n \n');
  }
  write('trailer\n<< /Size ${total + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return out.takeBytes();
}
