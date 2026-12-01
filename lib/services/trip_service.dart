import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';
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

  // ── Stream ──
  final _stateController = StreamController<TripState>.broadcast();
  Stream<TripState> get tripStream => _stateController.stream;

  // ── Dahili state ──
  TripState _state = TripState.initial();
  TripState get currentState => _state;

  StreamSubscription<Position>? _positionSub;
  StreamSubscription<UserAccelerometerEvent>? _accelerometerSub;
  Timer? _timer;

  Position? _lastPosition;
  DateTime? _lastGpsTime;
  double _currentAccelMagnitude = 0.0;
  double _prevSmoothedSpeedKmh = 0.0; // DFCO / turbo hesabı için
  Vehicle? _vehicle;

  // Hız yumuşatma için Queue
  final Queue<double> _speedQueue = Queue<double>();
  static const int _speedQueueMaxLen = 3;

  bool get isActive => _state.isActive;

  // ---------------------------------------------------------------------------
  // Konum İzin & Foreground Task Kontrolü
  // ---------------------------------------------------------------------------

  Future<bool> _ensureLocationPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return false;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return false;
    }
    if (permission == LocationPermission.deniedForever) return false;

    return true;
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

  // ---------------------------------------------------------------------------
  // Sürüş Başlat / Durdur
  // ---------------------------------------------------------------------------

  Future<void> startTrip(Vehicle vehicle) async {
    if (_state.isActive) return;

    final hasPermission = await _ensureLocationPermission();
    if (!hasPermission) {
      throw Exception('Konum izni verilmedi');
    }

    // Wakelock aktif et
    WakelockPlus.enable();

    // Foreground service başlat
    _initForegroundTask();
    if (await FlutterForegroundTask.isRunningService == false) {
      await FlutterForegroundTask.startService(
        notificationTitle: '${vehicle.name} | Sürüş Aktif',
        notificationText: 'GPS bekleniyor...',
      );
    }

    final fuelPrice = await _fuelPriceService.getDieselPrice();

    _vehicle = vehicle;
    _lastPosition = null;
    _lastGpsTime = DateTime.now();
    _currentAccelMagnitude = 0.0;
    _prevSmoothedSpeedKmh = 0.0;
    _speedQueue.clear();

    _state = TripState(
      isActive: true,
      startTime: DateTime.now(),
      fuelPricePerLiter: fuelPrice,
    );
    _stateController.add(_state);

    // ── GPS konum stream'i ──
    _positionSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
      ),
    ).listen(_handlePosition, onError: (_) {});

    // ── İvmeölçer stream'i ──
    _accelerometerSub = userAccelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 100),
    ).listen(_handleAccelerometer, onError: (_) {});

    // ── Geçen süre zamanlayıcısı ──
    _timer = Timer.periodic(const Duration(seconds: 1), _handleTick);
  }

  Future<TripState> stopTrip() async {
    await _positionSub?.cancel();
    await _accelerometerSub?.cancel();
    _timer?.cancel();
    WakelockPlus.disable();

    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }

    final finalState = _state.copyWith(isActive: false);

    // Veritabanına kaydet
    if (_vehicle != null) {
      final tripMap = {
        'startTime': finalState.startTime?.toIso8601String(),
        'endTime': DateTime.now().toIso8601String(),
        'distanceKm': finalState.distanceKm,
        'fuelConsumedLiters': finalState.totalFuelUsedLiters,
        'totalCostTry': finalState.totalCostTry,
        'avgSpeedKmh': finalState.distanceKm > 0
            ? (finalState.distanceKm / (finalState.elapsedSeconds / 3600))
            : 0.0,
        'maxSpeedKmh': 0.0, // max hızı state'e koymamıştık, default 0
        'vehicleName': _vehicle!.name,
      };
      await _databaseService.insertTrip(tripMap);
    }

    _state = TripState.initial();
    _lastPosition = null;
    _lastGpsTime = null;
    _vehicle = null;
    _stateController.add(_state);

    return finalState;
  }

  // ---------------------------------------------------------------------------
  // Stream Dinleyicileri
  // ---------------------------------------------------------------------------

  void _handlePosition(Position position) {
    if (!isActive || _vehicle == null) return;
    
    // Doğruluğu 25m'den kötü ise yoksay
    if (position.accuracy > 25.0) return;

    final now = DateTime.now();

    if (_lastPosition == null) {
      _lastPosition = position;
      _lastGpsTime = now;
      return;
    }

    final distanceMeters = Geolocator.distanceBetween(
      _lastPosition!.latitude,
      _lastPosition!.longitude,
      position.latitude,
      position.longitude,
    );

    // GPS sıçramaları anomalisi
    if (distanceMeters > 500) {
      _lastPosition = position;
      _lastGpsTime = now;
      return;
    }

    final deltaSeconds = max(0.1, now.difference(_lastGpsTime!).inMilliseconds / 1000.0);
    final distanceKm = distanceMeters / 1000.0;
    
    double rawSpeed = (position.speed >= 0) ? position.speed * 3.6 : 0.0;
    
    // Hız yumuşatma
    _speedQueue.addLast(rawSpeed);
    if (_speedQueue.length > _speedQueueMaxLen) {
      _speedQueue.removeFirst();
    }
    double smoothedSpeed = _speedQueue.reduce((a, b) => a + b) / _speedQueue.length;
    
    final dashboardSpeed = smoothedSpeed * 1.05; // %5 tolerans
    final newDistance = _state.distanceKm + distanceKm;

    // Yeni fizik motoru: prevSpeed + Δt tabanlı hesap
    final fuelUsed = TripCalculationService.calculateStepConsumption(
      speedKmh: smoothedSpeed,
      prevSpeedKmh: _prevSmoothedSpeedKmh,
      deltaSeconds: deltaSeconds,
      baseConsumption: _vehicle!.baseFuelConsumption,
      fuelType: _vehicle!.fuelType,
      distanceKm: newDistance,
    );

    // Anlık L/100km — rölantide null (UI için)
    final instantRaw = TripCalculationService.instantDisplayConsumption(
      speedKmh: smoothedSpeed,
      prevSpeedKmh: _prevSmoothedSpeedKmh,
      deltaSeconds: deltaSeconds,
      baseConsumption: _vehicle!.baseFuelConsumption,
      fuelType: _vehicle!.fuelType,
      distanceKm: newDistance,
      distanceStepKm: distanceKm,
      fuelStepLiters: fuelUsed,
    );
    // null → rölanti → önceki değeri koru
    final instantConsL100 = instantRaw ?? _state.instantConsumption;

    final newTotalFuel = _state.totalFuelUsedLiters + fuelUsed;
    final newTotalCost = newTotalFuel * _state.fuelPricePerLiter;
    // Guard: only compute ₺/100km once we have ≥ 100 m of data to avoid
    // astronomical values when dividing by a near-zero distance at trip start.
    final newCostPer100Km = newDistance >= 0.1 ? (newTotalCost / newDistance) * 100.0 : 0.0;

    _prevSmoothedSpeedKmh = smoothedSpeed; // Bir sonraki tick için sakla

    _state = _state.copyWith(
      distanceKm: newDistance,
      currentSpeedKmh: smoothedSpeed,
      dashboardSpeedKmh: dashboardSpeed,
      instantConsumption: instantConsL100,
      totalFuelUsedLiters: newTotalFuel,
      totalCostTry: newTotalCost,
      costPer100Km: newCostPer100Km,
      accelerationFactor: TripCalculationService.accelerationFactor(_currentAccelMagnitude),
      isGpsLost: false,
      latitude: position.latitude,
      longitude: position.longitude,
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
    bool isGpsLost = false;

    double fuelUsed = 0.0;
    double newDistance = _state.distanceKm;

    // Rölanti ve GPS Kaybı hesabı
    if (_lastGpsTime != null) {
      final secondsSinceLastGps = now.difference(_lastGpsTime!).inSeconds;

      if (secondsSinceLastGps > 8) { // Timeout eşiği 8 saniyeye çıktı
        isGpsLost = true;
      }
      
      // Rölanti veya GPS kayıpsa: idle tüketim hesabı
      if (isGpsLost || _state.currentSpeedKmh < 1.5) {
        fuelUsed = TripCalculationService.idleConsumptionForTick(1.0);
      }
    }

    final newTotalFuel = _state.totalFuelUsedLiters + fuelUsed;
    final newTotalCost = newTotalFuel * _state.fuelPricePerLiter;
    // Same guard as in _handlePosition — gate on 100 m minimum.
    final newCostPer100Km = newDistance >= 0.1 ? (newTotalCost / newDistance) * 100.0 : 0.0;

    _state = _state.copyWith(
      elapsedSeconds: now.difference(_state.startTime!).inSeconds,
      isGpsLost: isGpsLost,
      totalFuelUsedLiters: newTotalFuel,
      totalCostTry: newTotalCost,
      costPer100Km: newCostPer100Km,
    );

    _stateController.add(_state);
    _updateNotification();
  }

  // ---------------------------------------------------------------------------
  // YARDIMCI METOTLAR
  // ---------------------------------------------------------------------------

  void _updateNotification() {
    if (!isActive) return;
    final title = '${_vehicle?.name ?? "Araç"} | ${_state.dashboardSpeedKmh.toStringAsFixed(0)} km/s';
    final text = 'Harcanan: ${_state.totalCostTry.toStringAsFixed(2)} ₺ | Mesafe: ${_state.distanceKm.toStringAsFixed(1)} km';
    FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
  }

  Future<void> _checkSpeedLimit(double lat, double lon, double speedKmh) async {
    final speedLimit = await _speedLimitService.getSpeedLimit(lat, lon);
    
    SpeedLimitStatus newStatus = SpeedLimitStatus.unknown;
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

  void _handleAccelerometer(UserAccelerometerEvent event) {
    _currentAccelMagnitude = sqrt(
      event.x * event.x + event.y * event.y + event.z * event.z,
    );
  }

  void dispose() {
    _positionSub?.cancel();
    _accelerometerSub?.cancel();
    _timer?.cancel();
    _stateController.close();
  }
}
