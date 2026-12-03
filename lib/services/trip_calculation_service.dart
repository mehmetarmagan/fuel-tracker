import 'dart:math';

/// Araç baz tüketimini GPS hız/ivme ile gerçek zamanlı tüketim tahminine çevirir.
///
/// Tüm metotlar saf (pure) fonksiyondur — I/O veya state yoktur.
class TripCalculationService {
  TripCalculationService._();

  // ---------------------------------------------------------------------------
  // Araçtan bağımsız fiziksel tüketim parametreleri
  // ---------------------------------------------------------------------------

  /// Rölanti tüketimi: ~0.70 L/saat → saniyeye dönüştürülmüş
  static const double _idleLitersPerSecond = 0.70 / 3600.0;

  /// DFCO devreye giren minimum hız eşiği (km/s)
  static const double _dfcoMinSpeedKmh = 20.0;

  /// DFCO devreye giren ivme eşiği (m/s²) — negatif = yavaşlama
  static const double _dfcoAccelThreshold = -0.6;

  /// Pozitif ivme için turbo tetikleme eşiği (m/s²)
  static const double _turboAccelThreshold = 0.2;

  /// Cold-start bölgesi: 0–3 km
  static const double _coldStartDistanceKm = 3.0;

  /// Cold-start başlangıç çarpanı (0 km'de)
  static const double _coldStartMultiplierMax = 1.25;

  // ---------------------------------------------------------------------------
  // Ana hesaplama: tek GPS tick'i için harcanan litre
  // ---------------------------------------------------------------------------

  /// Bir GPS güncellemesinde harcanan yakıtı hesaplar.
  ///
  /// Parametreler:
  ///   [speedKmh]        — yumuşatılmış GPS hızı
  ///   [prevSpeedKmh]    — bir önceki tick'teki hız (Δv hesabı için)
  ///   [deltaSeconds]    — geçen süre (saniye)
  ///   [baseConsumption] — fabrika kataloğu L/100km
  ///   [fuelType]        — 'Dizel' / 'Benzin' / 'LPG'
  ///   [distanceKm]      — kümülatif mesafe (cold-start için)
  ///
  /// Dönüş: Bu adımda harcanan litre (≥ 0)
  static double calculateStepConsumption({
    required double speedKmh,
    required double prevSpeedKmh,
    required double deltaSeconds,
    required double baseConsumption,
    required String fuelType,
    required double distanceKm,
  }) {
    if (!deltaSeconds.isFinite ||
        deltaSeconds <= 0 ||
        !speedKmh.isFinite ||
        speedKmh < 0 ||
        !prevSpeedKmh.isFinite ||
        !baseConsumption.isFinite ||
        baseConsumption <= 0 ||
        !distanceKm.isFinite ||
        distanceKm < 0) {
      return 0.0;
    }

    // 1. Rölanti: hız < 1.5 km/s → yalnızca rölanti tüketimi
    if (speedKmh < 1.5) {
      return _idleLitersPerSecond * deltaSeconds;
    }

    // 2. DFCO kontrolü: kompresyon yavaşlaması → enjektör tamamen kesilir
    final accelMs2 = _calcAcceleration(speedKmh, prevSpeedKmh, deltaSeconds);
    if (accelMs2 < _dfcoAccelThreshold && speedKmh > _dfcoMinSpeedKmh) {
      return 0.0; // Yakıt tam kesildi
    }

    // 3. Temel hız katsayısı
    double multiplier = _speedFactor(speedKmh, fuelType);

    // 4. Cold-start çarpanı (lineer: 1.25 → 1.0 arası 0–3 km)
    multiplier *= _coldStartFactor(distanceKm);

    // 5. Pozitif ivme (turbo/ani gaz) çarpanı
    if (accelMs2 > _turboAccelThreshold) {
      multiplier *= _accelFactor(accelMs2);
    }

    // 6. Bu adımda kat edilen mesafe (km)
    final distKmStep = (speedKmh * deltaSeconds) / 3600.0;

    // 8. Harcanan litre = (baz × çarpan / 100) × mesafe
    final fuelUsed = (baseConsumption * multiplier / 100.0) * distKmStep;
    return fuelUsed.isFinite && fuelUsed > 0 ? fuelUsed : 0.0;
  }

