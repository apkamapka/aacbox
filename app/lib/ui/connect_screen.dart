import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../box/box_controller.dart';
import '../box/scanner.dart';
import '../core/local_settings.dart';
import '../core/theme/app_colors.dart';
import 'errors.dart';
import 'l10n.dart';

/// Wyszukiwanie pudełka w pobliżu i łączenie (z parowaniem przy pierwszym razie).
class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  bool _autoConnectTried = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(scannerProvider.notifier).start());
    });
  }

  Future<void> _connect(String deviceId) async {
    final scanner = ref.read(scannerProvider.notifier);
    await scanner.stop(); // łączenie w trakcie skanowania bywa zawodne
    await ref.read(boxControllerProvider.notifier).connect(deviceId);
    if (!mounted) return;
    final phase = ref.read(boxControllerProvider).phase;
    if (phase != BoxPhase.ready) unawaited(scanner.start());
  }

  void _maybeAutoConnect(ScanState scan) {
    if (_autoConnectTried) return;
    final last = ref.read(localSettingsProvider).lastBoxId;
    if (last == null) return;
    final box = ref.read(boxControllerProvider);
    if (box.phase != BoxPhase.disconnected) return;
    if (scan.boxes.any((b) => b.deviceId == last)) {
      _autoConnectTried = true;
      unawaited(_connect(last));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scan = ref.watch(scannerProvider);
    final box = ref.watch(boxControllerProvider);
    ref.listen<ScanState>(scannerProvider, (_, next) => _maybeAutoConnect(next));

    final connecting = box.phase == BoxPhase.connecting;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appTitle)),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.read(scannerProvider.notifier).start(),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              _Header(scanning: scan.scanning && !connecting),
              const SizedBox(height: 20),
              if (box.phase == BoxPhase.notPaired && box.deviceId != null)
                _NotPairedCard(onRetry: () => _connect(box.deviceId!)),
              if (box.phase == BoxPhase.disconnected && box.error != null) ...[
                _MessageCard(
                  icon: Icons.error_outline_rounded,
                  color: AppColors.coral,
                  text: errorMessage(l10n, box.error),
                ),
                const SizedBox(height: 12),
              ],
              if (scan.problem != null) _ScanProblemCard(problem: scan.problem!),
              if (connecting)
                _MessageCard(
                  icon: Icons.bluetooth_searching_rounded,
                  color: AppColors.sky,
                  text: l10n.connecting,
                  busy: true,
                ),
              if (!connecting && scan.boxes.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                  child: Text(
                    l10n.foundBoxes,
                    style: TextStyle(fontWeight: FontWeight.w900, color: context.aac.inkSoft),
                  ),
                ),
                for (final found in scan.boxes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _BoxTile(box: found, onTap: () => _connect(found.deviceId)),
                  ),
              ],
              if (!connecting && scan.problem == null && scan.boxes.isEmpty && scan.scanning)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    l10n.noBoxesYet,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.aac.inkSoft),
                  ),
                ),
              if (!scan.scanning && !connecting) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => ref.read(scannerProvider.notifier).start(),
                  icon: const Icon(Icons.search_rounded),
                  label: Text(l10n.searchAgain),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final bool scanning;
  const _Header({required this.scanning});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      children: [
        const SizedBox(height: 12),
        Container(
          width: 112,
          height: 112,
          decoration: BoxDecoration(
            color: AppColors.sky.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(32),
          ),
          child: const Icon(Icons.inventory_2_rounded, size: 60, color: AppColors.sky),
        ),
        const SizedBox(height: 16),
        Text(
          scanning ? l10n.searchingTitle : l10n.connectTitle,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        Text(
          l10n.searchingHint,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.aac.inkSoft),
        ),
        if (scanning) ...[
          const SizedBox(height: 16),
          const LinearProgressIndicator(minHeight: 4),
        ],
      ],
    );
  }
}

class _BoxTile extends StatelessWidget {
  final FoundBox box;
  final VoidCallback onTap;
  const _BoxTile({required this.box, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final signal = switch (box.signalBars) {
      3 => Icons.signal_cellular_alt_rounded,
      2 => Icons.signal_cellular_alt_2_bar_rounded,
      _ => Icons.signal_cellular_alt_1_bar_rounded,
    };
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: const CircleAvatar(
          backgroundColor: AppColors.skySoft,
          child: Icon(Icons.inventory_2_rounded, color: AppColors.skyDeep),
        ),
        title: Text(box.title),
        subtitle: box.savedName != null && box.savedName!.isNotEmpty ? Text(box.advertisedName) : null,
        trailing: Icon(signal, color: context.aac.inkSoft),
        onTap: onTap,
      ),
    );
  }
}

class _NotPairedCard extends StatelessWidget {
  final VoidCallback onRetry;
  const _NotPairedCard({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.lock_outline_rounded, color: AppColors.sunDeep),
                const SizedBox(width: 10),
                Expanded(child: Text(l10n.notPairedTitle, style: Theme.of(context).textTheme.titleMedium)),
              ],
            ),
            const SizedBox(height: 10),
            Text(l10n.notPairedBody),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.link_rounded),
              label: Text(l10n.connect),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScanProblemCard extends StatelessWidget {
  final ScanProblem problem;
  const _ScanProblemCard({required this.problem});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final text = switch (problem) {
      ScanProblem.bluetoothOff => l10n.bluetoothOff,
      ScanProblem.permission => l10n.bluetoothPermission,
      ScanProblem.unsupported => l10n.bluetoothUnsupported,
      ScanProblem.failed => l10n.scanFailed,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _MessageCard(icon: Icons.bluetooth_disabled_rounded, color: AppColors.coral, text: text),
    );
  }
}

class _MessageCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  final bool busy;

  const _MessageCard({required this.icon, required this.color, required this.text, this.busy = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1.5),
      ),
      child: Row(
        children: [
          if (busy)
            const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
          else
            Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700))),
        ],
      ),
    );
  }
}
