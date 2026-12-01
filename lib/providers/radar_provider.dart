import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/radar_service.dart';

/// Singleton RadarService provider.
final radarServiceProvider = Provider<RadarService>((ref) => RadarService());

/// HUD modunun açık/kapalı durumu.
final hudModeProvider = StateProvider<bool>((ref) => false);

/// Kullanıcının GPS konumuna göre aktif radar uyarılarını döndüren provider.
///
/// [userLatLon] null ise boş liste döner.
final radarAlertsProvider =
    Provider.family<List<RadarAlert>, (double?, double?)>(
  (ref, latLon) {
    final service = ref.watch(radarServiceProvider);
    final lat = latLon.$1;
    final lon = latLon.$2;
    if (lat == null || lon == null) return [];
    return service.getActiveAlerts(lat, lon);
  },
);
