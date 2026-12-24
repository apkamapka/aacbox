import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../box/box_controller.dart';
import '../box/protocol.dart';
import '../core/theme/app_colors.dart';
import 'card_editor_screen.dart';
import 'l10n.dart';
import 'learn_sheet.dart';
import 'print_sheet.dart';
import 'settings_screen.dart';
import 'widgets/card_picture.dart';
import 'widgets/volume_slider.dart';

/// Lista kart w pudełku. Przyłożenie karty do pudełka podświetla ją tutaj.
class CardsScreen extends ConsumerStatefulWidget {
  const CardsScreen({super.key});

  @override
  ConsumerState<CardsScreen> createState() => _CardsScreenState();
}

class _CardsScreenState extends ConsumerState<CardsScreen> {
  String? _highlightId;
  Timer? _highlightTimer;

  @override
  void dispose() {
    _highlightTimer?.cancel();
    super.dispose();
  }

  void _highlight(String id) {
    _highlightTimer?.cancel();
    setState(() => _highlightId = id);
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlightId = null);
    });
  }

  Future<void> _addCard() async {
    final result = await showLearnSheet(context);
    if (result == null || !mounted) return;
    await _openEditor(result.id);
  }

  Future<void> _openEditor(String id) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => CardEditorScreen(cardId: id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final box = ref.watch(boxControllerProvider);
    ref.listen<int>(boxControllerProvider.select((s) => s.tapSerial), (previous, next) {
      final id = ref.read(boxControllerProvider).tappedId;
      if (id != null && previous != next) _highlight(id);
    });

    final cards = box.config?.cards ?? const <BoxCard>[];
    final ready = box.isReady;
    final readerMissing = ready && box.hello?.readerOk == false;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            _ConnectionDot(phase: box.phase),
            const SizedBox(width: 10),
            Flexible(child: Text(box.displayName, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: l10n.printStickers,
            icon: const Icon(Icons.print_rounded),
            onPressed: cards.isEmpty ? null : () => showPrintSheet(context, cards),
          ),
          IconButton(
            tooltip: l10n.settings,
            icon: const Icon(Icons.settings_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      floatingActionButton: ready
          ? FloatingActionButton.extended(
              heroTag: null, // po ponownym połączeniu przez chwilę są dwa
              onPressed: _addCard,
              icon: const Icon(Icons.add_rounded),
              label: Text(l10n.addCard),
            )
          : null,
      body: Column(
        children: [
          if (!ready) _DisconnectedBanner(phase: box.phase),
          if (readerMissing) _Banner(color: AppColors.coral, icon: Icons.nfc_rounded, text: l10n.readerMissing),
          if (ready && !box.isCurrent)
            _Banner(
              color: AppColors.sun,
              icon: Icons.system_update_alt_rounded,
              text: l10n.oldFirmware(box.hello?.firmware ?? '?'),
            ),
          if (ready)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: VolumeSlider(),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                if (ready) await ref.read(boxControllerProvider.notifier).refresh();
              },
              child: cards.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(32),
                      children: [
                        const SizedBox(height: 40),
                        const Icon(Icons.style_rounded, size: 72, color: AppColors.sky),
                        const SizedBox(height: 16),
                        Text(l10n.noCardsTitle, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 8),
                        Text(l10n.noCardsBody, textAlign: TextAlign.center, style: TextStyle(color: context.aac.inkSoft)),
                      ],
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 190,
                        mainAxisSpacing: 14,
                        crossAxisSpacing: 14,
                        childAspectRatio: 0.78,
                      ),
                      itemCount: cards.length,
                      itemBuilder: (context, index) {
                        final card = cards[index];
                        return _CardTile(
                          card: card,
                          highlighted: card.id == _highlightId,
                          imagesVersion: box.imagesVersion,
                          onTap: () => _openEditor(card.id),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CardTile extends StatelessWidget {
  final BoxCard card;
  final bool highlighted;
  final int imagesVersion;
  final VoidCallback onTap;

  const _CardTile({required this.card, required this.highlighted, required this.imagesVersion, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.aac;
    final title = card.label.isNotEmpty ? card.label : (card.text.isNotEmpty ? card.text : l10n.untitledCard);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: highlighted ? AppColors.leaf : palette.line,
          width: highlighted ? 4.0 : 1.5,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: ColoredBox(
                            color: palette.tileWindow,
                            child: CardPicture(
                              imageCrc: card.imageCrc,
                              imagesVersion: imagesVersion,
                            ),
                          ),
                        ),
                      ),
                      if (card.hasNumber)
                        Positioned(
                          left: 6,
                          top: 6,
                          child: _Badge(text: card.numberLabel, color: AppColors.ink),
                        ),
                      if (!card.hasAudio)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: Tooltip(
                            message: l10n.noSoundYet,
                            child: const _Badge(icon: Icons.volume_off_rounded, color: AppColors.coralDeep),
                          ),
                        )
                      else if (card.kind != SoundKind.speech)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: _Badge(
                            icon: card.kind == SoundKind.file ? Icons.music_note_rounded : Icons.mic_rounded,
                            color: AppColors.grape,
                          ),
                        ),
                      if (card.notify)
                        const Positioned(
                          right: 6,
                          bottom: 6,
                          child: _Badge(icon: Icons.notifications_active_rounded, color: AppColors.coral),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5, height: 1.1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String? text;
  final IconData? icon;
  final Color color;

  const _Badge({this.text, this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 28),
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
      child: icon != null
          ? Icon(icon, size: 16, color: Colors.white)
          : Text(text ?? '', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13)),
    );
  }
}

class _ConnectionDot extends StatelessWidget {
  final BoxPhase phase;
  const _ConnectionDot({required this.phase});

  @override
  Widget build(BuildContext context) {
    final color = switch (phase) {
      BoxPhase.ready => AppColors.leaf,
      BoxPhase.connecting => AppColors.sun,
      _ => AppColors.coral,
    };
    return Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
  }
}

class _DisconnectedBanner extends ConsumerWidget {
  final BoxPhase phase;
  const _DisconnectedBanner({required this.phase});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connecting = phase == BoxPhase.connecting;
    return _Banner(
      color: connecting ? AppColors.sun : AppColors.coral,
      icon: connecting ? Icons.bluetooth_searching_rounded : Icons.bluetooth_disabled_rounded,
      text: connecting
          ? l10n.connecting
          : (phase == BoxPhase.notPaired ? l10n.errPairingClosed : l10n.boxDisconnected),
      action: connecting
          ? null
          : TextButton(
              onPressed: () => ref.read(boxControllerProvider.notifier).reconnect(),
              child: Text(l10n.reconnect),
            ),
    );
  }
}

class _Banner extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String text;
  final Widget? action;

  const _Banner({required this.color, required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 1.5),
      ),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w800))),
          if (action != null) action!,
        ],
      ),
    );
  }
}
