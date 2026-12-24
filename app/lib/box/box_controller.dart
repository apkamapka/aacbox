import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aacbox_native/aacbox_native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../audio/pcm.dart';
import '../cloud/cloud_client.dart';
import '../cloud/linked_box.dart';
import '../cloud/push_service.dart';
import '../core/crc32.dart';
import '../core/local_settings.dart';
import '../images/card_images.dart';
import 'box_client.dart';
import 'protocol.dart';
import 'seal.dart';

final boxClientProvider = Provider<BoxClient>((ref) => BoxClient());

final boxControllerProvider = NotifierProvider<BoxController, BoxState>(BoxController.new);

enum BoxPhase { disconnected, connecting, notPaired, ready }

class BoxState {
  final BoxPhase phase;
  final String? deviceId;
  final BoxHello? hello;
  final BoxConfig? config;
  final BoxNet? net; // Wi-Fi i serwer powiadomień (od programu 1.1)
  final String? error; // kod błędu (zob. ui/errors.dart)
  final String? tappedId; // ostatnio przyłożona karta
  final int tapSerial;
  final int imagesVersion; // rośnie po pobraniu zdjęcia z pudełka

  const BoxState({
    this.phase = BoxPhase.disconnected,
    this.deviceId,
    this.hello,
    this.config,
    this.net,
    this.error,
    this.tappedId,
    this.tapSerial = 0,
    this.imagesVersion = 0,
  });

  bool get isReady => phase == BoxPhase.ready;

  /// Pudełko ma program 1.1 lub nowszy (pliki, długie dźwięki, powiadomienia).
  bool get isCurrent => hello?.isCurrent ?? false;

  /// Nazwa do pokazania: nadana w aplikacji albo AACBox-XXXX.
  String get displayName {
    final name = config?.name ?? hello?.name ?? '';
    if (name.isNotEmpty) return name;
    return hello?.boxId ?? 'aacbox';
  }

  BoxState copyWith({
    BoxPhase? phase,
    String? deviceId,
    BoxHello? hello,
    BoxConfig? config,
    BoxNet? net,
    String? error,
    bool clearError = false,
    String? tappedId,
    int? tapSerial,
    int? imagesVersion,
  }) =>
      BoxState(
        phase: phase ?? this.phase,
        deviceId: deviceId ?? this.deviceId,
        hello: hello ?? this.hello,
        config: config ?? this.config,
        net: net ?? this.net,
        error: clearError ? null : (error ?? this.error),
        tappedId: tappedId ?? this.tappedId,
        tapSerial: tapSerial ?? this.tapSerial,
        imagesVersion: imagesVersion ?? this.imagesVersion,
      );
}

/// Zmiana zdjęcia przy zapisie karty.
sealed class PhotoChange {
  const PhotoChange();
}

class KeepPhoto extends PhotoChange {
  const KeepPhoto();
}

class RemovePhoto extends PhotoChange {
  const RemovePhoto();
}

class NewPhoto extends PhotoChange {
  final Uint8List jpeg;
  const NewPhoto(this.jpeg);
}

class BoxController extends Notifier<BoxState> {
  late BoxClient _client;
  StreamSubscription<BoxEvent>? _events;
  Completer<CardLearned>? _learnWaiter;
  Completer<void>? _scanWaiter;
  bool _syncingImages = false;

  @override
  BoxState build() {
    _client = ref.watch(boxClientProvider);
    _events = _client.events.listen(_onEvent);
    ref.onDispose(() => _events?.cancel());
    return const BoxState();
  }

  LocalSettings get _settings => ref.read(localSettingsProvider);

