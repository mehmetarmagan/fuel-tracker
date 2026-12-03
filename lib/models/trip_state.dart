/// Aktif sürüş oturumunun anlık durumunu tutan immutable model.
class TripState {
  final bool isActive;
  final DateTime? startTime;
  final int elapsedSeconds;
  final double distanceKm;
  final double currentSpeedKmh;
  final double dashboardSpeedKmh;
  final double instantConsumption;
  final double totalFuelUsedLiters;
  final double accelerationFactor;
  final bool isGpsLost;
  final int? currentSpeedLimit;
  final SpeedLimitStatus speedLimitStatus;
  final double? latitude;
  final double? longitude;
  final double headingDegrees;
  final double totalCostTry;
  final double fuelPricePerLiter;
  final double costPer100Km;
  final bool isLongTripMode;
  final double cityFuelConsumption;
  final double highwayFuelConsumption;
  final bool courierModeEnabled;
  final int deliveredPackages;
  final double cityModeSeconds;
  final double highwayModeSeconds;

  const TripState({
    required this.isActive,
    this.startTime,
    this.elapsedSeconds = 0,
    this.distanceKm = 0.0,
    this.currentSpeedKmh = 0.0,
    this.dashboardSpeedKmh = 0.0,
    this.instantConsumption = 0.0,
    this.totalFuelUsedLiters = 0.0,
    this.accelerationFactor = 1.0,
    this.isGpsLost = false,
    this.currentSpeedLimit,
    this.speedLimitStatus = SpeedLimitStatus.unknown,
    this.latitude,
    this.longitude,
    this.headingDegrees = 0.0,
    this.totalCostTry = 0.0,
    this.fuelPricePerLiter = 0.0,
    this.costPer100Km = 0.0,
    this.isLongTripMode = false,
    this.cityFuelConsumption = 0.0,
    this.highwayFuelConsumption = 0.0,
    this.courierModeEnabled = false,
    this.deliveredPackages = 0,
    this.cityModeSeconds = 0.0,
    this.highwayModeSeconds = 0.0,
  });

  /// Sürüş başlamadan önceki varsayılan durum.
  factory TripState.initial() => const TripState(isActive: false);

  TripState copyWith({
    bool? isActive,
    DateTime? startTime,
    int? elapsedSeconds,
    double? distanceKm,
    double? currentSpeedKmh,
    double? dashboardSpeedKmh,
    double? instantConsumption,
    double? totalFuelUsedLiters,
    double? accelerationFactor,
    bool? isGpsLost,
    int? currentSpeedLimit,
    SpeedLimitStatus? speedLimitStatus,
    double? latitude,
    double? longitude,
    double? headingDegrees,
    double? totalCostTry,
    double? fuelPricePerLiter,
    double? costPer100Km,
    bool? isLongTripMode,
    double? cityFuelConsumption,
    double? highwayFuelConsumption,
    bool? courierModeEnabled,
    int? deliveredPackages,
    double? cityModeSeconds,
    double? highwayModeSeconds,
  }) {
    return TripState(
      isActive: isActive ?? this.isActive,
      startTime: startTime ?? this.startTime,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      distanceKm: distanceKm ?? this.distanceKm,
      currentSpeedKmh: currentSpeedKmh ?? this.currentSpeedKmh,
      dashboardSpeedKmh: dashboardSpeedKmh ?? this.dashboardSpeedKmh,
      instantConsumption: instantConsumption ?? this.instantConsumption,
      totalFuelUsedLiters: totalFuelUsedLiters ?? this.totalFuelUsedLiters,
      accelerationFactor: accelerationFactor ?? this.accelerationFactor,
      isGpsLost: isGpsLost ?? this.isGpsLost,
      currentSpeedLimit: currentSpeedLimit ?? this.currentSpeedLimit,
      speedLimitStatus: speedLimitStatus ?? this.speedLimitStatus,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      headingDegrees: headingDegrees ?? this.headingDegrees,
      totalCostTry: totalCostTry ?? this.totalCostTry,
      fuelPricePerLiter: fuelPricePerLiter ?? this.fuelPricePerLiter,
      costPer100Km: costPer100Km ?? this.costPer100Km,
      isLongTripMode: isLongTripMode ?? this.isLongTripMode,
      cityFuelConsumption: cityFuelConsumption ?? this.cityFuelConsumption,
      highwayFuelConsumption:
          highwayFuelConsumption ?? this.highwayFuelConsumption,
      courierModeEnabled: courierModeEnabled ?? this.courierModeEnabled,
      deliveredPackages: deliveredPackages ?? this.deliveredPackages,
      cityModeSeconds: cityModeSeconds ?? this.cityModeSeconds,
      highwayModeSeconds: highwayModeSeconds ?? this.highwayModeSeconds,
    );
  }

  /// Geçen süreyi okunabilir formatta döndürür (ör. "12dk 45sn").
  String get formattedElapsedTime {
    final h = elapsedSeconds ~/ 3600;
    final m = (elapsedSeconds % 3600) ~/ 60;
    final s = elapsedSeconds % 60;
    if (h > 0) {
      return '${h}s ${m.toString().padLeft(2, '0')}dk '
          '${s.toString().padLeft(2, '0')}sn';
    }
    return '${m}dk ${s.toString().padLeft(2, '0')}sn';
  }

  /// Ortalama tüketim (L/100km). Mesafe 0 ise anlık tüketimi döndürür.
  double get averageConsumption {
    if (distanceKm <= 0) return instantConsumption;
    return (totalFuelUsedLiters / distanceKm) * 100;
  }
}

/// Yasal hız sınırına göre anlık durum.
enum SpeedLimitStatus { safe, toleranceZone, dangerZone, unknown }
