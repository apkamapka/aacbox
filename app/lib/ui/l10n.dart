import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';

export '../l10n/app_localizations.dart';

extension L10nContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this)!;

  /// "pl" albo "en" – język mowy i powiadomień.
  String get languageCode => Localizations.localeOf(this).languageCode == 'pl' ? 'pl' : 'en';
}

/// 83 s → "1:23".
String clock(Duration d) {
  final seconds = (d.inMilliseconds / 1000).round();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Zaokrąglony czas: "20 s", "3 min".
String roughTime(AppLocalizations l10n, Duration d) => d.inSeconds < 55
    ? l10n.durationSeconds(((d.inSeconds + 4) ~/ 5 * 5).clamp(5, 55).toInt())
    : l10n.durationMinutes((d.inSeconds / 60).round().clamp(1, 999).toInt());
