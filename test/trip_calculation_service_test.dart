import 'package:flutter_test/flutter_test.dart';

import 'package:fuel_tracker/services/trip_calculation_service.dart';

void main() {
  group('TripCalculationService', () {
    test('turbo factor requires sustained acceleration above 10 km/h', () {
      expect(
        TripCalculationService.filteredAccelerationFactor(
          speedKmh: 0,
          accelerationSamples: [1.5, 1.5, 1.5],
        ),
        1.0,
      );
      expect(
        TripCalculationService.filteredAccelerationFactor(
          speedKmh: 8,
          accelerationSamples: [1.5, 1.5, 1.5],
        ),
        1.0,
      );
      expect(
        TripCalculationService.filteredAccelerationFactor(
          speedKmh: 30,
          accelerationSamples: [1.5, 0.1, 1.5],
        ),
        1.0,
      );
      expect(
        TripCalculationService.filteredAccelerationFactor(
          speedKmh: 30,
          accelerationSamples: [1.5, 1.5, 1.5],
        ),
        greaterThanOrEqualTo(1.25),
      );
    });

    test('moving fuel calculation is independent of GPS update interval', () {
      const speedKmh = 72.0;
      const baseConsumption = 6.5;
      const distanceKm = 4.0;
      final thirtySecondStep = TripCalculationService.calculateStepConsumption(
        speedKmh: speedKmh,
        prevSpeedKmh: speedKmh,
        deltaSeconds: 30,
        baseConsumption: baseConsumption,
        fuelType: 'Dizel',
        distanceKm: distanceKm,
      );
      final oneSecondSteps = List<double>.generate(
        30,
        (_) => TripCalculationService.calculateStepConsumption(
          speedKmh: speedKmh,
          prevSpeedKmh: speedKmh,
          deltaSeconds: 1,
          baseConsumption: baseConsumption,
          fuelType: 'Dizel',
          distanceKm: distanceKm,
        ),
      ).reduce((a, b) => a + b);

      expect(thirtySecondStep, closeTo(oneSecondSteps, 1e-10));
    });

    test('idle fuel calculation accumulates consistently per elapsed time', () {
      final longTick = TripCalculationService.idleConsumptionForTick(
        30,
        baseConsumption: 6.5,
      );
      final shortTicks = List<double>.generate(
        30,
        (_) => TripCalculationService.idleConsumptionForTick(
          1,
          baseConsumption: 6.5,
        ),
      ).reduce((a, b) => a + b);

      expect(longTick, closeTo(shortTicks, 1e-12));
      expect(longTick.isFinite, isTrue);
    });

    test('invalid numeric inputs do not produce NaN or infinity', () {
      final fuel = TripCalculationService.calculateStepConsumption(
        speedKmh: double.nan,
        prevSpeedKmh: 0,
        deltaSeconds: 1,
        baseConsumption: 6.5,
        fuelType: 'Benzin',
        distanceKm: 0,
      );
      final consumption = TripCalculationService.instantDisplayConsumption(
        speedKmh: 30,
        prevSpeedKmh: 0,
        deltaSeconds: 1,
        baseConsumption: 6.5,
        fuelType: 'Benzin',
        distanceKm: 0,
        distanceStepKm: 0,
        fuelStepLiters: 0,
      );

      expect(fuel, 0);
      expect(fuel.isFinite, isTrue);
      expect(consumption, isNull);
    });
  });
}
