import 'package:flutter/services.dart';

/// Kanał powiadomień Androida (na iPhonie nic nie robi).
class NotificationChannel {
  final String id;
  final String name;
  final String description;

  /// true = dźwięk i okienko u góry ekranu, false = cicho.
  final bool loud;

  const NotificationChannel({required this.id, required this.name, required this.description, required this.loud});
}

/// Funkcje telefonu, do których nie ma gotowej paczki albo gotowe paczki
/// wymagają nowszego Fluttera.
class AacboxNative {
  AacboxNative._();

  static final MethodChannel _channel = const MethodChannel('aacbox_native')..setMethodCallHandler(_onCall);
  static void Function(double progress)? _onProgress;

  static Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'progress') _onProgress?.call((call.arguments as num).toDouble());
    return null;
  }

  /// Długość pliku dźwiękowego.
  static Future<Duration> audioDuration(String path) async {
    final ms = await _channel.invokeMethod<int>('duration', {'source': path});
    return Duration(milliseconds: ms ?? 0);
  }

  /// Fragment pliku (MP3, M4A, AAC, WAV, FLAC, OGG…) jako surowy PCM w [target]:
  /// 16 kHz, mono, 16 bitów, little-endian. Zwraca liczbę próbek.
  ///
  /// Jedno wywołanie naraz. Przerwane przez [cancelDecode] kończy się
  /// wyjątkiem [PlatformException] z kodem `cancelled`.
  static Future<int> decodeAudio(
    String source,
    String target, {
    required Duration start,
    required Duration end,
    void Function(double progress)? onProgress,
  }) async {
    _onProgress = onProgress;
    try {
      final samples = await _channel.invokeMethod<int>('decode', {
        'source': source,
        'target': target,
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
      });
      return samples ?? 0;
    } finally {
      _onProgress = null;
    }
  }

  static Future<void> cancelDecode() => _channel.invokeMethod<void>('cancel');

  /// Ekran nie gaśnie (podczas wysyłania do pudełka; iPhone zatrzymałby wysyłanie).
  static Future<void> keepScreenOn(bool on) => _channel.invokeMethod<void>('keepScreenOn', {'on': on});

  /// Powiadomienie pokazane przez samą aplikację (tylko Android; iPhone sam
  /// pokazuje powiadomienia także przy otwartej aplikacji).
  static Future<void> showNotification({
    required String channel,
    required String tag,
    required String title,
    required String body,
  }) =>
      _channel.invokeMethod<void>('notify', {'channel': channel, 'tag': tag, 'title': title, 'body': body});

  /// Zdejmuje powiadomienie o tym oznaczeniu (tag na Androidzie, collapse-id na iPhonie).
  static Future<void> removeNotification(String tag) => _channel.invokeMethod<void>('unnotify', {'tag': tag});

  static Future<void> createChannels(List<NotificationChannel> channels) =>
      _channel.invokeMethod<void>('channels', {
        'channels': [
          for (final c in channels) {'id': c.id, 'name': c.name, 'description': c.description, 'loud': c.loud},
        ],
      });
}
