import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

final fuelPriceServiceProvider = Provider((ref) => FuelPriceService());

enum FuelPriceSource { opet, manual, cached, unavailable }

class FuelPriceQuote {
  const FuelPriceQuote({
    required this.price,
    required this.source,
    required this.provinceCode,
    this.updatedAt,
  });

  final double? price;
  final FuelPriceSource source;
  final String provinceCode;
  final DateTime? updatedAt;
}

class FuelPriceService {
  static const String _provinceKey = 'fuel_price_province_code';
  static const String _legacyManualPriceKey = 'manual_fuel_price_try';
  static const Duration _httpTimeout = Duration(seconds: 8);
  static const Duration _refreshInterval = Duration(hours: 24);
  static const String _opetUrl =
      'https://api.opet.com.tr/api/fuelprices/prices';

  static const Map<String, String> provinces = {
    '01': 'Adana',
    '02': 'Adıyaman',
    '03': 'Afyonkarahisar',
    '04': 'Ağrı',
    '05': 'Amasya',
    '06': 'Ankara',
    '07': 'Antalya',
    '08': 'Artvin',
    '09': 'Aydın',
    '10': 'Balıkesir',
    '11': 'Bilecik',
    '12': 'Bingöl',
    '13': 'Bitlis',
    '14': 'Bolu',
    '15': 'Burdur',
    '16': 'Bursa',
    '17': 'Çanakkale',
    '18': 'Çankırı',
    '19': 'Çorum',
    '20': 'Denizli',
    '21': 'Diyarbakır',
    '22': 'Edirne',
    '23': 'Elazığ',
    '24': 'Erzincan',
    '25': 'Erzurum',
    '26': 'Eskişehir',
    '27': 'Gaziantep',
    '28': 'Giresun',
    '29': 'Gümüşhane',
    '30': 'Hakkâri',
    '31': 'Hatay',
    '32': 'Isparta',
    '33': 'Mersin',
    '34': 'İstanbul',
    '35': 'İzmir',
    '36': 'Kars',
    '37': 'Kastamonu',
    '38': 'Kayseri',
    '39': 'Kırklareli',
    '40': 'Kırşehir',
    '41': 'Kocaeli',
    '42': 'Konya',
    '43': 'Kütahya',
    '44': 'Malatya',
    '45': 'Manisa',
    '46': 'Kahramanmaraş',
    '47': 'Mardin',
    '48': 'Muğla',
    '49': 'Muş',
    '50': 'Nevşehir',
    '51': 'Niğde',
    '52': 'Ordu',
    '53': 'Rize',
    '54': 'Sakarya',
    '55': 'Samsun',
    '56': 'Siirt',
    '57': 'Sinop',
    '58': 'Sivas',
    '59': 'Tekirdağ',
    '60': 'Tokat',
    '61': 'Trabzon',
    '62': 'Tunceli',
    '63': 'Şanlıurfa',
    '64': 'Uşak',
    '65': 'Van',
    '66': 'Yozgat',
    '67': 'Zonguldak',
    '68': 'Aksaray',
    '69': 'Bayburt',
    '70': 'Karaman',
    '71': 'Kırıkkale',
    '72': 'Batman',
    '73': 'Şırnak',
    '74': 'Bartın',
    '75': 'Ardahan',
    '76': 'Iğdır',
    '77': 'Yalova',
    '78': 'Karabük',
    '79': 'Kilis',
    '80': 'Osmaniye',
    '81': 'Düzce',
  };

  Future<String> getSelectedProvinceCode() async {
    final preferences = await SharedPreferences.getInstance();
    final savedCode = preferences.getString(_provinceKey);
    return provinces.containsKey(savedCode) ? savedCode! : '06';
  }

  Future<void> setSelectedProvinceCode(String provinceCode) async {
    if (!provinces.containsKey(provinceCode)) {
      throw ArgumentError.value(
        provinceCode,
        'provinceCode',
        'Unknown province',
      );
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_provinceKey, provinceCode);
  }

