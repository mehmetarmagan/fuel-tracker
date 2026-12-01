import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Bir sabit hız kamerasını temsil eden model.
class SpeedCamera {
  const SpeedCamera({
    required this.location,
    required this.maxSpeedKmh,
    required this.name,
  });

  final LatLng location;
  final int maxSpeedKmh;
  final String name;
}

/// Radar uyarı bilgisi — kameraya olan mesafe ve kameranın kendisi.
class RadarAlert {
  const RadarAlert({
    required this.camera,
    required this.distanceMeters,
  });

  final SpeedCamera camera;
  final double distanceMeters;
}

/// Ankara'daki bilinen sabit hız kameralarının statik listesi.
/// Koordinatlar gerçek konumlara yaklaşıktır.
class RadarService {
  // Uyarı eşiği: 500 metre
  static const double _alertRadiusMeters = 500.0;

  static const List<SpeedCamera> _cameras = [
    // E-5 / D-200 koridoru - Batıkent kavşağı
    SpeedCamera(
      location: LatLng(39.9334, 32.7762),
      maxSpeedKmh: 90,
      name: 'E-5 Batıkent',
    ),
    // İç Anadolu Otoyolu - Temelli
    SpeedCamera(
      location: LatLng(39.8650, 32.6125),
      maxSpeedKmh: 120,
      name: 'O-31 Temelli',
    ),
    // Çevre yolu - Eryaman üst geçit
    SpeedCamera(
      location: LatLng(39.9563, 32.7029),
      maxSpeedKmh: 90,
      name: 'Eryaman Çevre Yolu',
    ),
    // İç Anadolu Otoyolu - Polatlı çıkışı
    SpeedCamera(
      location: LatLng(39.5947, 32.1486),
      maxSpeedKmh: 120,
      name: 'O-31 Polatlı',
    ),
    // Ankara-İstanbul yolu - Sincan
    SpeedCamera(
      location: LatLng(39.9729, 32.5847),
      maxSpeedKmh: 90,
      name: 'D-200 Sincan',
    ),
    // Bağlıca kavşağı
    SpeedCamera(
      location: LatLng(39.8982, 32.6784),
      maxSpeedKmh: 70,
      name: 'Bağlıca Kavşağı',
    ),
    // Çankaya - Kızılay köprüsü
    SpeedCamera(
      location: LatLng(39.9199, 32.8543),
      maxSpeedKmh: 50,
      name: 'Kızılay Köprüsü',
    ),
    // Esenboğa yolu
    SpeedCamera(
      location: LatLng(40.0512, 33.0021),
      maxSpeedKmh: 90,
      name: 'Esenboğa Yolu',
    ),
    // Konya yolu - Gölbaşı
    SpeedCamera(
      location: LatLng(39.7826, 32.8039),
      maxSpeedKmh: 90,
      name: 'Konya Yolu Gölbaşı',
    ),
    // İç Anadolu - Haymana yolu
    SpeedCamera(
      location: LatLng(39.7149, 32.7618),
      maxSpeedKmh: 90,
      name: 'Haymana Yolu',
    ),
  ];

  /// Tüm kamera listesini döndürür (salt okunur).
  List<SpeedCamera> get cameras => List.unmodifiable(_cameras);

  /// Verilen GPS konumundan [_alertRadiusMeters] yarıçapı içindeki tüm
  /// kameraları döndürür; mesafeye göre sıralanmış.
  List<RadarAlert> getActiveAlerts(double userLat, double userLon) {
    final alerts = <RadarAlert>[];

    for (final cam in _cameras) {
      final dist = _haversineMeters(
        userLat,
        userLon,
        cam.location.latitude,
        cam.location.longitude,
      );
      if (dist <= _alertRadiusMeters) {
        alerts.add(RadarAlert(camera: cam, distanceMeters: dist));
      }
    }

    alerts.sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    return alerts;
  }

  // ---------------------------------------------------------------------------
  // Haversine formülü — iki koordinat arasındaki mesafeyi metre olarak verir.
  // ---------------------------------------------------------------------------

  static double _haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const double earthRadiusM = 6371000.0;

    final double dLat = _toRad(lat2 - lat1);
    final double dLon = _toRad(lon2 - lon1);

    final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_toRad(lat1)) *
            math.cos(_toRad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);

    final double c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusM * c;
  }

  static double _toRad(double deg) => deg * math.pi / 180.0;
}