  void _onEvent(BoxEvent event) {
    if (event is CardTapped) {
      state = state.copyWith(tappedId: event.id, tapSerial: state.tapSerial + 1);
    } else if (event is CardLearned) {
      final waiter = _learnWaiter;
      _learnWaiter = null;
      if (waiter != null && !waiter.isCompleted) waiter.complete(event);
    } else if (event is WifiScanDone) {
      final waiter = _scanWaiter;
      _scanWaiter = null;
      if (waiter != null && !waiter.isCompleted) waiter.complete();
    } else if (event is NetChanged) {
      unawaited(_refreshNetQuietly());
    } else if (event is BoxDisconnected) {
      final waiter = _learnWaiter;
      _learnWaiter = null;
      if (waiter != null && !waiter.isCompleted) waiter.complete(const CardLearned(error: 'disconnected'));
      if (state.phase == BoxPhase.ready) {
        state = state.copyWith(phase: BoxPhase.disconnected, error: 'disconnected');
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Połączenie i parowanie
  // ---------------------------------------------------------------------------

  Future<void> connect(String deviceId) async {
    if (state.phase == BoxPhase.connecting) return;
    final sameBox = deviceId == state.deviceId;
    state = BoxState(
      phase: BoxPhase.connecting,
      deviceId: deviceId,
      config: sameBox ? state.config : null,
      hello: sameBox ? state.hello : null,
      net: sameBox ? state.net : null,
      imagesVersion: state.imagesVersion,
    );
    try {
      await _client.connect(deviceId);
      final token = _settings.token;
      final hello = BoxHello.fromJson(await _client.command({'op': 'hello', 'tok': token, 'os': _os}));
      if (!hello.authorized) {
        if (!hello.pairingOpen) {
          state = state.copyWith(phase: BoxPhase.notPaired, hello: hello);
          await _client.disconnect();
          return;
        }
        await _client.commandOk({'op': 'pair', 'tok': token, 'ph': _phoneName()});
      }
      await _settings.setLastBox(deviceId);
      state = state.copyWith(hello: hello);
      await refresh();
      if (hello.isCurrent) await _syncNet();
      state = state.copyWith(phase: BoxPhase.ready, clearError: true);
      unawaited(_syncImages());
    } catch (e) {
      debugPrint('aacbox: połączenie nieudane: $e');
      await _client.disconnect();
      state = state.copyWith(phase: BoxPhase.disconnected, error: errorCode(e));
    }
  }

  Future<void> reconnect() async {
    final id = state.deviceId ?? _settings.lastBoxId;
    if (id != null) await connect(id);
  }

  /// Rozłącz i wróć do wyszukiwania (np. żeby wybrać inne pudełko).
  Future<void> forgetBox() async {
    await _client.disconnect();
    await _settings.setLastBox(null);
    state = const BoxState();
  }

  void clearError() => state = state.copyWith(clearError: true);

  /// Pudełko dobiera do telefonu najszybsze łącze.
  static String get _os => Platform.isIOS ? 'i' : 'a';

  String _phoneName() {
    if (Platform.isIOS) return 'iPhone/iPad';
    if (Platform.isAndroid) return 'Android';
    return Platform.operatingSystem;
  }

  // ---------------------------------------------------------------------------
  // Konfiguracja i zdjęcia
  // ---------------------------------------------------------------------------

  Future<void> refresh() async {
    final bytes = await _client.getFile('cfg');
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) throw const BoxException('cfg');
    final config = BoxConfig.fromJson(decoded);
    state = state.copyWith(config: config);
    final id = state.deviceId;
    if (id != null) await _settings.setBoxName(id, config.name);
  }

  /// Czyta plik JSON z pudełka (`cfg`, `net`, `scan`).
  Future<Object?> _readJson(String what) async => jsonDecode(utf8.decode(await _client.getFile(what)));

  /// Pobiera brakujące zdjęcia kart (np. dodane z innego telefonu).
  Future<void> _syncImages() async {
    if (_syncingImages) return;
    _syncingImages = true;
    try {
      for (final card in state.config?.cards ?? const <BoxCard>[]) {
        if (!state.isReady) break;
        if (!card.hasPhoto || await CardImages.has(card.imageCrc)) continue;
        try {
          final bytes = await _client.getFile('img', id: card.id);
          await CardImages.save(Crc32.hexOf(bytes), bytes);
          state = state.copyWith(imagesVersion: state.imagesVersion + 1);
        } catch (e) {
          debugPrint('aacbox: zdjęcie karty ${card.id}: $e');
        }
      }
    } finally {
      _syncingImages = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Karty
  // ---------------------------------------------------------------------------

  /// Tryb nauki: czeka, aż ktoś przyłoży kartę do pudełka.
  /// [number] – zapisz ten numer na przyłożonej karcie (zastąpienie zgubionej).
  Future<LearnResult> learn({int? number}) async {
    final waiter = Completer<CardLearned>();
    _learnWaiter = waiter;
    try {
      await _client.commandOk({'op': 'learn', if (number != null) 'num': number});
    } catch (_) {
      _learnWaiter = null;
      rethrow;
    }
    final event = await waiter.future.timeout(
      const Duration(seconds: 35),
      onTimeout: () => const CardLearned(error: 'timeout'),
    );
    final result = event.result;
    if (result == null) throw BoxException(event.error ?? 'learn');
    return result;
  }

  Future<void> cancelLearn() async {
    final waiter = _learnWaiter;
    _learnWaiter = null;
    if (waiter != null && !waiter.isCompleted) waiter.complete(const CardLearned(error: 'cancelled'));
    try {
      await _client.command({'op': 'unlearn'});
    } catch (_) {}
  }

  /// Zapisuje kartę w pudełku: opis, dźwięk (jeśli nowy) i zdjęcie.
  /// Przerwane wysyłanie dźwięku ([isCancelled]) zostawia starą kartę bez zmian.
  Future<void> saveCard({
    required String id,
    required String label,
    required String text,
    required SoundKind kind,
    required bool notify,
    BoxSound? sound,
    PhotoChange photo = const KeepPhoto(),
    void Function(double progress)? onUploadProgress,
    bool Function()? isCancelled,
  }) async {
    final card = cardCommand(id: id, label: label, text: text, kind: kind, notify: notify);
    // Dźwięk da się wysłać tylko do karty, którą pudełko już zna.
    final isNew = state.config?.card(id) == null;
    if (isNew) await _client.commandOk(card);
    if (sound != null) {
      await AacboxNative.keepScreenOn(true);
      try {
        await _client.putFile('audio', id, sound.bytes, onProgress: onUploadProgress, isCancelled: isCancelled);
      } catch (_) {
        await _afterFailedUpload(isNew ? id : null);
        rethrow;
      } finally {
        await AacboxNative.keepScreenOn(false);
      }
    }
    if (!isNew) await _client.commandOk(card);
    switch (photo) {
      case NewPhoto(:final jpeg):
        await CardImages.save(Crc32.hexOf(jpeg), jpeg);
        await _client.putFile('img', id, jpeg);
      case RemovePhoto():
        await _client.commandOk({'op': 'del', 'what': 'img', 'id': id});
      case KeepPhoto():
        break;
    }
    await refresh();
  }

  /// Nie zostawia w pudełku nowej karty bez dźwięku ([newCard]) i pokazuje, co tam naprawdę jest.
  Future<void> _afterFailedUpload(String? newCard) async {
    try {
      if (newCard != null) await _client.command({'op': 'del', 'id': newCard});
      await refresh();
    } catch (_) {} // zerwane połączenie: i tak pokażemy pierwszy błąd
  }

  Future<void> deleteCard(String id) async {
    await _client.commandOk({'op': 'del', 'id': id});
    await refresh();
  }

  Future<void> playOnBox(String id) => _client.commandOk({'op': 'play', 'id': id});

  Future<void> stopOnBox() => _client.commandOk({'op': 'stop'});

  Future<void> playTestSound() => _client.commandOk({'op': 'play'});

  // ---------------------------------------------------------------------------
  // Ustawienia pudełka
  // ---------------------------------------------------------------------------

  Future<void> setVolume(int volume) async {
    await _client.commandOk({'op': 'set', 'vol': volume});
    final config = state.config;
    if (config != null) state = state.copyWith(config: config.copyWith(volume: volume));
  }

  Future<void> setRepeat(int seconds) async {
    await _client.commandOk({'op': 'set', 'rep': seconds});
    final config = state.config;
    if (config != null) state = state.copyWith(config: config.copyWith(repeatSeconds: seconds));
  }

  Future<void> rename(String name) async {
    await _client.commandOk({'op': 'set', 'name': name});
    final config = state.config;
    if (config != null) state = state.copyWith(config: config.copyWith(name: name));
    final id = state.deviceId;
    if (id != null) await _settings.setBoxName(id, name);
  }

  Future<void> forgetOtherPhones() => _client.commandOk({'op': 'forget'});

  // ---------------------------------------------------------------------------
  // Wi-Fi i powiadomienia (program 1.1)
  // ---------------------------------------------------------------------------

  Future<void> setReminders({int? remindSeconds, int? snoozeSeconds}) async {
    await _client.commandOk({
      'op': 'set',
      if (remindSeconds != null) 'nrep': remindSeconds,
      if (snoozeSeconds != null) 'nack': snoozeSeconds,
    });
    final config = state.config;
    if (config == null) return;
    state = state.copyWith(config: config.copyWith(remindSeconds: remindSeconds, snoozeSeconds: snoozeSeconds));
  }

  Future<BoxNet> refreshNet() async {
    final json = await _readJson('net');
    if (json is! Map<String, dynamic>) throw const BoxException('cfg');
    final net = BoxNet.fromJson(json);
    state = state.copyWith(net: net);
    return net;
  }

  Future<void> _refreshNetQuietly() async {
    try {
      await refreshNet();
    } catch (e) {
      debugPrint('aacbox: stan Wi-Fi: $e');
    }
  }

  /// Po połączeniu: stan Wi-Fi i aktualny adres serwera w pudełku.
  Future<void> _syncNet() async {
    final net = await refreshNet();
    if (cloudUrl.isNotEmpty && net.serverUrl != cloudUrl) {
      await _client.commandOk({'op': 'srv', 'url': cloudUrl});
    }
  }

  /// Sieci Wi-Fi, które widzi pudełko (tylko 2,4 GHz).
  Future<List<WifiNetwork>> scanWifi() async {
    final waiter = Completer<void>();
    _scanWaiter = waiter;
    await _client.commandOk({'op': 'scan'});
    await waiter.future.timeout(const Duration(seconds: 25), onTimeout: () => throw const BoxException('timeout'));
    final json = await _readJson('scan');
    return [
      if (json is List)
        for (final item in json)
          if (item is Map<String, dynamic>) WifiNetwork.fromJson(item),
    ];
  }

  /// Zapisuje sieć w pudełku i czeka, aż się połączy. Zwraca stan po próbie.
  Future<BoxNet> setWifi(String ssid, String password) async {
    final session = password.isEmpty ? null : await _exchangeKeys();
    await _client.commandOk({
      'op': 'wifi',
      'ssid': ssid,
      if (session != null) 'pw': session.seal(password),
    });
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    while (true) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final net = await refreshNet();
      if (net.wifi != 'wait' || DateTime.now().isAfter(deadline)) return net;
    }
  }

  Future<void> forgetWifi() async {
    await _client.commandOk({'op': 'wifi', 'ssid': ''});
    await refreshNet();
  }

  /// Identyfikator i klucz pudełka na serwerze powiadomień.
  Future<LinkedBox> readCloudLink() async {
    final session = await _exchangeKeys();
    final net = await refreshNet();
    if (net.cloudId.isEmpty || net.sealedKey.isEmpty) throw const BoxException('key');
    return LinkedBox(
      id: net.cloudId,
      key: session.open(net.sealedKey),
      deviceId: state.deviceId ?? '',
      name: state.displayName,
    );
  }

  Future<SealSession> _exchangeKeys() async {
    final session = SealSession();
    final reply = await _client.commandOk({'op': 'key', 'pk': session.publicHex});
    session.complete('${reply['pk'] ?? ''}', _settings.token);
    return session;
  }

  /// Pudełko samo wysyła próbne powiadomienie na wszystkie włączone telefony.
  Future<void> sendTestNotification() => _client.commandOk({'op': 'ntest'});
}

/// Kod błędu do pokazania użytkownikowi (ui/errors.dart).
String errorCode(Object error) {
  if (error is BoxException) return error.code;
  if (error is CloudException) return 'cloud_${error.code}';
  if (error is PushException) return 'push_${error.problem.name}';
  if (error is FormatException) return 'key'; // zmieniona albo urwana wiadomość z pudełka
  if (error is TimeoutException) return 'timeout';
  return 'ble';
}