  /// Rölanti için tick-bazlı tüketim (1 saniyelik timer tick'lerinde kullan).
  ///
  /// [deltaSeconds] — geçen saniye (genellikle 1.0)
  static double idleConsumptionForTick(
    double deltaSeconds, {
    double baseConsumption = 7.0,
  }) {
    if (deltaSeconds <= 0 ||
        !deltaSeconds.isFinite ||
        baseConsumption <= 0 ||
        !baseConsumption.isFinite) {
      return 0.0;
    }
    return _idleLitersPerSecond * (baseConsumption / 7.0) * deltaSeconds;
  }

  // ---------------------------------------------------------------------------
  // Anlık gösterge değeri (L/100km) — UI'a gönderilir
  // ---------------------------------------------------------------------------

  /// Anlık L/100km değerini döndürür.
  ///
  /// Rölanti durumunda `null` döner (UI bunu "- -" olarak gösterebilir).
  /// DFCO durumunda `0.0` döner.
  static double? instantDisplayConsumption({
    required double speedKmh,
    required double prevSpeedKmh,
    required double deltaSeconds,
    required double baseConsumption,
    required String fuelType,
    required double distanceKm,
    required double distanceStepKm,
    required double fuelStepLiters,
  }) {
    if (!speedKmh.isFinite ||
        !prevSpeedKmh.isFinite ||
        !deltaSeconds.isFinite ||
        deltaSeconds <= 0 ||
        !distanceStepKm.isFinite ||
        distanceStepKm <= 0 ||
        !fuelStepLiters.isFinite ||
        fuelStepLiters < 0) {
      return null;
    }

    // Rölanti
    if (speedKmh < 1.5) return null;

    // DFCO
    final accelMs2 = _calcAcceleration(speedKmh, prevSpeedKmh, deltaSeconds);
    if (accelMs2 < _dfcoAccelThreshold && speedKmh > _dfcoMinSpeedKmh) {
      return 0.0;
    }

    if (distanceStepKm <= 0) return null;
    final consumption = (fuelStepLiters / distanceStepKm) * 100.0;
    return consumption.isFinite ? consumption : null;
  }

  // ---------------------------------------------------------------------------
  // Aerodinamik direnç ve hız bandı katsayısı
  // ---------------------------------------------------------------------------

  /// Hız ve yakıt türüne göre tüketim çarpanı; araç baz tüketimi dışarıdan gelir.
  ///
  /// - < 50 km/s: şehir içi dur-kalk etkisi
  /// - 50–100 km/s: ekonomi bandı
  /// - > 100 km/s: artan aerodinamik direnç
  static double _speedFactor(double speedKmh, String fuelType) {
    final isDiesel =
        fuelType.toLowerCase().contains('dizel') ||
        fuelType.toLowerCase().contains('diesel');

    if (speedKmh < 50) {
      return isDiesel ? 1.10 : 1.15;
    }
    if (speedKmh <= 90) {
      // Lineer interpolasyon: 50 km/s → 0.95, 90 km/s → 1.00
      return 0.95 + 0.05 * ((speedKmh - 50.0) / 40.0);
    }
    if (speedKmh <= 100) {
      // Lineer geçiş: 90 km/s → 1.00, 100 km/s → 1.05
      return 1.00 + 0.05 * ((speedKmh - 90.0) / 10.0);
    }

    // > 100 km/s: karesel aerodinamik direnç.
    // Katsayı, seçili aracın ayrı şehir dışı baz tüketimine uygulanır.
    final excess = speedKmh - 100.0;
    return 1.05 + 0.00035 * excess * excess;
  }

  // ---------------------------------------------------------------------------
  // Turbo / Pozitif İvme çarpanı
  // ---------------------------------------------------------------------------

