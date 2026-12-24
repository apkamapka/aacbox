import 'dart:async';

import 'package:aacbox_native/aacbox_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'box/box_controller.dart';
import 'cloud/calls_controller.dart';
import 'cloud/cloud_client.dart';
import 'cloud/notifications_controller.dart';
import 'core/theme/app_theme.dart';
import 'ui/call_screen.dart';
import 'ui/cards_screen.dart';
import 'ui/connect_screen.dart';
import 'ui/l10n.dart';

class AacboxApp extends StatelessWidget {
  const AacboxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => context.l10n.appTitle,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.system,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const HomeGate(),
    );
  }
}

/// Bez danych z pudełka – szukanie i łączenie; potem lista kart.
/// Wezwanie z powiadomienia otwiera się nad wszystkim, także bez pudełka w pobliżu.
class HomeGate extends ConsumerStatefulWidget {
  const HomeGate({super.key});

  @override
  ConsumerState<HomeGate> createState() => _HomeGateState();
}

class _HomeGateState extends ConsumerState<HomeGate> {
  late final AppLifecycleListener _lifecycle;
  bool _callOpen = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _checkCalls);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _start() {
    if (!mounted) return;
    final l10n = context.l10n;
    unawaited(AacboxNative.createChannels([
      NotificationChannel(id: 'calls', name: l10n.channelCalls, description: l10n.channelCallsHint, loud: true),
      NotificationChannel(id: 'info', name: l10n.channelInfo, description: l10n.channelInfoHint, loud: false),
    ]));
    unawaited(ref.read(notificationsProvider.notifier).refresh(context.languageCode));
    _checkCalls();
  }

  void _checkCalls() => unawaited(ref.read(callsProvider.notifier).checkActive());

  Future<void> _openCall() async {
    if (_callOpen) return;
    _callOpen = true;
    ScaffoldMessenger.of(context).clearSnackBars(); // nic nie zasłania dużego „Idę”
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const CallScreen()),
    );
    _callOpen = false;
    if (mounted) ref.read(callsProvider.notifier).close();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<Call?>(callsProvider, (_, call) {
      if (call != null) unawaited(_openCall());
    });
    final hasConfig = ref.watch(boxControllerProvider.select((s) => s.config != null));
    return hasConfig ? const CardsScreen() : const ConnectScreen();
  }
}
