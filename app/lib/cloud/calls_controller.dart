import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/local_settings.dart';
import 'cloud_client.dart';
import 'notifications_controller.dart';

/// Wezwanie pokazane na ekranie (null = nic się nie dzieje).
final callsProvider = NotifierProvider<CallsController, Call?>(CallsController.new);

class CallsController extends Notifier<Call?> {
  Timer? _timer;

  static const _pollEvery = Duration(seconds: 4);

  @override
  Call? build() {
    final push = ref.read(pushServiceProvider);
    // Najpierw nasłuch, potem start: stuknięte powiadomienie, które otworzyło
    // aplikację, przychodzi zaraz po uruchomieniu Firebase.
    final received = push.received.listen(_onReceived);
    final opened = push.opened.listen(_show);
    ref.onDispose(() {
      _timer?.cancel();
      received.cancel();
      opened.cancel();
    });
    unawaited(push.start());
    return null;
  }

  CloudClient get _cloud => ref.read(cloudClientProvider);

  void _onReceived(Call call) {
    final current = state;
    if (call.acked) {
      // Ktoś inny idzie: odświeżamy otwarty ekran, ale nowego nie otwieramy.
      if (current?.id == call.id) unawaited(_refresh());
      return;
    }
    // Nowe wezwanie nie zasłania wezwania z innego pudełka, na które nikt jeszcze
    // nie odpowiedział. Z tego samego pudełka: poprzednia karta już nie leży.
    if (current == null || current.boxId == call.boxId || current.test || current.acked || current.ended) _show(call);
  }

  void _show(Call call) {
    state = call;
    _timer?.cancel();
    _timer = Timer.periodic(_pollEvery, (_) => unawaited(_refresh()));
    unawaited(_refresh());
  }

  /// Aplikacja wróciła na ekran: czy coś właśnie trwa? ([except] – to już znamy)
  Future<void> checkActive({String? except}) async {
    if (state != null) return _refresh();
    if (!_cloud.isConfigured) return;
    for (final box in ref.read(notificationsProvider)) {
      try {
        final waiting = (await _cloud.calls(box)).where((c) => !c.acked && c.id != except).toList();
        if (waiting.isNotEmpty && state == null) return _show(waiting.first);
      } catch (e) {
        debugPrint('aacbox: trwające wezwania: $e');
      }
    }
  }

  Future<void> _refresh() async {
    final call = state;
    if (call == null) return;
    final box = ref.read(notificationsProvider.notifier).byId(call.boxId);
    if (box == null) return;
    try {
      final found = await _cloud.calls(box, callId: call.id);
      if (state?.id != call.id) return; // w międzyczasie ekran zamknięty albo inne wezwanie
      if (found.isEmpty) {
        _update(Call(boxId: call.boxId, id: call.id, card: call.card, label: call.label, boxName: call.boxName, ended: true));
      } else {
        _update(found.first);
      }
    } on CloudException catch (e) {
      debugPrint('aacbox: stan wezwania: $e');
    }
  }

  void _update(Call call) {
    state = call;
    if (call.ended) _timer?.cancel();
    if (call.ended || call.acked) unawaited(ref.read(pushServiceProvider).dismiss(call.id));
  }

  /// „Idę”: pudełko daje dziecku znak, a inne telefony widzą, że ktoś idzie.
  Future<void> ack() async {
    final call = state;
    if (call == null) return;
    final box = ref.read(notificationsProvider.notifier).byId(call.boxId);
    if (box == null) throw const CloudException('nobox');
    await _cloud.ack(box, phoneId: ref.read(localSettingsProvider).phoneId, callId: call.id);
    await _refresh();
  }

  void close() {
    final closed = state;
    _timer?.cancel();
    state = null;
    // W tym czasie mogło zawołać drugie pudełko.
    if (closed != null) unawaited(checkActive(except: closed.id));
  }
}
