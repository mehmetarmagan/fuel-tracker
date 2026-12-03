import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

final speedLimitServiceProvider = Provider((ref) => SpeedLimitService());

class SpeedLimitService {
  static const String _overpassUrl = 'https://overpass-api.de/api/interpreter';

  // Önbellek ve Throttle Durumu
  LatLng? _lastQueriedLocation;
  int? _cachedMaxSpeed;
  DateTime? _lastQueryTime;

  final Distance _distance = const Distance();

  /// Verilen koordinat (lat, lon) için hız sınırını döndürür.
  ///
  /// 1. Eğer önceki sorgu noktasına 100 metreden yakınsa, cache'den döner.
  /// 2. Son HTTP sorgusundan bu yana 8 saniyeden az geçtiyse, rate-limit yememek için cache'den döner.
  Future<int?> getSpeedLimit(double lat, double lon) async {
    if (!lat.isFinite ||
        !lon.isFinite ||
        lat < -90 ||
        lat > 90 ||
        lon < -180 ||
        lon > 180) {
      return null;
    }

    final currentLocation = LatLng(lat, lon);
    final now = DateTime.now();

    // 1. Mesafe Kontrolü (100 metre)
    if (_lastQueriedLocation != null) {
      final distanceMeters = _distance(currentLocation, _lastQueriedLocation!);
      if (distanceMeters < 100) {
        return _cachedMaxSpeed;
      }
    }

    // 2. Zaman Throttle Kontrolü (8 saniye)
    if (_lastQueryTime != null) {
      final elapsed = now.difference(_lastQueryTime!).inSeconds;
      if (elapsed < 8) {
        return _cachedMaxSpeed; // API'yi boğmamak için bekle
      }
    }

    // HTTP Sorgusu (Overpass API)
    // 20 metre etraftaki 'maxspeed' etiketi olan yolları getir
    final query =
        '''
      [out:json];
      way(around:20,$lat,$lon)["maxspeed"];
      out tags;
    ''';

    _lastQueryTime = now;
    _lastQueriedLocation = currentLocation;

    try {
      final response = await http
          .post(
            Uri.parse(_overpassUrl),
            body: query,
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data is Map<String, dynamic>) {
          final elements = data['elements'];
          if (elements is List) {
            for (final element in elements) {
              if (element is! Map<String, dynamic>) continue;
              final tags = element['tags'];
              if (tags is! Map<String, dynamic>) continue;
              final speed = _parseMaxSpeed(tags['maxspeed']);
              if (speed != null) {
                _cachedMaxSpeed = speed;
                return speed;
              }
            }
          }
        }
      }
    } catch (error) {
      debugPrint('Speed limit lookup failed: $error');
    }

    // Veri bulunamadı
    _cachedMaxSpeed = null;
    return null;
  }

  static int? _parseMaxSpeed(Object? value) {
    if (value is! String) return null;
    final normalized = value.trim().toLowerCase();
    const standardLimits = <String, int>{'tr:urban': 50, 'tr:rural': 90};
    final standardLimit = standardLimits[normalized];
    if (standardLimit != null) return standardLimit;

    final match = RegExp(r'^(\d{1,3})(?:\s*(km/h|kph|mph))?$')
        .firstMatch(normalized);
    if (match == null) return null;

    final numericLimit = int.tryParse(match.group(1)!);
    if (numericLimit == null || numericLimit <= 0) return null;
    final unit = match.group(2);
    final speedKmh = unit == 'mph'
        ? (numericLimit * 1.60934).round()
        : numericLimit;
    return speedKmh <= 200 ? speedKmh : null;
  }
}
