import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'box/box_controller.dart';
import 'core/theme/app_theme.dart';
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
class HomeGate extends ConsumerWidget {
  const HomeGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasConfig = ref.watch(boxControllerProvider.select((s) => s.config != null));
    return hasConfig ? const CardsScreen() : const ConnectScreen();
  }
}
