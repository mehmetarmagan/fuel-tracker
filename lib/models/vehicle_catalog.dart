import 'vehicle_model.dart';

class VehicleCatalogEntry {
  const VehicleCatalogEntry({
    required this.id,
    required this.model,
    required this.engine,
    required this.fuelType,
    required this.cityConsumption,
    required this.highwayConsumption,
  });

  final String id;
  final String model;
  final String engine;
  final String fuelType;
  final double cityConsumption;
  final double highwayConsumption;

  String get displayName => '$model $engine';

  Vehicle toVehicle({String bluetoothDeviceName = 'Araç Bluetooth'}) {
    return Vehicle(
      name: displayName,
      bluetoothDeviceName: bluetoothDeviceName,
      fuelType: fuelType,
      baseFuelConsumption: cityConsumption,
      cityFuelConsumption: cityConsumption,
      highwayFuelConsumption: highwayConsumption,
    );
  }
}

class VehicleCatalog {
  VehicleCatalog._();

  static const List<VehicleCatalogEntry> entries = [
    VehicleCatalogEntry(
      id: 'fiat-egea-1.3-mjet',
      model: 'Fiat Egea',
      engine: '1.3 Multijet',
      fuelType: 'Dizel',
      cityConsumption: 5.8,
      highwayConsumption: 4.2,
    ),
    VehicleCatalogEntry(
      id: 'fiat-egea-1.6-mjet',
      model: 'Fiat Egea',
      engine: '1.6 Multijet',
      fuelType: 'Dizel',
      cityConsumption: 6.5,
      highwayConsumption: 4.5,
    ),
    VehicleCatalogEntry(
      id: 'fiat-egea-1.4-fire',
      model: 'Fiat Egea',
      engine: '1.4 Fire',
      fuelType: 'Benzin',
      cityConsumption: 8.7,
      highwayConsumption: 5.7,
    ),
    VehicleCatalogEntry(
      id: 'fiat-egea-1.4-fire-lpg',
      model: 'Fiat Egea',
      engine: '1.4 Fire LPG',
      fuelType: 'LPG',
      cityConsumption: 10.8,
      highwayConsumption: 7.3,
    ),
    VehicleCatalogEntry(
      id: 'renault-clio-1.0-tce',
      model: 'Renault Clio',
      engine: '1.0 TCe',
      fuelType: 'Benzin',
      cityConsumption: 7.0,
      highwayConsumption: 5.0,
    ),
    VehicleCatalogEntry(
      id: 'renault-clio-1.5-dci',
      model: 'Renault Clio',
      engine: '1.5 dCi',
      fuelType: 'Dizel',
      cityConsumption: 5.3,
      highwayConsumption: 3.8,
    ),
    VehicleCatalogEntry(
      id: 'renault-clio-1.0-tce-lpg',
      model: 'Renault Clio',
      engine: '1.0 TCe LPG',
      fuelType: 'LPG',
      cityConsumption: 9.0,
      highwayConsumption: 6.5,
    ),
    VehicleCatalogEntry(
      id: 'toyota-corolla-1.5',
      model: 'Toyota Corolla',
      engine: '1.5',
      fuelType: 'Benzin',
      cityConsumption: 8.0,
      highwayConsumption: 5.4,
    ),
    VehicleCatalogEntry(
      id: 'toyota-corolla-1.8-hybrid',
      model: 'Toyota Corolla',
      engine: '1.8 Hybrid',
      fuelType: 'Benzin',
      cityConsumption: 4.8,
      highwayConsumption: 5.2,
    ),
    VehicleCatalogEntry(
      id: 'toyota-corolla-1.6',
      model: 'Toyota Corolla',
      engine: '1.6',
      fuelType: 'Benzin',
      cityConsumption: 8.6,
      highwayConsumption: 5.8,
    ),
    VehicleCatalogEntry(
      id: 'vw-golf-1.0-tsi',
      model: 'Volkswagen Golf',
      engine: '1.0 TSI',
      fuelType: 'Benzin',
      cityConsumption: 7.4,
      highwayConsumption: 5.1,
    ),
    VehicleCatalogEntry(
      id: 'vw-golf-1.5-tsi',
      model: 'Volkswagen Golf',
      engine: '1.5 TSI',
      fuelType: 'Benzin',
      cityConsumption: 7.8,
      highwayConsumption: 5.3,
    ),
    VehicleCatalogEntry(
      id: 'vw-golf-1.6-tdi',
      model: 'Volkswagen Golf',
      engine: '1.6 TDI',
      fuelType: 'Dizel',
      cityConsumption: 5.7,
      highwayConsumption: 4.0,
    ),
    VehicleCatalogEntry(
      id: 'renault-megane-1.3-tce',
      model: 'Renault Megane',
      engine: '1.3 TCe',
      fuelType: 'Benzin',
      cityConsumption: 8.2,
      highwayConsumption: 5.6,
    ),
    VehicleCatalogEntry(
      id: 'renault-megane-1.5-dci',
      model: 'Renault Megane',
      engine: '1.5 dCi',
      fuelType: 'Dizel',
      cityConsumption: 5.8,
      highwayConsumption: 4.1,
    ),
    VehicleCatalogEntry(
      id: 'ford-focus-1.5-ecoblue',
      model: 'Ford Focus',
      engine: '1.5 EcoBlue',
      fuelType: 'Dizel',
      cityConsumption: 6.0,
      highwayConsumption: 4.2,
    ),
    VehicleCatalogEntry(
      id: 'ford-focus-1.0-ecoboost',
      model: 'Ford Focus',
      engine: '1.0 EcoBoost',
      fuelType: 'Benzin',
      cityConsumption: 7.6,
      highwayConsumption: 5.2,
    ),
    VehicleCatalogEntry(
      id: 'honda-civic-1.5-vtec',
      model: 'Honda Civic',
      engine: '1.5 VTEC Turbo',
      fuelType: 'Benzin',
      cityConsumption: 9.0,
      highwayConsumption: 6.2,
    ),
    VehicleCatalogEntry(
      id: 'honda-civic-1.6-i-dtec',
      model: 'Honda Civic',
      engine: '1.6 i-DTEC',
      fuelType: 'Dizel',
      cityConsumption: 6.3,
      highwayConsumption: 4.3,
    ),
    VehicleCatalogEntry(
      id: 'hyundai-i20-1.4-mpi',
      model: 'Hyundai i20',
      engine: '1.4 MPI',
      fuelType: 'Benzin',
      cityConsumption: 8.0,
      highwayConsumption: 5.5,
    ),
    VehicleCatalogEntry(
      id: 'hyundai-i20-1.0-tgdi',
      model: 'Hyundai i20',
      engine: '1.0 T-GDi',
      fuelType: 'Benzin',
      cityConsumption: 7.1,
      highwayConsumption: 5.0,
    ),
    VehicleCatalogEntry(
      id: 'hyundai-accent-1.5-crdi',
      model: 'Hyundai Accent',
      engine: '1.5 CRDi',
      fuelType: 'Dizel',
      cityConsumption: 6.2,
      highwayConsumption: 4.4,
    ),
    VehicleCatalogEntry(
      id: 'hyundai-accent-1.4-lpg',
      model: 'Hyundai Accent',
      engine: '1.4 LPG',
      fuelType: 'LPG',
      cityConsumption: 10.0,
      highwayConsumption: 7.0,
    ),
    VehicleCatalogEntry(
      id: 'opel-astra-1.2-turbo',
      model: 'Opel Astra',
      engine: '1.2 Turbo',
      fuelType: 'Benzin',
      cityConsumption: 7.8,
      highwayConsumption: 5.4,
    ),
    VehicleCatalogEntry(
      id: 'opel-astra-1.6-cdti',
      model: 'Opel Astra',
      engine: '1.6 CDTI',
      fuelType: 'Dizel',
      cityConsumption: 6.0,
      highwayConsumption: 4.1,
    ),
    VehicleCatalogEntry(
      id: 'peugeot-308-1.5-bluehdi',
      model: 'Peugeot 308',
      engine: '1.5 BlueHDi',
      fuelType: 'Dizel',
      cityConsumption: 5.7,
      highwayConsumption: 4.0,
    ),
    VehicleCatalogEntry(
      id: 'peugeot-308-1.2-puretech',
      model: 'Peugeot 308',
      engine: '1.2 PureTech',
      fuelType: 'Benzin',
      cityConsumption: 7.5,
      highwayConsumption: 5.2,
    ),
    VehicleCatalogEntry(
      id: 'peugeot-208-1.2-puretech',
      model: 'Peugeot 208',
      engine: '1.2 PureTech',
      fuelType: 'Benzin',
      cityConsumption: 7.0,
      highwayConsumption: 4.9,
    ),
    VehicleCatalogEntry(
      id: 'peugeot-208-1.5-bluehdi',
      model: 'Peugeot 208',
      engine: '1.5 BlueHDi',
      fuelType: 'Dizel',
      cityConsumption: 5.2,
      highwayConsumption: 3.7,
    ),
    VehicleCatalogEntry(
      id: 'renault-megane-1.5-blue-dci',
      model: 'Renault Megane',
      engine: '1.5 Blue dCi',
      fuelType: 'Dizel',
      cityConsumption: 5.7,
      highwayConsumption: 4.0,
    ),
    VehicleCatalogEntry(
      id: 'vw-passat-1.5-tsi',
      model: 'Volkswagen Passat',
      engine: '1.5 TSI',
      fuelType: 'Benzin',
      cityConsumption: 8.0,
      highwayConsumption: 5.5,
    ),
    VehicleCatalogEntry(
      id: 'vw-passat-1.6-tdi',
      model: 'Volkswagen Passat',
      engine: '1.6 TDI',
      fuelType: 'Dizel',
      cityConsumption: 6.0,
      highwayConsumption: 4.2,
    ),
    VehicleCatalogEntry(
      id: 'ford-focus-1.5-tdci',
      model: 'Ford Focus',
      engine: '1.5 TDCi',
      fuelType: 'Dizel',
      cityConsumption: 5.8,
      highwayConsumption: 4.0,
    ),
    VehicleCatalogEntry(
      id: 'honda-civic-1.6-i-vtec',
      model: 'Honda Civic',
      engine: '1.6 i-VTEC',
      fuelType: 'Benzin',
      cityConsumption: 9.0,
      highwayConsumption: 5.8,
    ),
    VehicleCatalogEntry(
      id: 'hyundai-bayon-1.0-tgdi',
      model: 'Hyundai Bayon',
      engine: '1.0 T-GDi',
      fuelType: 'Benzin',
      cityConsumption: 7.3,
      highwayConsumption: 5.2,
    ),
    VehicleCatalogEntry(
      id: 'hyundai-bayon-1.4-mpi',
      model: 'Hyundai Bayon',
      engine: '1.4 MPI',
      fuelType: 'Benzin',
      cityConsumption: 8.2,
      highwayConsumption: 5.8,
    ),
    VehicleCatalogEntry(
      id: 'hyundai-accent-blue-1.4',
      model: 'Hyundai Accent Blue',
      engine: '1.4',
      fuelType: 'Benzin',
      cityConsumption: 8.6,
      highwayConsumption: 5.7,
    ),
    VehicleCatalogEntry(
      id: 'hyundai-accent-blue-1.6-crdi',
      model: 'Hyundai Accent Blue',
      engine: '1.6 CRDi',
      fuelType: 'Dizel',
      cityConsumption: 6.0,
      highwayConsumption: 4.2,
    ),
    VehicleCatalogEntry(
      id: 'opel-corsa-1.2',
      model: 'Opel Corsa',
      engine: '1.2',
      fuelType: 'Benzin',
      cityConsumption: 7.2,
      highwayConsumption: 4.9,
    ),
    VehicleCatalogEntry(
      id: 'opel-corsa-1.5-cdti',
      model: 'Opel Corsa',
      engine: '1.5 CDTi',
      fuelType: 'Dizel',
      cityConsumption: 5.2,
      highwayConsumption: 3.7,
    ),
    VehicleCatalogEntry(
      id: 'peugeot-3008-1.2-puretech',
      model: 'Peugeot 3008',
      engine: '1.2 PureTech',
      fuelType: 'Benzin',
      cityConsumption: 8.5,
      highwayConsumption: 5.8,
    ),
    VehicleCatalogEntry(
      id: 'peugeot-3008-1.5-bluehdi',
      model: 'Peugeot 3008',
      engine: '1.5 BlueHDi',
      fuelType: 'Dizel',
      cityConsumption: 6.3,
      highwayConsumption: 4.5,
    ),
    VehicleCatalogEntry(
      id: 'dacia-duster-1.0-eco-g',
      model: 'Dacia Duster',
      engine: '1.0 ECO-G',
      fuelType: 'LPG',
      cityConsumption: 10.5,
      highwayConsumption: 7.5,
    ),
    VehicleCatalogEntry(
      id: 'dacia-duster-1.3-tce',
      model: 'Dacia Duster',
      engine: '1.3 TCe',
      fuelType: 'Benzin',
      cityConsumption: 9.0,
      highwayConsumption: 6.2,
    ),
    VehicleCatalogEntry(
      id: 'dacia-sandero-1.0-tce',
      model: 'Dacia Sandero',
      engine: '1.0 TCe',
      fuelType: 'Benzin',
      cityConsumption: 7.0,
      highwayConsumption: 4.9,
    ),
    VehicleCatalogEntry(
      id: 'dacia-sandero-1.0-eco-g',
      model: 'Dacia Sandero',
      engine: '1.0 ECO-G',
      fuelType: 'LPG',
      cityConsumption: 9.4,
      highwayConsumption: 6.7,
    ),
    VehicleCatalogEntry(
      id: 'skoda-octavia-1.5-tsi',
      model: 'Skoda Octavia',
      engine: '1.5 TSI',
      fuelType: 'Benzin',
      cityConsumption: 7.7,
      highwayConsumption: 5.2,
    ),
    VehicleCatalogEntry(
      id: 'skoda-octavia-2.0-tdi',
      model: 'Skoda Octavia',
      engine: '2.0 TDI',
      fuelType: 'Dizel',
      cityConsumption: 5.7,
      highwayConsumption: 4.0,
    ),
    VehicleCatalogEntry(
      id: 'skoda-superb-1.5-tsi',
      model: 'Skoda Superb',
      engine: '1.5 TSI',
      fuelType: 'Benzin',
      cityConsumption: 8.5,
      highwayConsumption: 5.8,
    ),
    VehicleCatalogEntry(
      id: 'skoda-superb-2.0-tdi',
      model: 'Skoda Superb',
      engine: '2.0 TDI',
      fuelType: 'Dizel',
      cityConsumption: 6.2,
      highwayConsumption: 4.3,
    ),
    VehicleCatalogEntry(
      id: 'citroen-c-elysee-1.6-vti',
      model: 'Citroen C-Elysee',
      engine: '1.6 VTi',
      fuelType: 'Benzin',
      cityConsumption: 8.7,
      highwayConsumption: 5.7,
    ),
    VehicleCatalogEntry(
      id: 'citroen-c-elysee-1.6-hdi',
      model: 'Citroen C-Elysee',
      engine: '1.6 HDi',
      fuelType: 'Dizel',
      cityConsumption: 5.8,
      highwayConsumption: 4.0,
    ),
    VehicleCatalogEntry(
      id: 'citroen-c3-1.2-puretech',
      model: 'Citroen C3',
      engine: '1.2 PureTech',
      fuelType: 'Benzin',
      cityConsumption: 7.0,
      highwayConsumption: 4.8,
    ),
    VehicleCatalogEntry(
      id: 'citroen-c3-1.5-bluehdi',
      model: 'Citroen C3',
      engine: '1.5 BlueHDi',
      fuelType: 'Dizel',
      cityConsumption: 5.3,
      highwayConsumption: 3.8,
    ),
  ];

  static VehicleCatalogEntry? findForVehicle(Vehicle vehicle) {
    return findForNameAndFuelType(vehicle.name, vehicle.fuelType);
  }

  static VehicleCatalogEntry? findForNameAndFuelType(
    String? name,
    String? fuelType,
  ) {
    if (name == null || fuelType == null) return null;
    final normalizedName = _normalize(name);
    final normalizedFuelType = _normalize(fuelType);
    for (final entry in entries) {
      if (_normalize(entry.displayName) == normalizedName &&
          _normalize(entry.fuelType) == normalizedFuelType) {
        return entry;
      }
    }
    return null;
  }

  static String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
}
