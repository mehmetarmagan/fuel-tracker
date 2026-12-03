import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import 'trip_overlay_service.dart';

class AppPermissionService {
  const AppPermissionService._();

  static Future<Map<String, PermissionStatus>> checkStatuses() async {
    final statuses = <String, PermissionStatus>{
      'Konum (uygulama kullanılırken)':
          await Permission.locationWhenInUse.status,
      'Arka plan konumu': await Permission.locationAlways.status,
      'Bildirimler': await Permission.notification.status,
    };
    if (defaultTargetPlatform == TargetPlatform.android) {
      statuses['Yakındaki Bluetooth cihazları'] =
          await Permission.bluetoothScan.status;
      statuses['Bluetooth bağlantısı'] =
          await Permission.bluetoothConnect.status;
      statuses['Diğer uygulamaların üzerinde gösterim'] =
          await Permission.systemAlertWindow.status;
    }
    return statuses;
  }

  static Future<Map<String, PermissionStatus>> requestMissing() async {
    final results = <String, PermissionStatus>{};
    results['Konum (uygulama kullanılırken)'] = await Permission
        .locationWhenInUse
        .request();
    if (results['Konum (uygulama kullanılırken)']!.isGranted) {
      results['Arka plan konumu'] = await Permission.locationAlways.request();
    } else {
      results['Arka plan konumu'] = await Permission.locationAlways.status;
    }

    results['Bildirimler'] = await Permission.notification.request();
    if (defaultTargetPlatform == TargetPlatform.android) {
      results['Yakındaki Bluetooth cihazları'] = await Permission.bluetoothScan
          .request();
      results['Bluetooth bağlantısı'] = await Permission.bluetoothConnect
          .request();
      final overlayGranted = await TripOverlayService.requestPermission();
      results['Diğer uygulamaların üzerinde gösterim'] = overlayGranted
          ? PermissionStatus.granted
          : await Permission.systemAlertWindow.status;
    }
    return results;
  }

  static bool get isAndroid => defaultTargetPlatform == TargetPlatform.android;
}
