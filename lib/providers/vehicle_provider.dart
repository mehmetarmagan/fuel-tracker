import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_model.dart';
import '../services/database_service.dart';

// -----------------------------------------------------------------------------
// Araç Listesi Provider
// -----------------------------------------------------------------------------

/// Veritabanındaki tüm araçları yöneten [AsyncNotifier].
///
/// CRUD işlemlerini gerçekleştirir ve her değişiklikte
/// state'i otomatik olarak yeniler.
class VehicleListNotifier extends AsyncNotifier<List<Vehicle>> {
  late final DatabaseService _db;

  @override
  Future<List<Vehicle>> build() async {
    _db = DatabaseService.instance;
    return _db.getAllVehicles();
  }

  /// Yeni araç ekler ve listeyi yeniler.
  Future<void> addVehicle(Vehicle vehicle) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _db.insertVehicle(vehicle);
      return _db.getAllVehicles();
    });
  }

  /// Mevcut bir aracı günceller ve listeyi yeniler.
  Future<void> updateVehicle(Vehicle vehicle) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _db.updateVehicle(vehicle);
      return _db.getAllVehicles();
    });
  }

  /// Aracı siler ve listeyi yeniler.
  Future<void> removeVehicle(int id) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _db.deleteVehicle(id);
      return _db.getAllVehicles();
    });
  }
}

/// Araç listesine erişim sağlayan provider.
final vehicleListProvider =
    AsyncNotifierProvider<VehicleListNotifier, List<Vehicle>>(
  VehicleListNotifier.new,
);

// -----------------------------------------------------------------------------
// Aktif Seçili Araç Provider
// -----------------------------------------------------------------------------

/// Şu an aktif (seçili) olan aracı tutar.
///
/// `null` ise henüz bir araç seçilmemiş demektir.
final selectedVehicleProvider = StateProvider<Vehicle?>((ref) => null);
