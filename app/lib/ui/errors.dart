import '../l10n/app_localizations.dart';

/// Kod błędu (z pudełka albo połączenia) → zdanie dla użytkownika.
String errorMessage(AppLocalizations l10n, String? code) {
  switch (code) {
    case 'disconnected':
      return l10n.errDisconnected;
    case 'timeout':
      return l10n.errTimeout;
    case 'auth':
      return l10n.errAuth;
    case 'closed':
      return l10n.errPairingClosed;
    case 'full':
      return l10n.errFull;
    case 'fs':
      return l10n.errStorage;
    case 'crc':
    case 'gap':
    case 'incomplete':
    case 'nofile':
      return l10n.errTransfer;
    case 'nocard':
      return l10n.errNoCard;
    case 'noaudio':
      return l10n.errNoAudio;
    case 'mem':
    case 'size':
      return l10n.errTooBig;
    case 'write':
      return l10n.errWriteTag;
    case 'tag':
      return l10n.errTagType;
    case 'ble':
      return l10n.errBluetooth;
    default:
      return l10n.errGeneric(code ?? '?');
  }
}
