import 'dart:async';

import 'package:flutter/services.dart';

class BluetoothConnectionEvent {
  const BluetoothConnectionEvent({
    required this.deviceName,
    required this.connected,
  });

  final String deviceName;
  final bool connected;
}

abstract class BluetoothService {
  Stream<bool> connectionStream(String deviceName);
  bool get isConnected;
  void dispose();
}

class PlatformBluetoothService implements BluetoothService {
  static const EventChannel _channel = EventChannel(
    'com.fueltracker.fuel_tracker/bluetooth_events',
  );

  final StreamController<BluetoothConnectionEvent> _events =
      StreamController<BluetoothConnectionEvent>.broadcast();
  final Map<String, bool> _deviceStates = {};
  StreamSubscription<Object?>? _subscription;

  PlatformBluetoothService() {
    _subscription = _channel.receiveBroadcastStream().listen(
      _handleEvent,
      onError: (Object error, StackTrace stackTrace) {
        _events.addError(error, stackTrace);
      },
    );
  }

  void _handleEvent(Object? rawEvent) {
    if (rawEvent is! Map) return;
    final name = rawEvent['name'];
    final connected = rawEvent['connected'];
    if (name is! String || connected is! bool || name.trim().isEmpty) return;

    _deviceStates[name.toLowerCase()] = connected;
    _events.add(
      BluetoothConnectionEvent(deviceName: name, connected: connected),
    );
  }

  @override
  Stream<bool> connectionStream(String deviceName) async* {
    final key = deviceName.trim().toLowerCase();
    if (key.isEmpty) return;
    final current = _deviceStates[key];
    if (current != null) yield current;
    yield* _events.stream
        .where((event) => event.deviceName.trim().toLowerCase() == key)
        .map((event) => event.connected)
        .distinct();
  }

  @override
  bool get isConnected => _deviceStates.values.any((connected) => connected);

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    unawaited(_events.close());
  }
}
