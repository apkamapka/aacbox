import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../box/box_controller.dart';
import '../../core/theme/app_colors.dart';
import '../errors.dart';
import '../l10n.dart';
import 'app_sheet.dart';

/// Głośność pudełka. Po puszczeniu suwaka pudełko gra krótki dźwięk, a jeśli
/// właśnie coś odtwarza, od razu słychać zmianę.
class VolumeSlider extends ConsumerStatefulWidget {
  final bool framed;
  const VolumeSlider({super.key, this.framed = true});

  @override
  ConsumerState<VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends ConsumerState<VolumeSlider> {
  double? _dragged; // w trakcie przesuwania i zapisywania

  Future<void> _save(double value) async {
    final controller = ref.read(boxControllerProvider.notifier);
    try {
      await controller.setVolume(value.round());
      await controller.playTestSound();
    } catch (e) {
      if (mounted) showToast(context, errorMessage(context.l10n, errorCode(e)), error: true);
    }
    // Ktoś mógł już znowu przesuwać: wtedy zostawiamy nową wartość.
    if (mounted && _dragged == value) setState(() => _dragged = null);
  }

  @override
  Widget build(BuildContext context) {
    final box = ref.watch(boxControllerProvider);
    final volume = (_dragged ?? (box.config?.volume ?? 60).toDouble()).clamp(0, 100).toDouble();
    final ready = box.isReady;
    final icon = volume == 0
        ? Icons.volume_off_rounded
        : volume < 50
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded;
    final row = Semantics(
      label: context.l10n.volume,
      child: Row(
        children: [
          Icon(icon, color: ready ? AppColors.sky : context.aac.inkSoft),
          Expanded(
            child: Slider(
              value: volume,
              max: 100,
              divisions: 20,
              onChanged: ready ? (v) => setState(() => _dragged = v) : null,
              onChangeEnd: ready ? _save : null,
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44),
            child: Text(
              '${volume.round()}%',
              maxLines: 1,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
    if (!widget.framed) return row;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
      decoration: BoxDecoration(
        color: context.aac.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.aac.line, width: 1.5),
      ),
      child: row,
    );
  }
}
