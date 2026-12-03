import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'package:fuel_tracker/services/radar_service.dart';

void main() {
  test('finds and sorts fixed cameras near route geometry', () {
    final service = RadarService();

    final matches = service.getCamerasNearRoute(const [
      LatLng(39.9334, 32.75),
      LatLng(39.9334, 32.80),
    ]);

    expect(matches, isNotEmpty);
    expect(matches.any((match) => match.camera.name == 'E-5 Batıkent'), isTrue);
    expect(
      matches.every((match) => match.distanceFromRouteMeters <= 200),
      isTrue,
    );
  });

  test('does not highlight cameras far from the route', () {
    final matches = RadarService().getCamerasNearRoute(const [
      LatLng(41.0, 29.0),
      LatLng(41.001, 29.001),
    ]);

    expect(matches, isEmpty);
  });
}
