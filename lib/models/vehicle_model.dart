/// Araç bilgilerini temsil eden veri modeli.
///
/// SQLite veritabanındaki `vehicles` tablosuna karşılık gelir.
class Vehicle {
  final int? id;
  final String name;
  final String bluetoothDeviceName;
  final double baseFuelConsumption;
  final String fuelType;
  final double? cityFuelConsumption;
  final double? highwayFuelConsumption;

  const Vehicle({
    this.id,
    required this.name,
    required this.bluetoothDeviceName,
    required this.baseFuelConsumption,
    required this.fuelType,
    this.cityFuelConsumption,
    this.highwayFuelConsumption,
  });

  double get cityConsumption => cityFuelConsumption ?? baseFuelConsumption;
  double get highwayConsumption =>
      highwayFuelConsumption ?? baseFuelConsumption;

  /// Desteklenen yakıt türleri.
  static const List<String> fuelTypes = ['Benzin', 'Dizel', 'LPG'];

  /// SQLite insert/update işlemleri için Map'e dönüştürür.
  ///
  /// [id] alanı auto-increment olduğu için Map'e dahil edilmez;
  /// veritabanı tarafından otomatik atanır.
  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'name': name,
      'bluetoothDeviceName': bluetoothDeviceName,
      'baseFuelConsumption': baseFuelConsumption,
      'fuelType': fuelType,
      'cityFuelConsumption': cityConsumption,
      'highwayFuelConsumption': highwayConsumption,
    };
  }

  /// SQLite sorgu sonucundan [Vehicle] nesnesi oluşturur.
  factory Vehicle.fromMap(Map<String, dynamic> map) {
    return Vehicle(
      id: map['id'] as int?,
      name: map['name'] as String,
      bluetoothDeviceName: map['bluetoothDeviceName'] as String,
      baseFuelConsumption: (map['baseFuelConsumption'] as num).toDouble(),
      fuelType: map['fuelType'] as String,
      cityFuelConsumption: (map['cityFuelConsumption'] as num?)?.toDouble(),
      highwayFuelConsumption: (map['highwayFuelConsumption'] as num?)
          ?.toDouble(),
    );
  }

  /// Immutable güncelleme için kopya oluşturur.
  Vehicle copyWith({
    int? id,
    String? name,
    String? bluetoothDeviceName,
    double? baseFuelConsumption,
    String? fuelType,
    double? cityFuelConsumption,
    double? highwayFuelConsumption,
  }) {
    return Vehicle(
      id: id ?? this.id,
      name: name ?? this.name,
      bluetoothDeviceName: bluetoothDeviceName ?? this.bluetoothDeviceName,
      baseFuelConsumption: baseFuelConsumption ?? this.baseFuelConsumption,
      fuelType: fuelType ?? this.fuelType,
      cityFuelConsumption: cityFuelConsumption ?? this.cityFuelConsumption,
      highwayFuelConsumption:
          highwayFuelConsumption ?? this.highwayFuelConsumption,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Vehicle &&
        other.id == id &&
        other.name == name &&
        other.bluetoothDeviceName == bluetoothDeviceName &&
        other.baseFuelConsumption == baseFuelConsumption &&
        other.fuelType == fuelType &&
        other.cityFuelConsumption == cityFuelConsumption &&
        other.highwayFuelConsumption == highwayFuelConsumption;
  }

  @override
  int get hashCode {
    return Object.hash(
      id,
      name,
      bluetoothDeviceName,
      baseFuelConsumption,
      fuelType,
      cityFuelConsumption,
      highwayFuelConsumption,
    );
  }

  @override
  String toString() {
    return 'Vehicle(id: $id, name: $name, bt: $bluetoothDeviceName, '
        'consumption: $baseFuelConsumption L/100km, fuel: $fuelType)';
  }
}
