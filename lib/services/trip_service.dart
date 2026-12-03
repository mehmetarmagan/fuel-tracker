import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/trip_state.dart';
import '../models/vehicle_model.dart';
import 'database_service.dart';
import 'fuel_price_service.dart';
import 'speed_limit_service.dart';
import 'trip_calculation_service.dart';

/// Sürüş oturumu yönetim servisi.
class TripService {
  final SpeedLimitService _speedLimitService;
  final FuelPriceService _fuelPriceService;
  final DatabaseService _databaseService;

  TripService(
    this._speedLimitService,
    this._fuelPriceService,
    this._databaseService,
  );

  final _stateController = StreamController<TripState>.broadcast();
  Stream<TripState> get tripStream => _stateController.stream;

  TripState _state = TripState.initial();
  TripState get currentState => _state;

  StreamSubscription<Position>? _positionSub;
  Timer? _timer;

  Position? _lastPosition;
  Position? _tripStartPosition;
  DateTime? _lastGpsTime;
  DateTime? _lastFuelTickAt;
  int _highSpeedDurationSeconds = 0;
  double _maxSpeedKmh = 0.0;
  double _prevSmoothedSpeedKmh = 0.0;
  double _prevFuelSpeedKmh = 0.0;
  Vehicle? _vehicle;
  bool _courierModeEnabled = false;
  int _deliveredPackages = 0;
  double _cityModeSeconds = 0.0;
  double _highwayModeSeconds = 0.0;

  final Queue<double> _accelerationSamples = Queue<double>();
  static const int _accelerationSampleCount = 3;
  static const double _longTripDistanceThresholdKm = 25.0;
  static const double _longTripStartDistanceThresholdKm = 20.0;
  static const double _longTripSpeedThresholdKmh = 80.0;
  static const int _longTripSustainedSpeedSeconds = 10 * 60;

  bool get isActive => _state.isActive;

  void setCourierModeEnabled(bool enabled) {
    _courierModeEnabled = enabled;
    if (_state.isActive) {
      _state = _state.copyWith(courierModeEnabled: enabled);
      _stateController.add(_state);
    }
  }

  void addDeliveredPackage() {
    if (!_state.isActive || !_courierModeEnabled) return;
    _deliveredPackages++;
    _state = _state.copyWith(deliveredPackages: _deliveredPackages);
    _stateController.add(_state);
  }

