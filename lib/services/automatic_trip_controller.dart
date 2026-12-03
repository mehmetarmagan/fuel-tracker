import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../models/vehicle_model.dart';
import 'bluetooth_service.dart';

class AutomaticTripController {
  AutomaticTripController(this._bluetoothService);

  final BluetoothService _bluetoothService;
  StreamSubscription<Position>? _positionSubscription;
  StreamSubscription<bool>? _bluetoothSubscription;
  Timer? _timer;
  Vehicle? _vehicle;
  Future<void> Function()? _startTrip;
  Future<void> Function()? _stopTrip;
  void Function(Object error)? _onError;
  bool _enabled = false;
  bool _speedTriggerEnabled = false;
  bool _bluetoothTriggerEnabled = false;
  bool _tripIsActive = false;
  bool _operationPending = false;
  double _lastSpeedKmh = 0;
  DateTime? _lastPositionAt;
  DateTime? _aboveThresholdSince;
  DateTime? _belowThresholdSince;

  Future<void> configure({
    required bool enabled,
    required bool speedTriggerEnabled,
    required bool bluetoothTriggerEnabled,
    required bool tripIsActive,
    required Vehicle? vehicle,
    required Future<void> Function() startTrip,
    required Future<void> Function() stopTrip,
    required void Function(Object error) onError,
  }) async {
    final changed =
        _enabled != enabled ||
        _speedTriggerEnabled != speedTriggerEnabled ||
        _bluetoothTriggerEnabled != bluetoothTriggerEnabled ||
        _vehicle?.bluetoothDeviceName != vehicle?.bluetoothDeviceName;
    _enabled = enabled;
    _speedTriggerEnabled = speedTriggerEnabled;
    _bluetoothTriggerEnabled = bluetoothTriggerEnabled;
    _tripIsActive = tripIsActive;
    _vehicle = vehicle;
    _startTrip = startTrip;
    _stopTrip = stopTrip;
    _onError = onError;

    if (!enabled) {
      await _stopWatching();
      return;
    }

    if (changed) {
      await _stopWatching();
      if (bluetoothTriggerEnabled && vehicle != null) {
        _bluetoothSubscription = _bluetoothService
            .connectionStream(vehicle.bluetoothDeviceName)
            .listen(
              _handleBluetoothConnection,
              onError: (Object error) => _onError?.call(error),
            );
      }
      if (speedTriggerEnabled) _startSpeedMonitoring();
    }
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _checkSpeed());
  }

  void _startSpeedMonitoring() {
    final LocationSettings locationSettings =
        defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 1),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'Otomatik sürüş algılama',
              notificationText: 'Sürüş başlangıcı için hız izleniyor.',
              enableWakeLock: false,
              setOngoing: true,
            ),
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.best,
            distanceFilter: 0,
          );
    _positionSubscription =
        Geolocator.getPositionStream(locationSettings: locationSettings)
            .listen((position) {
              if (!position.speed.isFinite || position.speed < 0) return;
              _lastSpeedKmh = position.speed * 3.6;
              _lastPositionAt = DateTime.now();
              _checkSpeed();
            }, onError: (Object error) => _onError?.call(error));
  }

  void _handleBluetoothConnection(bool connected) {
    if (!_enabled || !_bluetoothTriggerEnabled || _operationPending) return;
    if (connected && !_tripIsActive) {
      unawaited(_runOperation(start: true));
    } else if (!connected && _tripIsActive) {
      unawaited(_runOperation(start: false));
    }
  }

  void _checkSpeed() {
    if (!_enabled || !_speedTriggerEnabled || _operationPending) return;
    final now = DateTime.now();
    final hasFreshPosition =
        _lastPositionAt != null &&
        now.difference(_lastPositionAt!) <= const Duration(seconds: 15);
    final speed = hasFreshPosition ? _lastSpeedKmh : 0.0;

    if (speed > 20) {
      _aboveThresholdSince ??= now;
      _belowThresholdSince = null;
      if (!_tripIsActive &&
          now.difference(_aboveThresholdSince!) >=
              const Duration(seconds: 15)) {
        unawaited(_runOperation(start: true));
      }
      return;
    }

    _aboveThresholdSince = null;
    if (speed < 2.5 && _tripIsActive) {
      _belowThresholdSince ??= now;
      if (now.difference(_belowThresholdSince!) >= const Duration(minutes: 3)) {
        unawaited(_runOperation(start: false));
      }
    } else {
      _belowThresholdSince = null;
    }
  }

  Future<void> _runOperation({required bool start}) async {
    if (_operationPending) return;
    _operationPending = true;
    try {
      if (start) {
        await _startTrip?.call();
        _tripIsActive = true;
      } else {
        await _stopTrip?.call();
        _tripIsActive = false;
      }
      _aboveThresholdSince = null;
      _belowThresholdSince = null;
    } catch (error) {
      debugPrint('Automatic trip action failed: $error');
      _onError?.call(error);
    } finally {
      _operationPending = false;
    }
  }

  Future<void> _stopWatching() async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    await _bluetoothSubscription?.cancel();
    _bluetoothSubscription = null;
    _timer?.cancel();
    _timer = null;
    _lastSpeedKmh = 0;
    _lastPositionAt = null;
    _aboveThresholdSince = null;
    _belowThresholdSince = null;
  }

  Future<void> dispose() => _stopWatching();
}
