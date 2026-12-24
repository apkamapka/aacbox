import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

import '../core/crc32.dart';
import 'protocol.dart';

/// Rozmowa z pudełkiem przez Bluetooth LE: komendy JSON, zdarzenia, pliki.
///
/// Jedna operacja naraz (pudełko odpowiada po kolei), więc wszystko idzie
/// przez [_locked].
class BoxClient {
  BoxClient() {
    UniversalBle.onValueChange = _onValue;
    UniversalBle.onConnectionChange = _onConnectionChange;
  }

  final _events = StreamController<BoxEvent>.broadcast();
  Stream<BoxEvent> get events => _events.stream;

  String? _deviceId;
  bool _connected = false;
  int _mtu = 23;

  _PendingResponse? _pending;
  _Download? _download;
  int? _gapAt;
  BoxException? _uploadError; // pudełko przerwało odbiór (np. pełna pamięć)
  Future<void> _queue = Future.value();

  bool get isConnected => _connected;
  String? get deviceId => _deviceId;
  int get mtu => _mtu;

  // ---------------------------------------------------------------------------
  // Połączenie
  // ---------------------------------------------------------------------------

  Future<void> connect(String deviceId) async {
    await disconnect();
    _deviceId = deviceId;
    try {
      await UniversalBle.connect(deviceId, timeout: const Duration(seconds: 15));
      _connected = true;
      await UniversalBle.discoverServices(deviceId);
      _mtu = await _negotiateMtu(deviceId);
      if (Platform.isAndroid) {
        try {
          await UniversalBle.requestConnectionPriority(deviceId, BleConnectionPriority.highPerformance);
        } catch (_) {
          // Niektóre telefony nie pozwalają – działa i bez tego, tylko wolniej.
        }
      }
      await UniversalBle.subscribeNotifications(deviceId, BoxUuids.service, BoxUuids.events);
      await UniversalBle.subscribeNotifications(deviceId, BoxUuids.service, BoxUuids.data);
    } catch (e) {
      await disconnect();
      rethrow;
    }
  }