  /// Ani gaz/turbo çarpanı — ivmeye bağlı dinamik artış.
  static double _accelFactor(double accelMs2) {
    if (accelMs2 <= _turboAccelThreshold) return 1.0;

    // 0.2–3.0 m/s² bandında: karesel büyüme
    // f(a) = 1.0 + 0.40*(a-0.2)^1.4
    final effective = accelMs2 - _turboAccelThreshold;
    final factor = 1.0 + 0.40 * pow(effective, 1.4);
    return min(factor, 3.5); // Tavan: 3.5× (yaklaşık 22 L/100km)
  }

  // ---------------------------------------------------------------------------
  // Cold-start faktörü
  // ---------------------------------------------------------------------------

  static double _coldStartFactor(double distanceKm) {
    if (distanceKm >= _coldStartDistanceKm) return 1.0;
    // 0 km → 1.25, 3 km → 1.00 (lineer)
    return _coldStartMultiplierMax -
        ((_coldStartMultiplierMax - 1.0) * (distanceKm / _coldStartDistanceKm));
  }

  // ---------------------------------------------------------------------------
  // Anlık ivme hesabı (Δv/Δt)
  // ---------------------------------------------------------------------------

  static double _calcAcceleration(
    double speedKmh,
    double prevSpeedKmh,
    double deltaSeconds,
  ) {
    if (deltaSeconds <= 0) return 0.0;
    // km/s → m/s dönüşümü: /3.6
    return ((speedKmh - prevSpeedKmh) / 3.6) / deltaSeconds;
  }

  // ---------------------------------------------------------------------------
  // Geriye dönük uyumluluk (eski imza — TripService için)
  // ---------------------------------------------------------------------------

  /// Eski `calculateFuelConsumption` imzasıyla uyumluluk.
  /// İvme parametresi artık dışarıdan çarpan olarak DEĞİL m/s² olarak alınır.
  @Deprecated('calculateStepConsumption kullanın')
  static double calculateFuelConsumption(
    double speedKmh,
    double deltaSeconds,
    double accelerationMs2,
    double baseConsumption,
    String fuelType,
    double distanceKm,
  ) {
    return calculateStepConsumption(
      speedKmh: speedKmh,
      prevSpeedKmh: speedKmh, // Δv bilgisi yok → ivme = 0 (güvenli fallback)
      deltaSeconds: deltaSeconds,
      baseConsumption: baseConsumption,
      fuelType: fuelType,
      distanceKm: distanceKm,
    );
  }

  /// Eski `accelerationFactor` imzasıyla uyumluluk.
  static double accelerationFactor(double accelerationMs2) {
    if (!accelerationMs2.isFinite || accelerationMs2 <= 0) return 1.0;
    return _accelFactor(accelerationMs2);
  }

  /// Requires sustained GPS-derived acceleration while the vehicle is moving.
  static double filteredAccelerationFactor({
    required double speedKmh,
    required Iterable<double> accelerationSamples,
    int requiredConsecutiveSamples = 3,
  }) {
    if (!speedKmh.isFinite ||
        speedKmh <= 10 ||
        requiredConsecutiveSamples < 1) {
      return 1.0;
    }

    final samples = accelerationSamples.toList(growable: false);
    if (samples.length < requiredConsecutiveSamples) return 1.0;
    final recentSamples = samples.skip(
      samples.length - requiredConsecutiveSamples,
    );
    if (recentSamples.any((sample) => !sample.isFinite || sample < 0.9)) {
      return 1.0;
    }

    final averageAcceleration =
        recentSamples.reduce((a, b) => a + b) / requiredConsecutiveSamples;
    final factor = _accelFactor(averageAcceleration);
    return factor >= 1.25 ? factor : 1.0;
  }

  /// Eski `speedFactor` imzasıyla uyumluluk.
  static double speedFactor(double speedKmh) => _speedFactor(speedKmh, 'Dizel');

  /// Eski `fuelUsedForDistance` imzasıyla uyumluluk.
  static double fuelUsedForDistance(
    double consumptionPer100km,
    double distanceKm,
  ) {
    if (distanceKm <= 0) return 0.0;
    return (consumptionPer100km / 100.0) * distanceKm;
  }
}
