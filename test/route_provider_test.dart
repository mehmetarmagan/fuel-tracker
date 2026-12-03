import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:fuel_tracker/models/vehicle_model.dart';
import 'package:fuel_tracker/providers/route_provider.dart';
import 'package:fuel_tracker/services/route_service.dart';

void main() {
  group('estimateRouteFuel', () {
    const vehicle = Vehicle(
      name: 'Dizel araç',
      bluetoothDeviceName: '',
      baseFuelConsumption: 6.5,
      cityFuelConsumption: 6.5,
      highwayFuelConsumption: 4.5,
      fuelType: 'Dizel',
    );

    test('uses the selected vehicle city consumption for a short route', () {
      const route = DrivingRoute(
        points: [LatLng(39.9, 32.8), LatLng(39.91, 32.81)],
        distanceMeters: 8100,
        durationSeconds: 1200,
        destinationName: 'Hedef',
      );

      final estimate = estimateRouteFuel(
        route: route,
        vehicle: vehicle,
        fuelPricePerLiter: 45,
      );

      expect(estimate, isNotNull);
      expect(estimate!.usesHighwayConsumption, isFalse);
      expect(estimate.consumptionLPer100Km, 6.5);
      expect(estimate.fuelCostTry, closeTo(23.6925, 0.0001));
    });

    test('uses highway consumption on a long route', () {
      const route = DrivingRoute(
        points: [LatLng(39.9, 32.8), LatLng(40.2, 33.1)],
        distanceMeters: 25000,
        durationSeconds: 1800,
        destinationName: 'Hedef',
      );

      final estimate = estimateRouteFuel(
        route: route,
        vehicle: vehicle,
        fuelPricePerLiter: 45,
      );

      expect(estimate, isNotNull);
      expect(estimate!.usesHighwayConsumption, isTrue);
      expect(estimate.consumptionLPer100Km, 4.5);
      expect(estimate.fuelCostTry, closeTo(50.625, 0.0001));
    });

    test(
      'calculates even when a migrated vehicle lacks city/highway values',
      () {
        const legacyVehicle = Vehicle(
          name: 'Eski araç',
          bluetoothDeviceName: '',
          baseFuelConsumption: 7.2,
          fuelType: 'Benzin',
        );
        const route = DrivingRoute(
          points: [LatLng(39.9, 32.8), LatLng(39.91, 32.81)],
          distanceMeters: 8100,
          durationSeconds: 1200,
          destinationName: 'Hedef',
        );

        final estimate = estimateRouteFuel(
          route: route,
          vehicle: legacyVehicle,
          fuelPricePerLiter: fallbackFuelPriceFor(legacyVehicle.fuelType),
        );

        expect(estimate, isNotNull);
        expect(estimate!.consumptionLPer100Km, 7.2);
        expect(estimate.fuelCostTry, closeTo(27.9936, 0.001));
      },
    );

    test('provides a fuel-type-specific fallback price', () {
      expect(fallbackFuelPriceFor('Benzin'), greaterThan(0));
      expect(fallbackFuelPriceFor('Dizel'), greaterThan(0));
      expect(fallbackFuelPriceFor('LPG'), greaterThan(0));
      expect(fallbackFuelPriceFor('LPG'), 29);
      expect(fallbackFuelPriceFor('Benzin'), 48);
      expect(fallbackFuelPriceFor('Dizel'), 50);
    });
  });
}
