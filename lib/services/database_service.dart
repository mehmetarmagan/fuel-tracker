import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

import '../models/vehicle_catalog.dart';
import '../models/vehicle_model.dart';

/// SQLite veritabanı yönetim servisi (Singleton).
///
/// Uygulama genelinde tek bir veritabanı bağlantısı sağlar ve
/// `vehicles` tablosu üzerinde CRUD işlemlerini gerçekleştirir.
class DatabaseService {
  DatabaseService._();

  static final DatabaseService instance = DatabaseService._();

  Database? _database;

  /// Veritabanı erişimi. İlk çağrıda otomatik olarak başlatılır.
  Future<Database> get database async {
    _database ??= await _initDB();
    return _database!;
  }

  /// Veritabanını oluşturur ve açar.
  Future<Database> _initDB() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'fuel_tracker.db');

    return openDatabase(
      path,
      version: 4,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
    );
  }

  /// Veritabanı ilk kez oluşturulduğunda tabloları yaratır.
  Future<void> _createDB(Database db, int version) async {
    // Araçlar tablosu
    await db.execute('''
      CREATE TABLE vehicles(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        bluetoothDeviceName TEXT,
        baseFuelConsumption REAL,
        fuelType TEXT,
        cityFuelConsumption REAL,
        highwayFuelConsumption REAL
      )
    ''');

    // Sürüş Geçmişi tablosu
    await db.execute('''
      CREATE TABLE trips(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        startTime TEXT,
        endTime TEXT,
        distanceKm REAL,
        fuelConsumedLiters REAL,
        totalCostTry REAL,
        avgSpeedKmh REAL,
        maxSpeedKmh REAL,
        vehicleName TEXT,
        cityModeSeconds REAL NOT NULL DEFAULT 0,
        highwayModeSeconds REAL NOT NULL DEFAULT 0,
        courierMode INTEGER NOT NULL DEFAULT 0,
        deliveredPackages INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // Varsayılan Fiat Egea 1.6 MultiJet aracı ekle
    await db.insert('vehicles', {
      'name': 'Fiat Egea 1.6 MultiJet',
      'bluetoothDeviceName': 'Uconnect',
      'baseFuelConsumption': 6.5,
      'fuelType': 'Dizel',
      'cityFuelConsumption': 6.5,
      'highwayFuelConsumption': 4.5,
    });
  }

  Future<void> _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute(
        'ALTER TABLE vehicles ADD COLUMN cityFuelConsumption REAL',
      );
      await db.execute(
        'ALTER TABLE vehicles ADD COLUMN highwayFuelConsumption REAL',
      );
    }

    if (oldVersion < 3) {
      final vehicles = await db.query(
        'vehicles',
        columns: [
          'id',
          'name',
          'fuelType',
          'baseFuelConsumption',
          'cityFuelConsumption',
          'highwayFuelConsumption',
        ],
      );

      for (final vehicle in vehicles) {
        final baseConsumption = (vehicle['baseFuelConsumption'] as num?)
            ?.toDouble();
        if (baseConsumption == null) continue;

        final cityConsumption = (vehicle['cityFuelConsumption'] as num?)
            ?.toDouble();
        final highwayConsumption = (vehicle['highwayFuelConsumption'] as num?)
            ?.toDouble();
        final containsLegacyEstimate =
            cityConsumption == null ||
            highwayConsumption == null ||
            ((cityConsumption - baseConsumption * 1.3).abs() < 0.0001 &&
                (highwayConsumption - baseConsumption * 0.9).abs() < 0.0001);
        if (!containsLegacyEstimate) continue;

        final catalogEntry = VehicleCatalog.findForNameAndFuelType(
          vehicle['name'] as String?,
          vehicle['fuelType'] as String?,
        );
        await db.update(
          'vehicles',
          {
            'baseFuelConsumption':
                catalogEntry?.cityConsumption ?? baseConsumption,
            'cityFuelConsumption':
                catalogEntry?.cityConsumption ?? baseConsumption,
            'highwayFuelConsumption':
                catalogEntry?.highwayConsumption ?? baseConsumption,
          },
          where: 'id = ?',
          whereArgs: [vehicle['id']],
        );
      }
    }

    if (oldVersion < 4) {
      await db.execute(
        'ALTER TABLE trips ADD COLUMN cityModeSeconds REAL NOT NULL DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE trips ADD COLUMN highwayModeSeconds REAL NOT NULL DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE trips ADD COLUMN courierMode INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE trips ADD COLUMN deliveredPackages INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // CRUD İşlemleri – Araçlar
  // ---------------------------------------------------------------------------

  /// Yeni bir araç kaydı ekler. Eklenen aracın ID'sini döndürür.
  Future<int> insertVehicle(Vehicle vehicle) async {
    final db = await database;
    return db.insert(
      'vehicles',
      vehicle.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Tüm araçları listeler.
  Future<List<Vehicle>> getAllVehicles() async {
    final db = await database;
    final maps = await db.query('vehicles', orderBy: 'name ASC');
    return maps.map(Vehicle.fromMap).toList();
  }

  /// Belirli bir aracı günceller.
  Future<int> updateVehicle(Vehicle vehicle) async {
    final db = await database;
    return db.update(
      'vehicles',
      vehicle.toMap(),
      where: 'id = ?',
      whereArgs: [vehicle.id],
    );
  }

  /// Belirli bir aracı siler.
  Future<void> deleteVehicle(int id) async {
    final db = await database;
    await db.delete('vehicles', where: 'id = ?', whereArgs: [id]);
  }

  // --- Trips (Sürüş Geçmişi) İşlemleri ---
  Future<int> insertTrip(Map<String, dynamic> trip) async {
    final db = await database;
    return await db.insert('trips', trip);
  }

  Future<List<Map<String, dynamic>>> getTrips() async {
    final db = await database;
    return await db.query('trips', orderBy: 'id DESC');
  }

  Future<int> deleteTripsInRange({DateTime? start, DateTime? end}) async {
    final db = await database;
    if (start == null && end == null) {
      return db.delete('trips');
    }

    final conditions = <String>[];
    final arguments = <Object>[];
    if (start != null) {
      conditions.add('startTime >= ?');
      arguments.add(start.toIso8601String());
    }
    if (end != null) {
      conditions.add('startTime < ?');
      arguments.add(end.toIso8601String());
    }
    return db.delete(
      'trips',
      where: conditions.join(' AND '),
      whereArgs: arguments,
    );
  }
}
