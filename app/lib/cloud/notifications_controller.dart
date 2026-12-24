import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../box/box_controller.dart';
import '../core/local_settings.dart';
import 'cloud_client.dart';
import 'linked_box.dart';
import 'push_service.dart';

final cloudClientProvider = Provider<CloudClient>((ref) => CloudClient(cloudUrl));

final pushServiceProvider = Provider<PushService>((ref) => PushService());

/// Pudełka, z których ten telefon dostaje powiadomienia.
final notificationsProvider =
    NotifierProvider<NotificationsController, List<LinkedBox>>(NotificationsController.new);

class NotificationsController extends Notifier<List<LinkedBox>> {
  String _language = 'pl';

  @override
  List<LinkedBox> build() {
    final changes = ref.read(pushServiceProvider).tokenChanges.listen((token) => unawaited(_registerAll(token)));
    ref.onDispose(changes.cancel);
    return _settings.linkedBoxes;
  }

  LocalSettings get _settings => ref.read(localSettingsProvider);
  CloudClient get _cloud => ref.read(cloudClientProvider);

  LinkedBox? forDevice(String? deviceId) {
    for (final box in state) {
      if (box.deviceId == deviceId) return box;
    }
    return null;
  }

  LinkedBox? byId(String cloudId) {
    for (final box in state) {
      if (box.id == cloudId) return box;
    }
    return null;
  }

  /// Po starcie aplikacji: odświeża adres telefonu na serwerze.
  Future<void> refresh(String language) async {
    _language = language;
    if (state.isEmpty || !_cloud.isConfigured) return;
    try {
      final token = await ref.read(pushServiceProvider).currentToken();
      if (token != null) await _registerAll(token);
    } catch (e) {
      debugPrint('aacbox: odświeżenie powiadomień: $e');
    }
  }

  Future<void> _registerAll(String token) async {
    for (final box in state) {
      try {
        await _register(box, token);
      } catch (e) {
        debugPrint('aacbox: ${box.name}: $e');
      }
    }
  }

  Future<bool> _register(LinkedBox box, String token) => _cloud.register(
        box,
        phoneId: _settings.phoneId,
        pushToken: token,
        language: _language,
        phoneName: _settings.phoneName,
      );

  /// Włącza na tym telefonie powiadomienia z połączonego pudełka.
  /// Zwraca false, gdy serwer nie ma jeszcze klucza Firebase.
  Future<bool> enable(String language) async {
    if (!_cloud.isConfigured) throw const CloudException('noserver');
    _language = language;
    final token = await ref.read(pushServiceProvider).enable();
    final link = await ref.read(boxControllerProvider.notifier).readCloudLink();
    final hasFirebase = await _register(link, token);
    final old = forDevice(link.deviceId);
    await _save([
      for (final box in state)
        if (box.deviceId != link.deviceId) box,
      link,
    ]);
    // Pudełko zmieniło klucz: stare dane na serwerze są już niepotrzebne.
    if (old != null && old.id != link.id) unawaited(_cloud.drop(old).catchError(_log));
    return hasFirebase;
  }

  Future<void> disable(LinkedBox box) async {
    try {
      await _cloud.unregister(box, phoneId: _settings.phoneId);
    } on CloudException catch (e) {
      // Serwer nie zna już pudełka: nie ma czego wyłączać. Bez internetu
      // powiadomienia dalej by przychodziły, więc wtedy nie udajemy sukcesu.
      if (e.code != 'nobox' && e.code != 'auth') rethrow;
    }
    await _save([
      for (final other in state)
        if (other.id != box.id) other,
    ]);
  }

  /// Podpis „Mama idzie” widoczny na innych telefonach.
  Future<void> setPhoneName(String name) async {
    await _settings.setPhoneName(name);
    if (state.isEmpty) return;
    final token = await ref.read(pushServiceProvider).currentToken();
    if (token != null) await _registerAll(token);
  }

  Future<void> _save(List<LinkedBox> boxes) async {
    state = boxes;
    await _settings.setLinkedBoxes(boxes);
  }

  static void _log(Object error) => debugPrint('aacbox: $error');
}
