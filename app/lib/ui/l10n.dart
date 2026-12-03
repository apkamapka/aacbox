import 'package:flutter/widgets.dart';

import '../l10n/app_localizations.dart';

export '../l10n/app_localizations.dart';

extension L10nContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this)!;

  /// "pl" albo "en" – do podpisów symboli i języka mowy.
  String get languageCode => Localizations.localeOf(this).languageCode == 'pl' ? 'pl' : 'en';
}