  Future<int> _negotiateMtu(String deviceId) async {
    var mtu = 23;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        mtu = await UniversalBle.requestMtu(deviceId, 517);
      } catch (_) {}
      if (mtu >= 100) break;
      // iOS ustala MTU sam, chwilę po połączeniu.
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    return mtu;
  }

  Future<void> disconnect() async {
    final id = _deviceId;
    final wasConnected = _connected;
    _connected = false;
    _failPending(const BoxException('disconnected'));
    if (id != null) {
      try {
        await UniversalBle.disconnect(id);
      } catch (_) {}
    }
    if (wasConnected) _events.add(const BoxDisconnected());
  }

  void _onConnectionChange(BleConnectionChange change) {
    if (!_sameDevice(change.deviceId) || change.isConnected) return;
    if (!_connected) return;
    _connected = false;
    _failPending(const BoxException('disconnected'));
    _events.add(const BoxDisconnected());
  }

  bool _sameDevice(String id) => _deviceId != null && id.toLowerCase() == _deviceId!.toLowerCase();

  // ---------------------------------------------------------------------------
  // Odbiór
  // ---------------------------------------------------------------------------

  void _onValue(BleCharacteristicValue value) {
    if (!_sameDevice(value.deviceId)) return;
    if (_sameUuid(value.characteristicId, BoxUuids.events)) {
      _onEvent(value.value);
    } else if (_sameUuid(value.characteristicId, BoxUuids.data)) {
      _download?.add(value.value);
    }
  }

  static bool _sameUuid(String a, String b) {
    try {
      return BleUuidParser.compareStrings(a, b);
    } on FormatException {
      return a.toLowerCase() == b.toLowerCase();
    }
  }

  void _onEvent(Uint8List raw) {
    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(utf8.decode(raw, allowMalformed: true));
      if (decoded is! Map<String, dynamic>) return;
      json = decoded;
    } catch (e) {
      debugPrint('aacbox: niezrozumiałe zdarzenie: $e');
      return;
    }
    switch (json['ev']) {
      case 'tap':
        _events.add(CardTapped('${json['id'] ?? ''}', json['known'] == 1));
      case 'learn':
        final error = json['err'];
        _events.add(error is String ? CardLearned(error: error) : CardLearned(result: LearnResult.fromJson(json)));
      case 'net':
        _events.add(const NetChanged());
      case 'scan':
        _events.add(const WifiScanDone());
      case 'coming':
        break; // „Idę” pokazuje ekran wezwania, niezależnie od Bluetooth
      case 'abort':
        _uploadError = BoxException('${json['code'] ?? 'fs'}');
      case 'gap':
        final at = json['at'];
        if (at is num) _gapAt = at.toInt();
      case 'file':
        _download?.start(json);
      default:
        _pending?.offer(json);
    }
  }

  // ---------------------------------------------------------------------------
  // Komendy
  // ---------------------------------------------------------------------------

  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Wysyła komendę i czeka na odpowiedź końcową (ok / err / hello).
  Future<Map<String, dynamic>> command(Map<String, dynamic> command, {Duration timeout = const Duration(seconds: 10)}) =>
      _locked(() => _send(command, timeout: timeout));

  /// Jak [command], ale błąd z pudełka zamienia na [BoxException].
  Future<Map<String, dynamic>> commandOk(Map<String, dynamic> command, {Duration timeout = const Duration(seconds: 10)}) =>
      _locked(() async => _check(await _send(command, timeout: timeout)));

  Map<String, dynamic> _check(Map<String, dynamic> response) {
    if (response['ev'] == 'err') throw BoxException('${response['code'] ?? 'error'}');
    return response;
  }

  Future<Map<String, dynamic>> _send(Map<String, dynamic> command, {required Duration timeout}) async {
    final id = _deviceId;
    if (id == null || !_connected) throw const BoxException('disconnected');
    final op = command['op'] as String;
    final pending = _PendingResponse(op);
    _pending = pending;
    try {
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(command)));
      await UniversalBle.write(id, BoxUuids.service, BoxUuids.command, bytes);
      return await pending.future.timeout(timeout, onTimeout: () => throw const BoxException('timeout'));
    } finally {
      if (identical(_pending, pending)) _pending = null;
    }
  }

  void _failPending(BoxException error) {
    _pending?.fail(error);
    _pending = null;
    _download?.fail(error);
    _download = null;
  }

  // ---------------------------------------------------------------------------
  // Pliki
  // ---------------------------------------------------------------------------

  /// Pobiera plik z pudełka (`cfg` albo `img` karty [id]).
  Future<Uint8List> getFile(String what, {String? id}) => _locked(() async {
        final download = _Download();
        _download = download;
        try {
          _check(await _send({
            'op': 'get',
            'what': what,
            if (id != null) 'id': id,
          }, timeout: const Duration(seconds: 40)));
          return await download.result();
        } finally {
          if (identical(_download, download)) _download = null;
        }
      });

  /// Wysyła plik do pudełka (`audio` albo `img` karty [id]).
  /// Gdy [isCancelled] zwróci true, kończy się wyjątkiem z kodem `cancelled`.
  Future<void> putFile(
    String what,
    String id,
    Uint8List bytes, {
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) =>
      _locked(() async {
        final deviceId = _deviceId;
        if (deviceId == null || !_connected) throw const BoxException('disconnected');
        _uploadError = null;
        _check(await _send({
          'op': 'put',
          'what': what,
          'id': id,
          'size': bytes.length,
          'crc': Crc32.hexOf(bytes),
        }, timeout: const Duration(seconds: 20)));

        final chunk = math.max(16, math.min(508, _mtu - 7));
        var position = 0;
        var lastGap = -1;
        var stuck = 0; // ile razy z rzędu pudełko prosi o to samo miejsce
        while (stuck < 6) {
          try {
            await _stream(deviceId, bytes, position, chunk, onProgress, isCancelled);
          } on BoxException catch (e) {
            if (e.code == 'cancelled') await _send({'op': 'abort'}, timeout: const Duration(seconds: 5)).catchError(_ignore);
            rethrow;
          }
          final response = await _send({'op': 'end'}, timeout: const Duration(seconds: 40));
          if (response['ev'] == 'ok') {
            onProgress?.call(1);
            return;
          }
          final at = response['at'];
          if (response['code'] != 'gap' || at is! num) throw BoxException('${response['code'] ?? 'error'}');
          position = at.toInt();
          stuck = position > lastGap ? 0 : stuck + 1;
          lastGap = position;
        }
        throw const BoxException('gap');
      });

  static Map<String, dynamic> _ignore(Object _) => const {};

  Future<void> _stream(
    String deviceId,
    Uint8List bytes,
    int start,
    int chunk,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  ) async {
    _gapAt = null;
    var position = start;
    final sinceReport = Stopwatch()..start();
    final inFlight = Queue<Future<void>>();
    while (position < bytes.length) {
      if (!_connected) throw const BoxException('disconnected');
      if (isCancelled?.call() ?? false) {
        await _settle(inFlight);
        throw const BoxException('cancelled');
      }
      final error = _uploadError;
      if (error != null) {
        await _settle(inFlight);
        throw error;
      }
      final gap = _gapAt;
      if (gap != null) {
        // Pudełko zgubiło kawałek: dokończ wysłane i zacznij od luki.
        await Future.wait(inFlight);
        inFlight.clear();
        _gapAt = null;
        position = gap;
        continue;
      }
      final n = math.min(chunk, bytes.length - position);
      final packet = Uint8List(4 + n);
      ByteData.sublistView(packet).setUint32(0, position, Endian.little);
      packet.setRange(4, 4 + n, bytes, position);
      final write = UniversalBle.write(deviceId, BoxUuids.service, BoxUuids.data, packet, withoutResponse: true);
      write.ignore(); // błąd i tak wyjdzie przy await poniżej; bez tego byłby „nieobsłużony”
      inFlight.add(write);
      if (inFlight.length >= 4) await inFlight.removeFirst();
      position += n;
      if (sinceReport.elapsedMilliseconds >= 100) {
        sinceReport.reset();
        onProgress?.call(position / bytes.length * 0.99);
      }
    }
    await Future.wait(inFlight);
  }

  /// Czeka na wysłane już pakiety, nie patrząc na ich błędy.
  static Future<void> _settle(Queue<Future<void>> writes) async {
    for (final write in writes) {
      try {
        await write;
      } catch (_) {}
    }
    writes.clear();
  }
}