  Future<bool> _ensureLocationPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return false;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return false;
    }
    return permission != LocationPermission.deniedForever;
  }

  void _initForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'fuel_tracker_service',
        channelName: 'Sürüş Telemetrisi',
        channelDescription: 'Arka planda konum ve sürüş bilgilerini izler.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: true,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(1000),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  Future<void> startTrip(Vehicle vehicle) async {
    if (_state.isActive) return;

    if (!await _ensureLocationPermission()) {
      throw Exception('Konum izni verilmedi');
    }

    await WakelockPlus.enable();
    _initForegroundTask();
    if (!await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.startService(
        notificationTitle: '${vehicle.name} | Sürüş Aktif',
        notificationText: 'GPS bekleniyor...',
      );
    }

    final priceQuote = await _fuelPriceService.getPriceQuote(
      fuelType: vehicle.fuelType,
    );
    final quotedFuelPrice = priceQuote.price ?? 0.0;
    final fuelPrice = quotedFuelPrice.isFinite && quotedFuelPrice > 0
        ? quotedFuelPrice
        : 0.0;

    _vehicle = vehicle;
    _lastPosition = null;
    _tripStartPosition = null;
    _lastGpsTime = null;
    _lastFuelTickAt = null;
    _highSpeedDurationSeconds = 0;
    _maxSpeedKmh = 0.0;
    _deliveredPackages = 0;
    _cityModeSeconds = 0.0;
    _highwayModeSeconds = 0.0;
    _prevSmoothedSpeedKmh = 0.0;
    _prevFuelSpeedKmh = 0.0;
    _accelerationSamples.clear();

    final tripStartTime = DateTime.now();
    _state = TripState(
      isActive: true,
      startTime: tripStartTime,
      fuelPricePerLiter: fuelPrice,
      cityFuelConsumption: vehicle.cityConsumption,
      highwayFuelConsumption: vehicle.highwayConsumption,
      courierModeEnabled: _courierModeEnabled,
      deliveredPackages: _deliveredPackages,
    );
    _lastFuelTickAt = tripStartTime;
    _stateController.add(_state);

    _positionSub =
        Geolocator.getPositionStream(
          locationSettings: defaultTargetPlatform == TargetPlatform.android
              ? AndroidSettings(
                  accuracy: LocationAccuracy.bestForNavigation,
                  distanceFilter: 0,
                  intervalDuration: const Duration(seconds: 1),
                )
              : const LocationSettings(
                  accuracy: LocationAccuracy.bestForNavigation,
                  distanceFilter: 0,
                ),
        ).listen(
          _handlePosition,
          onError: (Object error) {
            debugPrint('GPS stream failed: $error');
          },
        );

    _lastFuelTickAt = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), _handleTick);
  }

  Future<TripState> stopTrip() async {
    await _positionSub?.cancel();
    _positionSub = null;
    _timer?.cancel();
    _timer = null;
    await WakelockPlus.disable();

    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }

    final finalState = _state.copyWith(isActive: false);
    final vehicle = _vehicle;
    if (vehicle != null) {
      final elapsedSeconds = finalState.elapsedSeconds;
      final tripMap = {
        'startTime': finalState.startTime?.toIso8601String(),
        'endTime': DateTime.now().toIso8601String(),
        'distanceKm': finalState.distanceKm,
        'fuelConsumedLiters': finalState.totalFuelUsedLiters,
        'totalCostTry': finalState.totalCostTry,
        'avgSpeedKmh': finalState.distanceKm > 0 && elapsedSeconds > 0
            ? finalState.distanceKm / (elapsedSeconds / 3600)
            : 0.0,
        'maxSpeedKmh': _maxSpeedKmh,
        'vehicleName': vehicle.name,
        'cityModeSeconds': finalState.cityModeSeconds,
        'highwayModeSeconds': finalState.highwayModeSeconds,
        'courierMode': finalState.courierModeEnabled ? 1 : 0,
        'deliveredPackages': finalState.deliveredPackages,
      };
      await _databaseService.insertTrip(tripMap);
    }

    _state = TripState.initial();
    _lastPosition = null;
    _tripStartPosition = null;
    _lastGpsTime = null;
    _lastFuelTickAt = null;
    _highSpeedDurationSeconds = 0;
    _maxSpeedKmh = 0.0;
    _deliveredPackages = 0;
    _cityModeSeconds = 0.0;
    _highwayModeSeconds = 0.0;
    _prevSmoothedSpeedKmh = 0.0;
    _prevFuelSpeedKmh = 0.0;
    _vehicle = null;
    _accelerationSamples.clear();
    _stateController.add(_state);
    return finalState;
  }

  void _handlePosition(Position position) {
    if (!isActive ||
        _vehicle == null ||
        !position.latitude.isFinite ||
        !position.longitude.isFinite ||
        position.latitude < -90 ||
        position.latitude > 90 ||
        position.longitude < -180 ||
        position.longitude > 180 ||
        !position.accuracy.isFinite ||
        position.accuracy < 0 ||
        position.accuracy > 15.0) {
      return;
    }

    final now = DateTime.now();
    if (_lastPosition == null) {
      _lastPosition = position;
      _tripStartPosition = position;
      _lastGpsTime = now;
      final initialSpeedKmh = position.speed.isFinite && position.speed >= 0
          ? position.speed * 3.6
          : 0.0;
      final safeInitialSpeedKmh =
          initialSpeedKmh.isFinite && initialSpeedKmh >= 2.5
          ? initialSpeedKmh
          : 0.0;
      _prevSmoothedSpeedKmh = safeInitialSpeedKmh;
      _prevFuelSpeedKmh = safeInitialSpeedKmh;
      _state = _state.copyWith(
        latitude: position.latitude,
        longitude: position.longitude,
        headingDegrees: position.heading.isFinite ? position.heading : 0.0,
        currentSpeedKmh: safeInitialSpeedKmh,
        dashboardSpeedKmh: safeInitialSpeedKmh == 0
            ? 0.0
            : safeInitialSpeedKmh * 1.02,
        isGpsLost: false,
      );
      _stateController.add(_state);
      _updateNotification();
      _checkSpeedLimit(position.latitude, position.longitude, 0.0);
      return;
    }

    final lastPosition = _lastPosition!;
    final rawDistanceMeters = Geolocator.distanceBetween(
      lastPosition.latitude,
      lastPosition.longitude,
      position.latitude,
      position.longitude,
    );

    if (rawDistanceMeters > 500) return;

    final lastGpsTime = _lastGpsTime ?? now;
    final deltaSeconds = max(
      0.1,
      now.difference(lastGpsTime).inMilliseconds / 1000.0,
    );

    var rawSpeedKmh = position.speed.isFinite && position.speed >= 0
        ? position.speed * 3.6
        : 0.0;
    if (!rawSpeedKmh.isFinite || rawSpeedKmh < 2.5) rawSpeedKmh = 0.0;

    final smoothedSpeed = rawSpeedKmh;
    if (smoothedSpeed <= 10.0) {
      _accelerationSamples.clear();
    } else {
      final acceleration =
          ((smoothedSpeed - _prevSmoothedSpeedKmh) / 3.6) / deltaSeconds;
      _accelerationSamples.addLast(acceleration);
      if (_accelerationSamples.length > _accelerationSampleCount) {
        _accelerationSamples.removeFirst();
      }
    }

    final isMoving = smoothedSpeed >= 2.5 && rawDistanceMeters >= 1.5;
    final distanceKm = isMoving ? rawDistanceMeters / 1000.0 : 0.0;
    final dashboardSpeed = smoothedSpeed == 0.0 ? 0.0 : smoothedSpeed * 1.02;
    final newDistance = _state.distanceKm + distanceKm;

    final isLongTripMode =
        _state.isLongTripMode ||
        _shouldEnterLongTripMode(newDistance, position);
    _maxSpeedKmh = max(_maxSpeedKmh, smoothedSpeed);
    _prevSmoothedSpeedKmh = smoothedSpeed;
    _state = _state.copyWith(
      distanceKm: newDistance,
      currentSpeedKmh: smoothedSpeed,
      dashboardSpeedKmh: dashboardSpeed,
      accelerationFactor: TripCalculationService.filteredAccelerationFactor(
        speedKmh: smoothedSpeed,
        accelerationSamples: _accelerationSamples,
      ),
      isGpsLost: false,
      isLongTripMode: isLongTripMode,
      latitude: position.latitude,
      longitude: position.longitude,
      headingDegrees: position.heading.isFinite ? position.heading : 0.0,
    );

    _stateController.add(_state);
    _lastPosition = position;
    _lastGpsTime = now;

    _updateNotification();
    _checkSpeedLimit(position.latitude, position.longitude, smoothedSpeed);
  }

  void _handleTick(Timer timer) {
    if (!isActive || _state.startTime == null || _vehicle == null) return;

    final now = DateTime.now();
    final isGpsLost =
        _lastGpsTime != null && now.difference(_lastGpsTime!).inSeconds > 20;
    if (isGpsLost) {
      _accelerationSamples.clear();
      _prevSmoothedSpeedKmh = 0.0;
    }
    if (!isGpsLost && _state.currentSpeedKmh >= _longTripSpeedThresholdKmh) {
      _highSpeedDurationSeconds++;
    } else {
      _highSpeedDurationSeconds = 0;
    }

    final shouldEnterLongTripMode = _shouldEnterLongTripMode(
      _state.distanceKm,
      _lastPosition,
    );
    final isLongTripMode = _state.isLongTripMode || shouldEnterLongTripMode;
    final lastFuelTick = _lastFuelTickAt ?? now;
    final elapsedFuelSeconds =
        now.difference(lastFuelTick).inMilliseconds / 1000.0;
    final deltaSeconds = elapsedFuelSeconds.isFinite && elapsedFuelSeconds > 0
        ? elapsedFuelSeconds
        : 0.0;
    _lastFuelTickAt = now;
    final speedKmh = isGpsLost ? 0.0 : _state.currentSpeedKmh;
    final fuelDistanceKm = speedKmh * deltaSeconds / 3600.0;
    final fuelBaseConsumption = isLongTripMode
        ? _vehicle!.highwayConsumption
        : _vehicle!.cityConsumption;
    final baseFuelUsed = speedKmh < 1.5
        ? TripCalculationService.idleConsumptionForTick(
            deltaSeconds,
            baseConsumption: _vehicle!.cityConsumption,
          )
        : TripCalculationService.calculateStepConsumption(
            speedKmh: speedKmh,
            prevSpeedKmh: isGpsLost ? 0.0 : _prevFuelSpeedKmh,
            deltaSeconds: deltaSeconds,
            baseConsumption: fuelBaseConsumption,
            fuelType: _vehicle!.fuelType,
            distanceKm: _state.distanceKm + fuelDistanceKm,
          );
    final courierMultiplier = _courierModeEnabled
        ? (speedKmh < 25 ? 1.18 : 1.05)
        : 1.0;
    final fuelUsed = baseFuelUsed * courierMultiplier;
    final safeFuelUsed = fuelUsed.isFinite && fuelUsed > 0 ? fuelUsed : 0.0;
    final previousTotalFuel =
        _state.totalFuelUsedLiters.isFinite && _state.totalFuelUsedLiters >= 0
        ? _state.totalFuelUsedLiters
        : 0.0;
    final newTotalFuel = previousTotalFuel + safeFuelUsed;
    final fuelPrice = _state.fuelPricePerLiter.isFinite
        ? _state.fuelPricePerLiter
        : 0.0;
    final calculatedTotalCost = newTotalFuel * fuelPrice;
    final newTotalCost = calculatedTotalCost.isFinite
        ? calculatedTotalCost
        : _state.totalCostTry;
    final calculatedCostPer100Km = _state.distanceKm >= 0.1
        ? (newTotalCost / _state.distanceKm) * 100.0
        : 0.0;
    final newCostPer100Km = calculatedCostPer100Km.isFinite
        ? calculatedCostPer100Km
        : 0.0;
    final instantConsumption = TripCalculationService.instantDisplayConsumption(
      speedKmh: speedKmh,
      prevSpeedKmh: isGpsLost ? 0.0 : _prevFuelSpeedKmh,
      deltaSeconds: deltaSeconds,
      baseConsumption: fuelBaseConsumption,
      fuelType: _vehicle!.fuelType,
      distanceKm: _state.distanceKm + fuelDistanceKm,
      distanceStepKm: fuelDistanceKm,
      fuelStepLiters: safeFuelUsed,
    );
    _prevFuelSpeedKmh = speedKmh;
    if (isLongTripMode) {
      _highwayModeSeconds += deltaSeconds;
    } else {
      _cityModeSeconds += deltaSeconds;
    }

    _state = _state.copyWith(
      elapsedSeconds: now.difference(_state.startTime!).inSeconds,
      isGpsLost: isGpsLost,
      isLongTripMode: isLongTripMode,
      currentSpeedKmh: speedKmh,
      dashboardSpeedKmh: speedKmh == 0 ? 0.0 : speedKmh * 1.02,
      instantConsumption: instantConsumption ?? 0.0,
      totalFuelUsedLiters: newTotalFuel,
      totalCostTry: newTotalCost,
      costPer100Km: newCostPer100Km,
      accelerationFactor: speedKmh <= 10
          ? 1.0
          : TripCalculationService.filteredAccelerationFactor(
              speedKmh: speedKmh,
              accelerationSamples: _accelerationSamples,
            ),
      courierModeEnabled: _courierModeEnabled,
      deliveredPackages: _deliveredPackages,
      cityModeSeconds: _cityModeSeconds,
      highwayModeSeconds: _highwayModeSeconds,
    );
    _stateController.add(_state);
    _updateNotification();
  }

  bool _shouldEnterLongTripMode(double distanceKm, Position? position) {
    return distanceKm >= _longTripDistanceThresholdKm ||
        _distanceFromTripStartKm(position) >=
            _longTripStartDistanceThresholdKm ||
        _highSpeedDurationSeconds >= _longTripSustainedSpeedSeconds;
  }

  double _distanceFromTripStartKm(Position? position) {
    final start = _tripStartPosition;
    if (start == null || position == null) return 0.0;
    return Geolocator.distanceBetween(
          start.latitude,
          start.longitude,
          position.latitude,
          position.longitude,
        ) /
        1000.0;
  }

  void _updateNotification() {
    if (!isActive) return;
    final title =
        '${_vehicle?.name ?? "Araç"} | ${_state.dashboardSpeedKmh.toStringAsFixed(0)} km/s';
    final text =
        'Harcanan: ${_state.totalCostTry.toStringAsFixed(2)} ₺ | Mesafe: ${_state.distanceKm.toStringAsFixed(1)} km';
    FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
  }

  Future<void> _checkSpeedLimit(double lat, double lon, double speedKmh) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!(preferences.getBool('speed_limit_alerts_enabled') ?? true)) return;
    } catch (error) {
      debugPrint('Could not read speed-limit preference: $error');
    }
    final speedLimit = await _speedLimitService.getSpeedLimit(lat, lon);

    var newStatus = SpeedLimitStatus.unknown;
    if (speedLimit != null) {
      if (speedKmh <= speedLimit) {
        newStatus = SpeedLimitStatus.safe;
      } else if (speedKmh <= speedLimit * 1.10) {
        newStatus = SpeedLimitStatus.toleranceZone;
      } else {
        newStatus = SpeedLimitStatus.dangerZone;
      }
    }

    if (newStatus == SpeedLimitStatus.dangerZone &&
        _state.speedLimitStatus != SpeedLimitStatus.dangerZone) {
      HapticFeedback.heavyImpact();
    }

    if (_state.isActive) {
      _state = _state.copyWith(
        currentSpeedLimit: speedLimit,
        speedLimitStatus: newStatus,
      );
      _stateController.add(_state);
    }
  }

  void dispose() {
    _positionSub?.cancel();
    _timer?.cancel();
    _stateController.close();
  }
}
