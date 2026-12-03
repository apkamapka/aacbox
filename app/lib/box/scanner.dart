import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_ble/universal_ble.dart';

import '../core/local_settings.dart';
import 'protocol.dart';

/// Pudełko widoczne w pobliżu.
class FoundBox {
  final String deviceId;
  final String advertisedName; // AACBox-XXXX
  final String? savedName; // nazwa nadana w aplikacji
  final int? rssi;

  const FoundBox({required this.deviceId, required this.advertisedName, this.savedName, this.rssi});

  String get title => (savedName?.isNotEmpty ?? false) ? savedName! : advertisedName;

  /// 0–3 kreski zasięgu.
  int get signalBars {
    final value = rssi;
    if (value == null) return 1;
    if (value > -60) return 3;
    if (value > -75) return 2;
    if (value > -90) return 1;
    return 0;
  }
}

/// Dlaczego nie da się szukać: wyłączony Bluetooth, brak zgody, brak BLE.
enum ScanProblem { bluetoothOff, permission, unsupported, failed }

class ScanState {
  final bool scanning;
  final List<FoundBox> boxes;
  final ScanProblem? problem;

  const ScanState({this.scanning = false, this.boxes = const [], this.problem});

  ScanState copyWith({bool? scanning, List<FoundBox>? boxes, ScanProblem? problem, bool clearProblem = false}) => ScanState(
        scanning: scanning ?? this.scanning,
        boxes: boxes ?? this.boxes,
        problem: clearProblem ? null : (problem ?? this.problem),
      );
}

final scannerProvider = NotifierProvider.autoDispose<Scanner, ScanState>(Scanner.new);

class Scanner extends AutoDisposeNotifier<ScanState> {
  StreamSubscription<BleDevice>? _scanSub;
  StreamSubscription<AvailabilityState>? _availabilitySub;
  final Map<String, FoundBox> _found = {};
  bool _disposed = false;

  @override
  ScanState build() {
    ref.onDispose(() {
      _disposed = true;
      _scanSub?.cancel();
      _availabilitySub?.cancel();
      unawaited(_stopScan());
    });
    return const ScanState();
  }

  /// Ekran mógł zniknąć w trakcie czekania (np. po połączeniu) – wtedy nic nie zmieniamy.
  void _update(ScanState Function(ScanState current) change) {
    if (!_disposed) state = change(state);
  }

  Future<void> start() async {
    if (_disposed) return;
    _availabilitySub ??= UniversalBle.availabilityStream.listen(_onAvailability);
    try {
      if (!await UniversalBle.hasPermissions()) {
        await UniversalBle.requestPermissions();
      }
    } catch (e) {
      debugPrint('aacbox: brak zgody na Bluetooth: $e');
      _update((s) => s.copyWith(scanning: false, problem: ScanProblem.permission));
      return;
    }

    var availability = await UniversalBle.getBluetoothAvailabilityState();
    if (availability == AvailabilityState.unknown || availability == AvailabilityState.resetting) {
      // iOS zgłasza stan Bluetooth chwilę po starcie.
      final initial = availability;
      availability = await UniversalBle.availabilityStream
          .firstWhere((s) => s != AvailabilityState.unknown && s != AvailabilityState.resetting)
          .timeout(const Duration(seconds: 3), onTimeout: () => initial);
    }
    final problem = _problemFor(availability);
    if (problem != null) {
      _update((s) => s.copyWith(scanning: false, problem: problem));
      return;
    }

    _scanSub ??= UniversalBle.scanStream.listen(_onDevice);
    try {
      await UniversalBle.startScan(
        scanFilter: ScanFilter(withServices: [BoxUuids.service]),
        platformConfig: PlatformConfig(
          android: AndroidOptions(
            legacy: true, // ESP32 ogłasza się klasycznie (BLE 4)
            scanMode: AndroidScanMode.lowLatency,
            requestLocationPermission: false,
          ),
        ),
      );
      _update((s) => s.copyWith(scanning: true, clearProblem: true));
    } catch (e) {
      debugPrint('aacbox: skanowanie nieudane: $e');
      _update((s) => s.copyWith(scanning: false, problem: ScanProblem.failed));
    }
  }

  Future<void> stop() async {
    await _stopScan();
    _update((s) => s.copyWith(scanning: false));
  }

  Future<void> _stopScan() async {
    try {
      await UniversalBle.stopScan();
    } catch (_) {}
  }

  ScanProblem? _problemFor(AvailabilityState availability) {
    switch (availability) {
      case AvailabilityState.poweredOn:
        return null;
      case AvailabilityState.poweredOff:
        return ScanProblem.bluetoothOff;
      case AvailabilityState.unauthorized:
        return ScanProblem.permission;
      case AvailabilityState.unsupported:
        return ScanProblem.unsupported;
      case AvailabilityState.unknown:
      case AvailabilityState.resetting:
        return ScanProblem.bluetoothOff;
    }
  }

  void _onAvailability(AvailabilityState availability) {
    final problem = _problemFor(availability);
    if (problem == null && state.problem == ScanProblem.bluetoothOff) {
      unawaited(start()); // Bluetooth włączony – szukamy od razu
    } else if (problem == ScanProblem.bluetoothOff) {
      _update((s) => s.copyWith(scanning: false, problem: problem));
    }
  }

  void _onDevice(BleDevice device) {
    final settings = ref.read(localSettingsProvider);
    final name = device.name;
    _found[device.deviceId] = FoundBox(
      deviceId: device.deviceId,
      advertisedName: (name == null || name.isEmpty) ? 'AACBox' : name,
      savedName: settings.boxName(device.deviceId),
      rssi: device.rssi,
    );
    final list = _found.values.toList()..sort((a, b) => (b.rssi ?? -127).compareTo(a.rssi ?? -127));
    _update((s) => s.copyWith(boxes: list));
  }
}
