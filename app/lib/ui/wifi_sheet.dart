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
import 'widgets/text_dialog.dart';

/// Stan Wi-Fi w pudełku jednym zdaniem.
String wifiStateText(AppLocalizations l10n, BoxNet net) => switch (net.wifi) {
      'ok' => l10n.wifiOnline,
      'wait' => l10n.wifiConnecting,
      'fail' => switch (net.wifiProblem) {
          'pass' => l10n.wifiWrongPassword,
          'noap' => l10n.wifiNotFound,
          _ => l10n.wifiFailed,
        },
      _ => l10n.wifiNone,
    };

/// Wybór sieci Wi-Fi dla pudełka. Listę podaje pudełko, bo widzi tylko 2,4 GHz.
Future<void> showWifiSheet(BuildContext context) => showAppSheet<void>(
      context: context,
      title: context.l10n.wifiChoose,
      icon: Icons.wifi_rounded,
      builder: (_) => const _WifiPicker(),
    );

class _WifiPicker extends ConsumerStatefulWidget {
  const _WifiPicker();

  @override
  ConsumerState<_WifiPicker> createState() => _WifiPickerState();
}

class _WifiPickerState extends ConsumerState<_WifiPicker> {
  List<WifiNetwork>? _networks; // null = pudełko jeszcze szuka
  String? _connecting; // nazwa sieci, z którą pudełko się łączy
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  Future<void> _scan() async {
    if (!mounted) return;
    setState(() {
      _networks = null;
      _error = null;
    });
    try {
      final found = await ref.read(boxControllerProvider.notifier).scanWifi();
      if (mounted) setState(() => _networks = found);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _networks = const [];
        _error = errorMessage(context.l10n, errorCode(e));
      });
    }
  }

  Future<void> _choose(WifiNetwork network) async {
    final password = network.open ? '' : await _askPassword(network.ssid);
    if (password != null) await _connect(network.ssid, password);
  }

  Future<void> _chooseOther() async {
    final l10n = context.l10n;
    final ssid = await askText(
      context,
      title: l10n.wifiOther,
      label: l10n.wifiName,
      confirmLabel: l10n.next,
      maxLength: 32,
    );
    if (ssid == null || ssid.isEmpty || !mounted) return;
    final password = await _askPassword(ssid);
    if (password != null) await _connect(ssid, password);
  }

  Future<String?> _askPassword(String ssid) => askText(
        context,
        title: context.l10n.wifiPassword(ssid),
        confirmLabel: context.l10n.connect,
        maxLength: 63,
        secret: true,
      );

  Future<void> _connect(String ssid, String password) async {
    if (!mounted) return;
    setState(() {
      _connecting = ssid;
      _error = null;
    });
    String? error;
    try {
      final net = await ref.read(boxControllerProvider.notifier).setWifi(ssid, password);
      if (!mounted) return;
      if (net.online) return closeRoute(context);
      error = net.wifi == 'wait' ? context.l10n.wifiFailed : wifiStateText(context.l10n, net);
    } catch (e) {
      if (!mounted) return;
      error = errorMessage(context.l10n, errorCode(e));
    }
    setState(() {
      _connecting = null;
      _error = error;
    });
  }

  Future<void> _forget() async {
    try {
      await ref.read(boxControllerProvider.notifier).forgetWifi();
      if (mounted) closeRoute(context);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(context.l10n, errorCode(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final networks = _networks;
    final connecting = _connecting;
    final current = ref.watch(boxControllerProvider.select((s) => s.net?.ssid ?? ''));
    if (connecting != null || networks == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              connecting != null ? '$connecting\n${l10n.wifiConnecting}' : l10n.wifiScanning,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      );
    }
    final error = _error ?? (networks.isEmpty ? l10n.wifiEmpty : null);
    return ListView(
      shrinkWrap: true,
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text(error, style: const TextStyle(color: AppColors.coralDeep, fontWeight: FontWeight.w700)),
          ),
        for (final network in networks)
          ListTile(
            leading: Icon(
              network.rssi > -65
                  ? Icons.signal_wifi_4_bar_rounded
                  : network.rssi > -78
                      ? Icons.network_wifi_2_bar_rounded
                      : Icons.network_wifi_1_bar_rounded,
              color: network.ssid == current ? AppColors.leaf : null,
            ),
            title: Text(network.ssid),
            trailing: network.open ? null : const Icon(Icons.lock_outline_rounded, size: 20),
            onTap: () => _choose(network),
          ),
        ListTile(
          leading: const Icon(Icons.add_rounded),
          title: Text(l10n.wifiOther),
          onTap: _chooseOther,
        ),
        ListTile(
          leading: const Icon(Icons.refresh_rounded),
          title: Text(l10n.searchAgain),
          onTap: () => unawaited(_scan()),
        ),
        if (current.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.wifi_off_rounded, color: AppColors.coralDeep),
            title: Text(l10n.wifiForget),
            subtitle: Text(current),
            onTap: _forget,
          ),
      ],
    );
  }
}
