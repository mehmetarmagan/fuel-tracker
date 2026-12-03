import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class TripOverlayService {
  static const MethodChannel _methods = MethodChannel(
    'com.fueltracker.fuel_tracker/trip_overlay',
  );
  static const EventChannel _events = EventChannel(
    'com.fueltracker.fuel_tracker/trip_overlay_events',
  );

  static Stream<void> get onBubbleTapped {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const Stream<void>.empty();
    }
    return _events.receiveBroadcastStream().map((_) {});
  }

  static Future<bool> requestPermission() async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    return await _methods.invokeMethod<bool>('requestPermission') ?? false;
  }

  static Future<void> show({
    required double speedKmh,
    required double costTry,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await _methods.invokeMethod<void>('show', {
      'speedKmh': speedKmh,
      'costTry': costTry,
    });
  }

  static Future<void> hide() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await _methods.invokeMethod<void>('hide');
  }
}
