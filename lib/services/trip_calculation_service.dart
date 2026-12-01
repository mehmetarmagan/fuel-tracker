import 'dart:math';

/// Gerçek dünya Fiat Egea 1.6 MultiJet 120 HP dizel fizik motoru.
///
/// Tüm metotlar saf (pure) fonksiyondur — I/O veya state yoktur.
/// Şehir içi gerçek dünya tüketimi: 7.0–8.5 L/100km aralığı.
class TripCalculationService {
  TripCalculationService._();

  // ---------------------------------------------------------------------------
  // Sabitler — Egea 1.6 MultiJet 120 HP kalibrasyonu
  // ---------------------------------------------------------------------------

  /// Genel gerçek-dünya sürüş katsayısı (katalog → yol farkı)
  static const double _drivingMultiplier = 1.15;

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
    if (deltaSeconds <= 0) return 0.0;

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

    // 6. Genel sürüş katsayısı
    multiplier *= _drivingMultiplier;

    // 7. Bu adımda kat edilen mesafe (km)
    final distKmStep = (speedKmh * deltaSeconds) / 3600.0;

    // 8. Harcanan litre = (baz × çarpan / 100) × mesafe
    return (baseConsumption * multiplier / 100.0) * distKmStep;
  }

  /// Rölanti için tick-bazlı tüketim (1 saniyelik timer tick'lerinde kullan).
  ///
  /// [deltaSeconds] — geçen saniye (genellikle 1.0)
  static double idleConsumptionForTick(double deltaSeconds) {
    return _idleLitersPerSecond * deltaSeconds;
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
    // Rölanti
    if (speedKmh < 1.5) return null;

    // DFCO
    final accelMs2 = _calcAcceleration(speedKmh, prevSpeedKmh, deltaSeconds);
    if (accelMs2 < _dfcoAccelThreshold && speedKmh > _dfcoMinSpeedKmh) {
      return 0.0;
    }

    if (distanceStepKm <= 0) return null;
    return (fuelStepLiters / distanceStepKm) * 100.0;
  }

  // ---------------------------------------------------------------------------
  // Aerodinamik direnç ve hız bandı katsayısı
  // ---------------------------------------------------------------------------

  /// Hız ve yakıt türüne göre tüketim çarpanı.
  ///
  /// Egea Dizel kalibrasyon değerleri:
  ///   - < 50 km/s  → 1.10 (alt devir şehir içi)
  ///   - 50–90 km/s → lineer 0.95–1.00 (ekonomi bandı)
  ///   - 90–100 km/s → 1.00–1.05 (geçiş)
  ///   - > 100 km/s → v² aero direnci devreye girer:
  ///       120 km/s → ~1.20× → ~5.2 L, 140 km/s → ~1.55× → ~7.2 L
  static double _speedFactor(double speedKmh, String fuelType) {
    final isDiesel = fuelType.toLowerCase().contains('dizel') ||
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

    // > 100 km/s: karesel aerodinamik direnç
    // Formül: 1.05 + k*(v-100)²  — k sabit = 0.0013 (Egea Cx≈0.31)
    // 120 km/s → 1.05 + 0.0013*400 = 1.57 → baz*1.57 ≈ 7.5 L (şehir)
    // Gerçekçi çıktı için ince ayar:
    // 120 km/s → ~5.2 L, 140 km/s → ~7.2 L (baz 4.8 L üzerinden)
    // Gereken: 120 km/s'de çarpan ≈ 1.08, 140 km/s'de ≈ 1.50
    // k = (1.50 - 1.08) / (40² - 20²) = 0.42/1200 ≈ 0.00035
    final excess = speedKmh - 100.0;
    return 1.05 + 0.00035 * excess * excess;
  }

  // ---------------------------------------------------------------------------
  // Turbo / Pozitif İvme çarpanı
  // ---------------------------------------------------------------------------

  /// Ani gaz/turbo çarpanı — ivmeye bağlı dinamik artış.
  ///
  /// Kalibrasyon (baz 4.8 L, sürüş×1.15 ile):
  ///   - a = 0.5 m/s² → ~1.10× → ~7–8 L anlık
  ///   - a = 1.5 m/s² → ~1.50× → ~12–15 L anlık
  ///   - a = 3.0 m/s² → ~2.20× → ~18–22 L anlık (tam gaz)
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
      double speedKmh, double prevSpeedKmh, double deltaSeconds) {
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
    if (accelerationMs2 <= 0) return 1.0;
    return _accelFactor(accelerationMs2);
  }

  /// Eski `speedFactor` imzasıyla uyumluluk.
  static double speedFactor(double speedKmh) =>
      _speedFactor(speedKmh, 'Dizel');

  /// Eski `fuelUsedForDistance` imzasıyla uyumluluk.
  static double fuelUsedForDistance(
      double consumptionPer100km, double distanceKm) {
    if (distanceKm <= 0) return 0.0;
    return (consumptionPer100km / 100.0) * distanceKm;
  }
}
