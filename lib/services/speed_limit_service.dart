import 'dart:convert';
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
    final query = '''
      [out:json];
      way(around:20,$lat,$lon)["maxspeed"];
      out tags;
    ''';

    _lastQueryTime = now;
    _lastQueriedLocation = currentLocation;

    try {
      final response = await http.post(
        Uri.parse(_overpassUrl),
        body: query,
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final elements = data['elements'] as List<dynamic>? ?? [];

        if (elements.isNotEmpty) {
          // Birden fazla yol varsa ilkini al
          final tags = elements.first['tags'] as Map<String, dynamic>?;
          final maxspeedStr = tags?['maxspeed'];

          if (maxspeedStr != null) {
            // maxspeed genelde "50", "82", "120" şeklindedir
            final speed = int.tryParse(maxspeedStr.replaceAll(RegExp(r'[^0-9]'), ''));
            if (speed != null) {
              _cachedMaxSpeed = speed;
              return _cachedMaxSpeed;
            }
          }
        }
      }
    } catch (e) {
      // Hata veya timeout durumunda
    }
    
    // Veri bulunamadı
    _cachedMaxSpeed = null;
    return null;
  }
}
