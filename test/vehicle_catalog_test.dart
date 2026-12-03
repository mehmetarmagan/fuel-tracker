import 'package:flutter_test/flutter_test.dart';

import 'package:fuel_tracker/models/vehicle_catalog.dart';
import 'package:fuel_tracker/services/trip_calculation_service.dart';

void main() {
  test('catalog covers common Turkish models and realistic fuel options', () {
    final models = VehicleCatalog.entries.map((entry) => entry.model).toSet();
    expect(
      models,
      containsAll({
        'Fiat Egea',
        'Renault Clio',
        'Toyota Corolla',
        'Volkswagen Golf',
        'Renault Megane',
        'Ford Focus',
        'Honda Civic',
        'Hyundai i20',
        'Hyundai Accent',
        'Hyundai Bayon',
        'Opel Astra',
        'Opel Corsa',
        'Peugeot 308',
        'Peugeot 208',
        'Peugeot 3008',
        'Dacia Duster',
        'Dacia Sandero',
        'Volkswagen Passat',
        'Skoda Octavia',
        'Skoda Superb',
        'Citroen C-Elysee',
        'Citroen C3',
      }),
    );
    expect(VehicleCatalog.entries.length, greaterThanOrEqualTo(50));
    expect(
      VehicleCatalog.entries.map((entry) => entry.id).toSet().length,
      VehicleCatalog.entries.length,
    );
    for (final entry in VehicleCatalog.entries) {
      expect(entry.cityConsumption, inInclusiveRange(3, 20));
      expect(entry.highwayConsumption, inInclusiveRange(3, 20));
    }
  });

  test(
    'catalog resolves legacy names and exact vehicle consumption values',
    () {
      final egea = VehicleCatalog.findForNameAndFuelType(
        'Fiat Egea 1.6 MultiJet',
        'Dizel',
      );

      expect(egea, isNotNull);
      expect(egea!.cityConsumption, 6.5);
      expect(egea.highwayConsumption, 4.5);
      expect(
        VehicleCatalog.findForNameAndFuelType('Custom car', 'Benzin'),
        isNull,
      );
    },
  );

  test('long-trip highway baseline lowers fuel use at steady cruise', () {
    final cityLiters = TripCalculationService.calculateStepConsumption(
      speedKmh: 90,
      prevSpeedKmh: 90,
      deltaSeconds: 60,
      baseConsumption: 6.4,
      fuelType: 'Dizel',
      distanceKm: 20,
    );
    final highwayLiters = TripCalculationService.calculateStepConsumption(
      speedKmh: 90,
      prevSpeedKmh: 90,
      deltaSeconds: 60,
      baseConsumption: 4.5,
      fuelType: 'Dizel',
      distanceKm: 20,
    );

    expect(highwayLiters, lessThan(cityLiters));
    expect(highwayLiters, closeTo(0.0675, 0.0001));
  });
}
