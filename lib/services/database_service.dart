import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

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
      version: 1,
      onCreate: _createDB,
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
        fuelType TEXT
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
        vehicleName TEXT
      )
    ''');

    // Varsayılan Fiat Egea 1.6 MultiJet aracı ekle
    await db.insert('vehicles', {
      'name': 'Fiat Egea 1.6 MultiJet',
      'bluetoothDeviceName': 'Uconnect',
      'baseFuelConsumption': 4.8,
      'fuelType': 'Dizel',
    });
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
    await db.delete(
      'vehicles',
      where: 'id = ?',
      whereArgs: [id],
    );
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
}
