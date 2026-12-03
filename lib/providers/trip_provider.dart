import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/trip_state.dart';
import '../services/bluetooth_service.dart';
import '../services/speed_limit_service.dart';
import '../services/trip_service.dart';
import '../services/fuel_price_service.dart';
import '../services/database_service.dart';

// -----------------------------------------------------------------------------
// Bluetooth Servis Provider
// -----------------------------------------------------------------------------

/// Android ACL bağlantı olaylarını platform köprüsünden izler.
final bluetoothServiceProvider = Provider<PlatformBluetoothService>((ref) {
  final service = PlatformBluetoothService();
  ref.onDispose(service.dispose);
  return service;
});

// -----------------------------------------------------------------------------
// Trip Servis Provider
// -----------------------------------------------------------------------------

/// Sürüş oturumu yönetim servisi.
final tripServiceProvider = Provider<TripService>((ref) {
  final speedLimitService = ref.watch(speedLimitServiceProvider);
  final fuelPriceService = ref.watch(fuelPriceServiceProvider);
  final databaseService = DatabaseService.instance;
  final service = TripService(
    speedLimitService,
    fuelPriceService,
    databaseService,
  );
  ref.onDispose(service.dispose);
  return service;
});

final autoTripEnabledProvider = StateProvider<bool>((ref) => false);
final autoTripBluetoothEnabledProvider = StateProvider<bool>((ref) => false);
final autoTripSpeedEnabledProvider = StateProvider<bool>((ref) => false);
final courierModeEnabledProvider = StateProvider<bool>((ref) => false);

// -----------------------------------------------------------------------------
// Trip State Provider
// -----------------------------------------------------------------------------

/// Anlık sürüş durumu stream'i.
///
/// `TripService.tripStream`'i dinler ve [TripState] olarak yayınlar.
/// Sürüş başlamadan önce [TripState.initial()] döner.
final tripStateProvider = StreamProvider<TripState>((ref) {
  final tripService = ref.watch(tripServiceProvider);
  return tripService.tripStream;
});
