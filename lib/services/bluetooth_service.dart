import 'dart:async';

/// Bluetooth bağlantı durumunu dinleyen soyut servis.
///
/// Gerçek implementasyon ileride `flutter_blue_plus` veya
/// platform channel ile sağlanabilir. Şimdilik [MockBluetoothService]
/// ile test edilir.
abstract class BluetoothService {
  /// Belirtilen cihaz adına bağlantı durumu stream'i.
  /// `true` = bağlı, `false` = bağlı değil.
  Stream<bool> connectionStream(String deviceName);

  /// Anlık bağlantı durumu.
  bool get isConnected;

  /// Kaynakları serbest bırakır.
  void dispose();
}

// =============================================================================
// Mock Implementasyon (Test / Simülasyon)
// =============================================================================

/// Manuel tetikleme ile Bluetooth bağlantısını simüle eder.
///
/// UI'daki "Sürüşü Başlat / Bitir" butonları bu servisi kullanarak
/// Bluetooth olmadan sürüş akışını test edebilmenizi sağlar.
class MockBluetoothService implements BluetoothService {
  final _controller = StreamController<bool>.broadcast();
  bool _isConnected = false;

  @override
  Stream<bool> connectionStream(String deviceName) => _controller.stream;

  @override
  bool get isConnected => _isConnected;

  /// Bluetooth bağlantısını simüle eder.
  void simulateConnect() {
    _isConnected = true;
    _controller.add(true);
  }

  /// Bluetooth bağlantı kesintisini simüle eder.
  void simulateDisconnect() {
    _isConnected = false;
    _controller.add(false);
  }

  @override
  void dispose() {
    _controller.close();
  }
}
