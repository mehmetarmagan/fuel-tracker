import 'package:flutter_test/flutter_test.dart';

import 'package:fuel_tracker/services/fuel_price_service.dart';

void main() {
  group('FuelPriceService.parseOpetResponse', () {
    const response = '''
      [
        {
          "provinceCode": 6,
          "prices": [
            {"productName": "Kurşunsuz Benzin 95", "amount": 73.63},
            {"productName": "Motorin UltraForce", "amount": 89.38},
            {"productName": "Motorin EcoForce", "amount": 89.38}
          ]
        },
        {
          "provinceCode": 34,
          "prices": [
            {"productName": "Kurşunsuz Benzin 95", "amount": 72.48}
          ]
        }
      ]
    ''';

    test('parses OPET nested prices for the requested province and fuel', () {
      expect(
        FuelPriceService.parseOpetResponse(
          response,
          provinceCode: '06',
          fuelType: 'Benzin',
        ),
        73.63,
      );
      expect(
        FuelPriceService.parseOpetResponse(
          response,
          provinceCode: '06',
          fuelType: 'Dizel',
        ),
        89.38,
      );
    });

    test(
      'does not use another province price or invent an unavailable fuel',
      () {
        expect(
          FuelPriceService.parseOpetResponse(
            response,
            provinceCode: '34',
            fuelType: 'Benzin',
          ),
          72.48,
        );
        expect(
          FuelPriceService.parseOpetResponse(
            response,
            provinceCode: '06',
            fuelType: 'LPG',
          ),
          isNull,
        );
      },
    );

    test('returns null for malformed responses and invalid prices', () {
      expect(
        FuelPriceService.parseOpetResponse(
          '{not-json',
          provinceCode: '06',
          fuelType: 'Dizel',
        ),
        isNull,
      );
      expect(
        FuelPriceService.parseOpetResponse(
          '[{"provinceCode":6,"prices":[{"productName":"Motorin","amount":0}]}]',
          provinceCode: '06',
          fuelType: 'Dizel',
        ),
        isNull,
      );
    });
  });
}
