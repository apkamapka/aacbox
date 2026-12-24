import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../box/box_controller.dart';
import '../cloud/calls_controller.dart';
import '../cloud/cloud_client.dart';
import '../cloud/notifications_controller.dart';
import '../core/theme/app_colors.dart';
import 'errors.dart';
import 'l10n.dart';
import 'widgets/card_picture.dart';

/// Karta leży na pudełku: co to za karta i duże „Idę”.
class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({super.key});

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen> {
  bool _sending = false;
  String? _error; // na ekranie, bo dymek u dołu zasłoniłby „Idę”
  late Call? _call = ref.read(callsProvider); // zostaje na ekranie podczas zamykania

  Future<void> _go() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref.read(callsProvider.notifier).ack();
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(context.l10n, errorCode(e)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Obrazek karty z pamięci telefonu, jeśli to pudełko było ostatnio połączone.
  String? _imageCrc(Call call) {
    final box = ref.read(boxControllerProvider);
    final linked = ref.read(notificationsProvider.notifier).forDevice(box.deviceId);
    return linked?.id == call.boxId ? box.config?.card(call.card)?.imageCrc : null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final call = _call = ref.watch(callsProvider) ?? _call;
    if (call == null) return const Scaffold();
    final title = call.test ? l10n.callTest : (call.label.isNotEmpty ? call.label : l10n.untitledCard);
    final String status;
    if (call.test) {
      status = l10n.callTestBody;
    } else if (call.ended) {
      status = l10n.callEnded;
    } else if (call.acked) {
      status = call.ackedBy.isEmpty ? l10n.someoneComing : l10n.whoComing(call.ackedBy);
    } else if (call.age.inSeconds < 45) {
      status = l10n.callNow;
    } else {
      status = l10n.callWaiting(roughTime(l10n, call.age));
    }
    final waiting = !call.test && !call.acked && !call.ended;
    final color = waiting ? AppColors.coral : AppColors.leaf;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(call.boxName),
        actions: [
          IconButton(
            tooltip: l10n.close,
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Column(
                      children: [
                        const SizedBox(height: 8),
                        Container(
                          width: 200,
                          height: 200,
                          decoration: BoxDecoration(
                            color: context.aac.tileWindow,
                            borderRadius: BorderRadius.circular(32),
                          ),
                          // Ramka nad obrazkiem, żeby nie wystawał w rogach.
                          foregroundDecoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(32),
                            border: Border.all(color: color, width: 5),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: call.test
                              ? const Icon(Icons.notifications_active_rounded, size: 88, color: AppColors.leaf)
                              : CardPicture(imageCrc: _imageCrc(call), iconSize: 88),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          status,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: isDark ? color : AppColors.edgeFor(color)),
                        ),
                        if (_error != null && waiting) ...[
                          const SizedBox(height: 16),
                          Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ],
                        const SizedBox(height: 24),
                      ],
                    ),
                    if (waiting)
                      SizedBox(
                        height: 96,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.leafDeep,
                            textStyle: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 34),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                          ),
                          onPressed: _sending ? null : _go,
                          child: _sending
                              ? const SizedBox(width: 32, height: 32, child: CircularProgressIndicator(color: Colors.white))
                              : Text(l10n.onMyWay),
                        ),
                      )
                    else
                      SizedBox(
                        height: 64,
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).maybePop(),
                          child: Text(l10n.close),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
