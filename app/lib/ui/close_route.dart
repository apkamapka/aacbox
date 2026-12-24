import 'package:flutter/widgets.dart';

/// Zamyka ten ekran albo okno, nawet gdy coś otworzyło się nad nim (np. wezwanie
/// z powiadomienia). Gdy już się zamyka, nie robi nic.
///
/// Zwykłe Navigator.pop() po czekaniu na pudełko zamknęłoby to, co akurat jest na wierzchu.
void closeRoute(BuildContext context, [Object? result]) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isActive) return;
  final navigator = Navigator.of(context);
  if (route.isCurrent) {
    navigator.pop(result);
  } else {
    navigator.removeRoute(route, result);
  }
}
