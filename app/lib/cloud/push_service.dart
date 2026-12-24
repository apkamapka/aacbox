import 'dart:async';
import 'dart:io';

import 'package:aacbox_native/aacbox_native.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'cloud_client.dart';

/// Dlaczego telefon nie może dostawać powiadomień.
enum PushProblem {
  notConfigured, // aplikacja zbudowana bez plików z Firebase
  denied, // brak zgody na powiadomienia
  unavailable, // Firebase nie nadał adresu (brak internetu, brak usług Google…)
}

class PushException implements Exception {
  final PushProblem problem;
  const PushException(this.problem);

  @override
  String toString() => 'PushException(${problem.name})';
}

/// Powiadomienia systemowe przez Firebase (Android i iPhone).
class PushService {
  Future<bool>? _started;
  final _received = StreamController<Call>.broadcast();
  final _opened = StreamController<Call>.broadcast();
  final _tokens = StreamController<String>.broadcast();

  /// Powiadomienie przyszło, gdy aplikacja jest na ekranie.
  Stream<Call> get received => _received.stream;

  /// Użytkownik stuknął powiadomienie.
  Stream<Call> get opened => _opened.stream;

  /// Firebase zmienił adres telefonu.
  Stream<String> get tokenChanges => _tokens.stream;

  /// Uruchamia Firebase. false = brak plików konfiguracyjnych; reszta aplikacji
  /// działa wtedy normalnie.
  Future<bool> start() => _started ??= _start();

  Future<bool> _start() async {
    try {
      await Firebase.initializeApp();
    } catch (e) {
      debugPrint('aacbox: powiadomienia wyłączone, brak konfiguracji Firebase: $e');
      return false;
    }
    try {
      final messaging = FirebaseMessaging.instance;
      // iPhone sam pokaże powiadomienie także przy otwartej aplikacji.
      await messaging.setForegroundNotificationPresentationOptions(alert: true, sound: true);
      FirebaseMessaging.onMessage.listen(_onForeground);
      FirebaseMessaging.onMessageOpenedApp.listen(_onOpened);
      messaging.onTokenRefresh.listen(_tokens.add);
      final initial = await messaging.getInitialMessage();
      if (initial != null) _onOpened(initial);
    } catch (e) {
      debugPrint('aacbox: Firebase Messaging: $e');
    }
    return true;
  }

  void _onForeground(RemoteMessage message) {
    final call = Call.fromPush(message.data);
    if (call == null) return;
    final notification = message.notification;
    // Android przy otwartej aplikacji nie pokazuje nic, więc robimy to sami.
    if (Platform.isAndroid && notification != null) {
      unawaited(AacboxNative.showNotification(
        channel: call.acked ? 'info' : 'calls',
        tag: call.id,
        title: notification.title ?? '',
        body: notification.body ?? '',
      ));
    }
    _received.add(call);
  }

  void _onOpened(RemoteMessage message) {
    final call = Call.fromPush(message.data);
    if (call != null) _opened.add(call);
  }

  /// Pyta o zgodę i zwraca adres telefonu w Firebase.
  Future<String> enable() async {
    if (!await start()) throw const PushException(PushProblem.notConfigured);
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(badge: false);
      final status = settings.authorizationStatus;
      if (status != AuthorizationStatus.authorized && status != AuthorizationStatus.provisional) {
        throw const PushException(PushProblem.denied);
      }
      final token = await currentToken();
      if (token != null) return token;
    } on PushException {
      rethrow;
    } catch (e) {
      debugPrint('aacbox: adres powiadomień: $e');
    }
    throw const PushException(PushProblem.unavailable);
  }

  /// Adres telefonu w Firebase bez pytania o zgodę; null, gdy go nie ma.
  Future<String?> currentToken() async {
    if (!await start()) return null;
    final messaging = FirebaseMessaging.instance;
    if (Platform.isIOS) {
      // Firebase potrzebuje najpierw adresu od Apple, a ten przychodzi po chwili.
      for (var attempt = 0; await messaging.getAPNSToken() == null; attempt++) {
        if (attempt == 20) return null;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    return messaging.getToken().timeout(const Duration(seconds: 20));
  }

  /// Usuwa powiadomienie z ekranu (karta zdjęta albo ktoś już idzie).
  Future<void> dismiss(String callId) async {
    try {
      await AacboxNative.removeNotification(callId);
    } catch (_) {}
  }
}
