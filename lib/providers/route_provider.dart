import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../models/vehicle_model.dart';
import '../services/route_service.dart';
import '../services/saved_places_service.dart';

final routeServiceProvider = Provider<RouteService>((ref) {
  final service = RouteService(client: http.Client());
  ref.onDispose(service.close);
  return service;
});

final plannedRouteProvider = StateProvider<DrivingRoute?>((ref) => null);
final routeDestinationRequestProvider = StateProvider<SavedPlace?>(
  (ref) => null,
);

class RouteLocationException implements Exception {
  const RouteLocationException(
    this.message, {
    this.canOpenSettings = false,
    this.openApplicationSettings = false,
  });

  final String message;
  final bool canOpenSettings;
  final bool openApplicationSettings;

  @override
  String toString() => message;
}

Future<LatLng> resolveRouteOrigin({LatLng? currentLocation}) async {
  if (_isValidLocation(currentLocation)) return currentLocation!;

  if (!await Geolocator.isLocationServiceEnabled()) {
    throw const RouteLocationException(
      'Konum hizmeti kapalı. Rota oluşturmak için konum hizmetini açın.',
      canOpenSettings: true,
    );
  }

  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission == LocationPermission.deniedForever) {
    throw const RouteLocationException(
      'Konum izni kalıcı olarak kapalı. Uygulama ayarlarından konum iznini açın.',
      canOpenSettings: true,
      openApplicationSettings: true,
    );
  }
  if (permission == LocationPermission.denied) {
    throw const RouteLocationException(
      'Rota oluşturmak için konum izni gerekiyor.',
    );
  }

  try {
    final lastKnown = await Geolocator.getLastKnownPosition();
    if (lastKnown != null &&
        _isValidCoordinates(lastKnown.latitude, lastKnown.longitude)) {
      return LatLng(lastKnown.latitude, lastKnown.longitude);
    }
  } catch (error) {
    debugPrint(
      'Last known location unavailable; requesting current GPS: $error',
    );
  }

  try {
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 5),
      ),
    );
    if (_isValidCoordinates(position.latitude, position.longitude)) {
      return LatLng(position.latitude, position.longitude);
    }
  } on LocationServiceDisabledException {
    throw const RouteLocationException(
      'Konum hizmeti kapalı. Cihaz ayarlarından konumu açın.',
      canOpenSettings: true,
    );
  } catch (error) {
    throw RouteLocationException(
      'GPS konumu 5 saniye içinde alınamadı. Konumun açık olduğundan emin olup yeniden deneyin. ($error)',
    );
  }

  throw const RouteLocationException(
    'Cihaz geçerli bir GPS konumu döndürmedi. Yeniden deneyin.',
  );
}

bool _isValidLocation(LatLng? location) =>
    location != null &&
    _isValidCoordinates(location.latitude, location.longitude);

bool _isValidCoordinates(double latitude, double longitude) =>
    latitude.isFinite &&
    longitude.isFinite &&
    latitude >= -90 &&
    latitude <= 90 &&
    longitude >= -180 &&
    longitude <= 180;

class RouteFuelEstimate {
  const RouteFuelEstimate({
    required this.consumptionLPer100Km,
    required this.fuelCostTry,
    required this.usesHighwayConsumption,
  });

  final double consumptionLPer100Km;
  final double fuelCostTry;
  final bool usesHighwayConsumption;
}

RouteFuelEstimate? estimateRouteFuel({
  required DrivingRoute route,
  required Vehicle? vehicle,
  required double fuelPricePerLiter,
}) {
  if (vehicle == null ||
      !route.distanceKm.isFinite ||
      route.distanceKm <= 0 ||
      !fuelPricePerLiter.isFinite ||
      fuelPricePerLiter <= 0) {
    return null;
  }

  final averageSpeedKmh = route.durationSeconds > 0
      ? route.distanceMeters / route.durationSeconds * 3.6
      : 0.0;
  final usesHighwayConsumption =
      route.distanceKm >= 20 ||
      (route.distanceKm >= 12 && averageSpeedKmh >= 60);
  final cityConsumption =
      vehicle.cityConsumption.isFinite && vehicle.cityConsumption > 0
      ? vehicle.cityConsumption
      : vehicle.baseFuelConsumption;
  final highwayConsumption =
      vehicle.highwayConsumption.isFinite && vehicle.highwayConsumption > 0
      ? vehicle.highwayConsumption
      : vehicle.baseFuelConsumption;
  final consumptionLPer100Km = usesHighwayConsumption
      ? highwayConsumption
      : cityConsumption;
  if (!consumptionLPer100Km.isFinite ||
      consumptionLPer100Km <= 0 ||
      !cityConsumption.isFinite ||
      cityConsumption <= 0 ||
      !highwayConsumption.isFinite ||
      highwayConsumption <= 0) {
    return null;
  }

  final fuelCostTry =
      route.distanceKm / 100 * consumptionLPer100Km * fuelPricePerLiter;
  if (!fuelCostTry.isFinite) return null;

  return RouteFuelEstimate(
    consumptionLPer100Km: consumptionLPer100Km,
    fuelCostTry: fuelCostTry,
    usesHighwayConsumption: usesHighwayConsumption,
  );
}

double fallbackFuelPriceFor(String fuelType) {
  final normalized = fuelType.toLowerCase();
  if (normalized.contains('lpg') || normalized.contains('otogaz')) return 29.0;
  if (normalized.contains('benzin')) return 48.0;
  return 50.0;
}

class PlaceSearchRequest {
  const PlaceSearchRequest({required this.query, this.location});

  final String query;
  final LatLng? location;

  @override
  bool operator ==(Object other) =>
      other is PlaceSearchRequest &&
      other.query == query &&
      other.location?.latitude == location?.latitude &&
      other.location?.longitude == location?.longitude;

  @override
  int get hashCode =>
      Object.hash(query, location?.latitude, location?.longitude);
}

final placeSearchProvider = FutureProvider.autoDispose
    .family<List<PlaceSearchResult>, PlaceSearchRequest>(
      (ref, request) => ref
          .watch(routeServiceProvider)
          .searchPlaces(request.query, location: request.location),
    );
