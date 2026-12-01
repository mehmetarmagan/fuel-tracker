import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

final fuelPriceServiceProvider = Provider((ref) => FuelPriceService());

/// Opet açık API'sinden günde bir kez (00:05 sonrası) güncel motorin
/// fiyatını çeker; gün içindeki tüm sürüşlerde yerel önbellekten döner.
///
/// Önbellek anahtarları:
///   - `cached_fuel_price_try`   : double — son başarılı çekim fiyatı
///   - `last_fuel_fetch_epoch_ms`: int    — son başarılı çekim zamanı (epoch ms)
///   - `manual_fuel_price_try`   : double — kullanıcının elle girdiği değer (0 = kapalı)
class FuelPriceService {
  static const String _cachedPriceKey = 'cached_fuel_price_try';
  static const String _lastFetchKey = 'last_fuel_fetch_epoch_ms';
  static const String _manualPriceKey = 'manual_fuel_price_try';

  static const double _fallbackPrice = 45.50;

  // Opet: Ankara (06) dizel fiyatı — ProvinceCode değiştirilebilir
  static const String _opetUrl =
      'https://api.opet.com.tr/api/fuelprices/prices?ProvinceCode=06';

  // Timeout: ağ isteği en fazla 5 saniye beklesin
  static const _httpTimeout = Duration(seconds: 5);

  // ---------------------------------------------------------------------------
  // Dışarıya açık API
  // ---------------------------------------------------------------------------

  /// Güncel motorin fiyatını döndürür (₺/Litre).
  ///
  /// Öncelik sırası:
  ///   1. Kullanıcı elle girdiyse → manuel değer
  ///   2. Bugün 00:05 geçildi ve henüz çekilmediyse → Opet API
  ///   3. Önbellekte geçerli fiyat varsa → önbellek
  ///   4. Hiçbiri yoksa → fallback 45.50 ₺
  Future<double> getDieselPrice() async {
    final prefs = await SharedPreferences.getInstance();

    // 1. Manuel override
    final manual = prefs.getDouble(_manualPriceKey) ?? 0.0;
    if (manual > 0) return manual;

    // 2. 00:05 kuralı — Bugün için zaten çektik mi?
    if (_shouldFetch(prefs)) {
      final fetched = await _fetchFromOpet();
      if (fetched != null) {
        await prefs.setDouble(_cachedPriceKey, fetched);
        await prefs.setInt(_lastFetchKey, DateTime.now().millisecondsSinceEpoch);
        return fetched;
      }
    }

    // 3. Önbellek
    final cached = prefs.getDouble(_cachedPriceKey);
    if (cached != null && cached > 0) return cached;

    // 4. Fallback
    return _fallbackPrice;
  }

  /// Eski `getFuelPrice()` adını da destekle (geriye dönük uyumluluk).
  Future<double> getFuelPrice() => getDieselPrice();

  /// Kullanıcının elle girdiği fiyatı kaydet.
  /// `price <= 0` verilerek manuel override temizlenebilir.
  Future<void> setManualPrice(double price) async {
    final prefs = await SharedPreferences.getInstance();
    if (price > 0) {
      await prefs.setDouble(_manualPriceKey, price);
    } else {
      await prefs.remove(_manualPriceKey);
    }
  }

  /// Geriye dönük uyumluluk: SettingsScreen hâlâ `setFuelPrice` çağırıyorsa
  Future<void> setFuelPrice(double price) => setManualPrice(price);

  // ---------------------------------------------------------------------------
  // Yardımcı: 00:05 çekim zamanı kontrolü
  // ---------------------------------------------------------------------------

  bool _shouldFetch(SharedPreferences prefs) {
    final now = DateTime.now();

    // Gün 00:05'i geçmedi mi?
    final cutoff = DateTime(now.year, now.month, now.day, 0, 5);
    if (now.isBefore(cutoff)) return false;

    // Bu gün içinde zaten çekildi mi?
    final lastMs = prefs.getInt(_lastFetchKey) ?? 0;
    if (lastMs == 0) return true; // İlk çalıştırma

    final lastFetch = DateTime.fromMillisecondsSinceEpoch(lastMs);
    // lastFetch bugünkü 00:05'ten ÖNCE mi idi → yeniden çek
    return lastFetch.isBefore(cutoff);
  }

  // ---------------------------------------------------------------------------
  // Opet API çağrısı
  // ---------------------------------------------------------------------------

  Future<double?> _fetchFromOpet() async {
    try {
      final response = await http
          .get(Uri.parse(_opetUrl))
          .timeout(_httpTimeout);

      if (response.statusCode == 200) {
        return _parseOpetResponse(response.body);
      }
    } on TimeoutException {
      // Timeout — sessizce önbelleğe dön
    } on SocketException {
      // İnternet yok — sessizce önbelleğe dön
    } catch (_) {
      // Diğer hatalar
    }
    return null;
  }

  /// Opet API yanıtından motorin (Dizel) fiyatını çıkarır.
  ///
  /// Gerçek Opet API yanıt yapısı (iki olası format):
  ///
  /// Format A — `productName` + `amount`  (gerçek Opet API):
  /// ```json
  /// [ { "productName": "Motorin", "amount": 45.50 }, ... ]
  /// ```
  ///
  /// Format B — `fuelType` + `price`  (geriye dönük uyumluluk):
  /// ```json
  /// [ { "fuelType": "Motorin", "price": 45.50 }, ... ]
  /// ```
  double? _parseOpetResponse(String body) {
    try {
      final dynamic decoded = json.decode(body);
      final List<dynamic> list = decoded is List
          ? decoded
          : ((decoded['data'] ?? decoded['Data'] ?? []) as List<dynamic>);

      for (final item in list) {
        // Format A: productName / amount  (gerçek Opet API)
        final productName =
            (item['productName'] ?? item['ProductName'] ?? '').toString().toLowerCase();
        if (productName.contains('motorin') || productName.contains('dizel')) {
          final amount = item['amount'] ?? item['Amount'];
          if (amount != null) return (amount as num).toDouble();
        }

        // Format B: fuelType / price  (geriye dönük uyumluluk)
        final fuelType =
            (item['fuelType'] ?? item['FuelType'] ?? '').toString().toLowerCase();
        if (fuelType.contains('motorin') || fuelType.contains('dizel')) {
          final price = item['price'] ?? item['Price'];
          if (price != null) return (price as num).toDouble();
        }
      }
    } catch (_) {}
    return null;
  }
}