  Future<FuelPriceQuote> getPriceQuote({
    required String fuelType,
    String? provinceCode,
    bool forceRefresh = false,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final selectedCode = provinceCode ?? preferences.getString(_provinceKey);
    final code = provinces.containsKey(selectedCode) ? selectedCode! : '06';
    final fuelKey = _normalizeFuelType(fuelType);
    final manualKey = _manualKey(code, fuelKey);
    final cachedKey = _cachedKey(code, fuelKey);
    final fetchedKey = _fetchedKey(code, fuelKey);

    final manualPrice =
        preferences.getDouble(manualKey) ??
        (fuelKey == 'diesel' && code == '06'
            ? preferences.getDouble(_legacyManualPriceKey)
            : null);
    if (!forceRefresh && _isValidPrice(manualPrice)) {
      return FuelPriceQuote(
        price: manualPrice,
        source: FuelPriceSource.manual,
        provinceCode: code,
      );
    }

    final cachedPrice = preferences.getDouble(cachedKey);
    final fetchedAtMillis = preferences.getInt(fetchedKey);
    final fetchedAt = fetchedAtMillis == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(fetchedAtMillis);
    final cacheExpired =
        fetchedAt == null ||
        DateTime.now().difference(fetchedAt) >= _refreshInterval;

    if (forceRefresh || cacheExpired || !_isValidPrice(cachedPrice)) {
      final fetchedPrice = await _fetchFromOpet(code, fuelKey);
      if (_isValidPrice(fetchedPrice)) {
        final now = DateTime.now();
        await preferences.setDouble(cachedKey, fetchedPrice!);
        await preferences.setInt(fetchedKey, now.millisecondsSinceEpoch);
        if (forceRefresh) {
          await preferences.remove(manualKey);
          if (fuelKey == 'diesel' && code == '06') {
            await preferences.remove(_legacyManualPriceKey);
          }
        }
        return FuelPriceQuote(
          price: fetchedPrice,
          source: FuelPriceSource.opet,
          provinceCode: code,
          updatedAt: now,
        );
      }
    }

    if (_isValidPrice(manualPrice)) {
      return FuelPriceQuote(
        price: manualPrice,
        source: FuelPriceSource.manual,
        provinceCode: code,
      );
    }
    if (_isValidPrice(cachedPrice)) {
      return FuelPriceQuote(
        price: cachedPrice,
        source: FuelPriceSource.cached,
        provinceCode: code,
        updatedAt: fetchedAt,
      );
    }
    return FuelPriceQuote(
      price: null,
      source: FuelPriceSource.unavailable,
      provinceCode: code,
    );
  }

  Future<double?> getFuelPrice({
    String fuelType = 'Dizel',
    String? provinceCode,
    bool forceRefresh = false,
  }) async {
    final quote = await getPriceQuote(
      fuelType: fuelType,
      provinceCode: provinceCode,
      forceRefresh: forceRefresh,
    );
    return quote.price;
  }

  Future<double?> getManualPrice({
    required String fuelType,
    String? provinceCode,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final selectedCode = provinceCode ?? preferences.getString(_provinceKey);
    final code = provinces.containsKey(selectedCode) ? selectedCode! : '06';
    final fuelKey = _normalizeFuelType(fuelType);
    return preferences.getDouble(_manualKey(code, fuelKey)) ??
        (fuelKey == 'diesel' && code == '06'
            ? preferences.getDouble(_legacyManualPriceKey)
            : null);
  }

  Future<void> setManualPrice(
    double? price, {
    required String fuelType,
    String? provinceCode,
  }) async {
    if (price != null && !_isValidPrice(price)) {
      throw ArgumentError.value(
        price,
        'price',
        'Price must be between 0 and 500',
      );
    }
    final preferences = await SharedPreferences.getInstance();
    final selectedCode = provinceCode ?? preferences.getString(_provinceKey);
    final code = provinces.containsKey(selectedCode) ? selectedCode! : '06';
    final fuelKey = _normalizeFuelType(fuelType);
    final key = _manualKey(code, fuelKey);
    if (price == null) {
      await preferences.remove(key);
    } else {
      await preferences.setDouble(key, price);
    }
  }

  Future<void> setFuelPrice(double price) async {
    await setManualPrice(price, fuelType: 'Dizel');
  }

  Future<double?> _fetchFromOpet(String provinceCode, String fuelKey) async {
    try {
      final uri = Uri.parse(_opetUrl)
          .replace(queryParameters: {'ProvinceCode': provinceCode});
      final response = await http.get(uri).timeout(_httpTimeout);
      if (response.statusCode != 200) {
        debugPrint('OPET price request failed: HTTP ${response.statusCode}');
        return null;
      }
      final price = parseOpetResponse(
        response.body,
        provinceCode: provinceCode,
        fuelType: fuelKey,
      );
      if (price == null) {
        debugPrint(
          'OPET returned no valid $fuelKey price for province $provinceCode',
        );
      }
      return price;
    } on TimeoutException catch (error) {
      debugPrint('OPET price request timed out: $error');
    } catch (error) {
      debugPrint('OPET price request failed: $error');
    }
    return null;
  }

  @visibleForTesting
  static double? parseOpetResponse(
    String body, {
    required String provinceCode,
    required String fuelType,
  }) {
    try {
      final dynamic decoded = json.decode(body);
      final dynamic regions = decoded is List
          ? decoded
          : decoded is Map<String, dynamic>
          ? decoded['data'] ?? decoded['Data'] ?? decoded['prices']
          : null;
      if (regions is! List) return null;

      final fuelKey = _normalizeFuelType(fuelType);
      final amounts = <double>[];
      for (final region in regions) {
        if (region is! Map<String, dynamic>) continue;
        final regionCode = region['provinceCode']?.toString().padLeft(2, '0');
        if (regionCode != null && regionCode != provinceCode) continue;

        final products = region['prices'];
        if (products is List) {
          for (final product in products) {
            if (product is! Map<String, dynamic>) continue;
            final name =
                (product['productName'] ??
                        product['ProductName'] ??
                        product['fuelType'] ??
                        product['FuelType'] ??
                        '')
                    .toString()
                    .toLowerCase();
            if (!_matchesFuel(name, fuelKey)) continue;
            final amount = _parseAmount(
              product['amount'] ??
                  product['Amount'] ??
                  product['price'] ??
                  product['Price'],
            );
            if (_isValidPrice(amount)) amounts.add(amount!);
          }
        } else {
          final name = (region['productName'] ?? region['fuelType'] ?? '')
              .toString();
          if (!_matchesFuel(name.toLowerCase(), fuelKey)) continue;
          final amount = _parseAmount(region['amount'] ?? region['price']);
          if (_isValidPrice(amount)) amounts.add(amount!);
        }
      }
      if (amounts.isEmpty) return null;

      return amounts.reduce((sum, amount) => sum + amount) / amounts.length;
    } on FormatException catch (error) {
      debugPrint('Could not parse OPET price response: $error');
      return null;
    } catch (error) {
      debugPrint('Unexpected OPET response shape: $error');
      return null;
    }
  }

  static String _normalizeFuelType(String fuelType) {
    final normalized = fuelType.toLowerCase();
    if (normalized.contains('lpg') || normalized.contains('otogaz')) {
      return 'lpg';
    }
    if (normalized.contains('benzin') || normalized.contains('gasoline')) {
      return 'gasoline';
    }
    return 'diesel';
  }

  static bool _matchesFuel(String name, String fuelKey) {
    return switch (fuelKey) {
      'gasoline' =>
        name.contains('benzin') ||
            name.contains('kurşunsuz') ||
            name.contains('kursunsuz'),
      'diesel' => name.contains('motorin') || name.contains('dizel'),
      'lpg' => name.contains('lpg') || name.contains('otogaz'),
      _ => false,
    };
  }

  static double? _parseAmount(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) {
      return double.tryParse(value.trim().replaceAll(',', '.'));
    }
    return null;
  }

  static bool _isValidPrice(double? price) =>
      price != null && price.isFinite && price > 0 && price <= 500;

  static String _manualKey(String provinceCode, String fuelKey) =>
      'manual_fuel_price_${provinceCode}_$fuelKey';

  static String _cachedKey(String provinceCode, String fuelKey) =>
      'cached_fuel_price_${provinceCode}_$fuelKey';

  static String _fetchedKey(String provinceCode, String fuelKey) =>
      'last_fuel_fetch_${provinceCode}_$fuelKey';
}
