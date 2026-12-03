import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../images/card_images.dart';
import '../../symbols/symbol_catalog.dart';

/// Obrazek karty: nowe zdjęcie, zdjęcie z pudełka (kopia w telefonie),
/// symbol z biblioteki albo zastępcza ikona.
class CardPicture extends StatefulWidget {
  final Uint8List? photoBytes;
  final String? imageCrc;
  final String? symbol;
  final int imagesVersion;
  final double iconSize;

  const CardPicture({
    super.key,
    this.photoBytes,
    this.imageCrc,
    this.symbol,
    this.imagesVersion = 0,
    this.iconSize = 40,
  });

  @override
  State<CardPicture> createState() => _CardPictureState();
}

class _CardPictureState extends State<CardPicture> {
  File? _file;
  String? _resolvedFor;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(CardPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageCrc != widget.imageCrc || oldWidget.imagesVersion != widget.imagesVersion) _resolve();
  }

  Future<void> _resolve() async {
    final crc = widget.imageCrc;
    final key = '$crc/${widget.imagesVersion}';
    _resolvedFor = key;
    if (crc == null || crc.isEmpty) {
      if (_file != null && mounted) setState(() => _file = null);
      return;
    }
    final file = await CardImages.fileFor(crc);
    final exists = await file.exists();
    if (!mounted || _resolvedFor != key) return;
    setState(() => _file = exists ? file : null);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.photoBytes;
    if (bytes != null) {
      return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
    }
    final file = _file;
    if (file != null && (widget.imageCrc?.isNotEmpty ?? false)) {
      return Image.file(file, fit: BoxFit.cover, gaplessPlayback: true);
    }
    final symbol = SymbolCatalog.byKey(widget.symbol);
    if (symbol != null) {
      return Padding(
        padding: const EdgeInsets.all(6),
        child: Image.asset(symbol.asset, fit: BoxFit.contain, gaplessPlayback: true),
      );
    }
    return Center(
      child: Icon(Icons.style_rounded, size: widget.iconSize, color: AppColors.sky.withValues(alpha: 0.55)),
    );
  }
}