class _PendingResponse {
  final String op;
  final _completer = Completer<Map<String, dynamic>>();

  _PendingResponse(this.op);

  Future<Map<String, dynamic>> get future => _completer.future;

  void offer(Map<String, dynamic> json) {
    if (_completer.isCompleted) return;
    final ev = json['ev'];
    final isAnswer = ((op == 'hello' || op == 'key') && ev == op) || ((ev == 'ok' || ev == 'err') && (json['op'] == op || json['op'] == ''));
    if (isAnswer) _completer.complete(json);
  }

  void fail(Object error) {
    if (!_completer.isCompleted) _completer.completeError(error);
  }
}

/// Składanie pliku z pakietów DATA (4 bajty przesunięcia + dane).
class _Download {
  int? _size;
  String? _crc;
  final _parts = SplayTreeMap<int, Uint8List>();
  Object? _error;

  void start(Map<String, dynamic> header) {
    final size = header['size'];
    _size = size is num ? size.toInt() : null;
    _crc = header['crc'] as String?;
  }

  void add(Uint8List packet) {
    if (packet.length < 4) return;
    final offset = ByteData.sublistView(packet).getUint32(0, Endian.little);
    _parts[offset] = Uint8List.sublistView(packet, 4);
  }

  void fail(Object error) => _error = error;

  /// Składa plik; ostatnie pakiety mogą dojść chwilę po „ok”, więc czekamy do 2 s.
  Future<Uint8List> result() async {
    for (var attempt = 0; attempt < 40; attempt++) {
      final error = _error;
      if (error != null) throw error;
      final out = _assemble();
      if (out != null) {
        if (_crc != null && Crc32.hexOf(out) != _crc) throw const BoxException('crc');
        return out;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw const BoxException('incomplete');
  }

  Uint8List? _assemble() {
    final size = _size;
    if (size == null) return null;
    final out = Uint8List(size);
    var filled = 0;
    for (final entry in _parts.entries) {
      if (entry.key != filled) break;
      final end = math.min(size, filled + entry.value.length);
      out.setRange(filled, end, entry.value);
      filled = end;
    }
    return filled == size ? out : null;
  }
}
