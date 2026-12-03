import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../box/protocol.dart';
import '../images/card_images.dart';
import '../print/sticker_pdf.dart';
import '../symbols/symbol_catalog.dart';
import 'l10n.dart';
import 'widgets/app_sheet.dart';

/// Wydruk naklejek na karty (PDF A4).
Future<void> showPrintSheet(BuildContext context, List<BoxCard> cards) {
  return showAppSheet<void>(
    context: context,
    title: context.l10n.printStickers,
    icon: Icons.print_rounded,
    scrollable: true,
    builder: (_) => _PrintOptions(cards: cards),
  );
}

class _PrintOptions extends StatefulWidget {
  final List<BoxCard> cards;
  const _PrintOptions({required this.cards});

  @override
  State<_PrintOptions> createState() => _PrintOptionsState();
}

class _PrintOptionsState extends State<_PrintOptions> {
  late final Set<String> _selected = widget.cards.map((c) => c.id).toSet();
  double _sizeMm = 75;
  bool _numbers = true;
  bool _busy = false;

  static const _sizes = <double>[60, 75, 90];

  String _title(BoxCard card) => card.label.isNotEmpty ? card.label : card.text;

  /// 75 mm → "7,5" po polsku, "7.5" po angielsku.
  String _cm(BuildContext context, double mm) {
    final text = (mm / 10).toStringAsFixed(mm % 10 == 0 ? 0 : 1);
    return context.languageCode == 'pl' ? text.replaceAll('.', ',') : text;
  }

  Future<void> _generate() async {
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      final stickers = <Sticker>[];
      for (final card in widget.cards) {
        if (!_selected.contains(card.id)) continue;
        String? photo;
        if (card.hasPhoto) photo = (await CardImages.fileFor(card.imageCrc)).path;
        stickers.add(Sticker(
          label: _title(card),
          number: card.numberLabel,
          filePath: photo,
          assetPath: SymbolCatalog.byKey(card.symbol)?.asset,
        ));
      }
      final bytes = await buildStickerPdf(stickers, sizeMm: _sizeMm, showNumbers: _numbers);
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: l10n.savePdf,
        fileName: 'aacbox_naklejki.pdf',
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        bytes: bytes,
      );
      if (!mounted) return;
      Navigator.pop(context);
      if (saved != null) showToast(context, l10n.pdfSaved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, l10n.errGeneric('$e'), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.printHint, style: TextStyle(color: context.aac.inkSoft, fontWeight: FontWeight.w600)),
        SectionTitle(l10n.stickerSize, padding: const EdgeInsets.fromLTRB(4, 16, 4, 8)),
        Wrap(
          spacing: 8,
          children: [
            for (final size in _sizes)
              ChoiceChip(
                label: Text(l10n.sizeCm(_cm(context, size))),
                selected: _sizeMm == size,
                onSelected: _busy ? null : (_) => setState(() => _sizeMm = size),
              ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.printNumbers),
          value: _numbers,
          onChanged: _busy ? null : (v) => setState(() => _numbers = v),
        ),
        SectionTitle(l10n.cardsToPrint, padding: const EdgeInsets.fromLTRB(4, 8, 4, 4)),
        for (final card in widget.cards)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _selected.contains(card.id),
            title: Text(_title(card).isEmpty ? l10n.untitledCard : _title(card)),
            secondary: card.hasNumber ? Text('#${card.number}') : null,
            onChanged: _busy
                ? null
                : (v) => setState(() {
                      if (v ?? false) {
                        _selected.add(card.id);
                      } else {
                        _selected.remove(card.id);
                      }
                    }),
          ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy || _selected.isEmpty ? null : _generate,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                )
              : const Icon(Icons.picture_as_pdf_rounded),
          label: Text(_busy ? l10n.preparingPdf : l10n.savePdf),
        ),
      ],
    );
  }
}
