import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../box/box_controller.dart';
import '../box/protocol.dart';
import '../core/theme/app_colors.dart';
import 'close_route.dart';
import 'errors.dart';
import 'l10n.dart';
import 'widgets/app_sheet.dart';

/// „Przyłóż kartę do pudełka”. Zwraca rozpoznaną kartę albo null (anulowano).
/// [number] – zapisz ten numer na przyłożonej karcie (nowa karta zamiast zgubionej).
Future<LearnResult?> showLearnSheet(BuildContext context, {int? number}) {
  return showModalBottomSheet<LearnResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    builder: (_) => _LearnSheet(number: number),
  );
}

class _LearnSheet extends ConsumerStatefulWidget {
  final int? number;
  const _LearnSheet({this.number});

  @override
  ConsumerState<_LearnSheet> createState() => _LearnSheetState();
}

class _LearnSheetState extends ConsumerState<_LearnSheet> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);
  String? _error;
  bool _waiting = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (!mounted) return;
    setState(() {
      _error = null;
      _waiting = true;
    });
    try {
      final result = await ref.read(boxControllerProvider.notifier).learn(number: widget.number);
      if (!mounted || _closed) return;
      _closed = true;
      closeRoute(context, result);
    } catch (e) {
      if (!mounted || _closed) return;
      final code = errorCode(e);
      if (code == 'cancelled') return;
      setState(() {
        _waiting = false;
        _error = code == 'timeout' ? context.l10n.learnTimeout : errorMessage(context.l10n, code);
      });
    }
  }

  Future<void> _cancel() async {
    _closed = true;
    unawaited(ref.read(boxControllerProvider.notifier).cancelLearn());
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final number = widget.number;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 12, 24, 24 + sheetBottomInset(context)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            const SizedBox(height: 24),
            Center(
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.9, end: 1.08).animate(
                  CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
                ),
                child: Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    color: (_error == null ? AppColors.sky : AppColors.coral).withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    _error == null ? Icons.nfc_rounded : Icons.error_outline_rounded,
                    size: 64,
                    color: _error == null ? AppColors.sky : AppColors.coralDeep,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              _error ?? l10n.learnTitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            if (_error == null)
              Text(
                number != null ? l10n.learnReplaceHint(number) : l10n.learnHint,
                textAlign: TextAlign.center,
                style: TextStyle(color: context.aac.inkSoft),
              ),
            const SizedBox(height: 24),
            if (_error != null) ...[
              FilledButton.icon(
                onPressed: _start,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(l10n.tryAgain),
              ),
              const SizedBox(height: 10),
            ],
            OutlinedButton(
              onPressed: _cancel,
              child: Text(_waiting ? l10n.cancel : l10n.close),
            ),
          ],
        ),
      ),
    );
  }
}
