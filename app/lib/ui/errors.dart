import '../l10n/app_localizations.dart';

/// Kod błędu (z pudełka, połączenia albo serwera powiadomień) → zdanie dla użytkownika.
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
    case 'format':
      return l10n.errFormat;
    case 'key':
      return l10n.errKey;
    case 'push_notConfigured':
      return l10n.pushNotConfigured;
    case 'push_denied':
      return l10n.pushDenied;
    case 'push_unavailable':
      return l10n.pushUnavailable;
    case 'cloud_noserver':
      return l10n.errServerNotSet;
    case 'cloud_offline':
      return l10n.errOffline;
    default:
      if (code != null && code.startsWith('cloud_')) return l10n.errServer(code.substring(6));
      return l10n.errGeneric(code ?? '?');
  }
}
