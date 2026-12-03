import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/radar_service.dart';

/// Singleton RadarService provider.
final radarServiceProvider = Provider<RadarService>((ref) => RadarService());

/// HUD modunun açık/kapalı durumu.
final hudModeProvider = StateProvider<bool>((ref) => false);

/// Radar ve hız sınırı uyarılarının görünürlüğü.
final radarAlertsEnabledProvider = StateProvider<bool>((ref) => true);
final speedLimitAlertsEnabledProvider = StateProvider<bool>((ref) => true);
final voiceAlertsEnabledProvider = StateProvider<bool>((ref) => true);

/// Android üzerinde sürüş PiP baloncuğunun gösterilmesini kontrol eder.
final tripBubbleEnabledProvider = StateProvider<bool>((ref) => true);

/// Kullanıcının GPS konumuna göre aktif radar uyarılarını döndüren provider.
///
/// [userLatLon] null ise boş liste döner.
final radarAlertsProvider =
    Provider.family<List<RadarAlert>, (double?, double?)>((ref, latLon) {
      final service = ref.watch(radarServiceProvider);
      final lat = latLon.$1;
      final lon = latLon.$2;
      if (lat == null ||
          lon == null ||
          !lat.isFinite ||
          !lon.isFinite ||
          lat < -90 ||
          lat > 90 ||
          lon < -180 ||
          lon > 180) {
        return const [];
      }
      return service.getActiveAlerts(lat, lon);
    });
