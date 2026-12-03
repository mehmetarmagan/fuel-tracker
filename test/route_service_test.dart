import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

import 'package:fuel_tracker/services/route_service.dart';

void main() {
  group('RouteService', () {
    test('normalizes query and parses nearby Photon GeoJSON results', () async {
      final requests = <Uri>[];
      final service = RouteService(
        client: MockClient((request) async {
          requests.add(request.url);
          if (request.url.host == 'photon.komoot.io') {
            expect(request.url.queryParameters['q'], "Ankara McDonald's Yuva");
            expect(request.url.queryParameters['lat'], '39.933400');
            expect(request.url.queryParameters['lon'], '32.859700');
            expect(
              request.headers['user-agent'],
              'FuelTracker/1.0 (com.fueltracker.fuel_tracker)',
            );
            return _jsonResponse({
              'type': 'FeatureCollection',
              'features': [
                _photonFeature(
                  longitude: 32.8598,
                  latitude: 39.9335,
                  properties: {
                    'name': 'McDonalds',
                    'street': 'Yuva Sokak',
                    'suburb': 'Yuva',
                    'district': 'Yenimahalle',
                    'city': 'Ankara',
                  },
                ),
              ],
            });
          }
          expect(request.url.host, 'nominatim.openstreetmap.org');
          expect(request.url.queryParameters['countrycodes'], 'tr');
          expect(request.url.queryParameters['accept-language'], 'tr');
          return _jsonResponse([]);
        }),
      );
      addTearDown(service.close);

      final results = await service.searchPlaces(
        'Ankara   Yuva McDonalds',
        location: const LatLng(39.9334, 32.8597),
      );

      expect(requests.map((uri) => uri.host), [
        'photon.komoot.io',
        'nominatim.openstreetmap.org',
      ]);
      expect(results, hasLength(1));
      expect(results.single.name, "McDonald's");
      expect(
        results.single.displayName,
        'Yuva Sokak, Yuva, Yenimahalle, Ankara',
      );
      expect(results.single.distanceMeters, lessThan(20));
      expect(
        RouteService.normalizeSearchQuery('Yuva Ankara McDonalds'),
        "Ankara McDonald's Yuva",
      );
      expect(
        RouteService.normalizeSearchQuery('Yuva mc donalds'),
        "McDonald's Yuva",
      );
    });

    test(
      'merges reordered Photon and Nominatim results without duplicates',
      () async {
        final service = RouteService(
          client: MockClient((request) async {
            if (request.url.host == 'photon.komoot.io') {
              return _jsonResponse({
                'type': 'FeatureCollection',
                'features': [
                  _photonFeature(
                    longitude: 32.85,
                    latitude: 39.92,
                    properties: {
                      'name': "McDonald's",
                      'suburb': 'Yuva',
                      'city': 'Ankara',
                    },
                  ),
                  _photonFeature(
                    longitude: 32.86,
                    latitude: 39.93,
                    properties: {'name': 'McDonalds', 'city': 'Ankara'},
                  ),
                ],
              });
            }

            expect(request.url.queryParameters['q'], "Ankara McDonald's Yuva");
            return _jsonResponse([
              {
                'lat': '39.920001',
                'lon': '32.850001',
                'name': "McDonald's",
                'display_name': "McDonald's, Yuva, Yenimahalle, Ankara",
                'address': {
                  'name': "McDonald's",
                  'suburb': 'Yuva',
                  'city_district': 'Yenimahalle',
                  'city': 'Ankara',
                },
              },
              {
                'lat': '39.94',
                'lon': '32.87',
                'name': 'Yuva Parkı',
                'display_name': 'Yuva Parkı, Yenimahalle, Ankara',
                'address': {
                  'name': 'Yuva Parkı',
                  'suburb': 'Yuva',
                  'city_district': 'Yenimahalle',
                  'city': 'Ankara',
                },
              },
            ]);
          }),
        );
        addTearDown(service.close);

        final results = await service.searchPlaces('Yuva McDonalds Ankara');

        expect(results, hasLength(3));
        expect(results.map((result) => result.name).toSet(), {
          "McDonald's",
          'Yuva Parkı',
        });
        expect(results[1].name, 'Yuva Parkı');
        expect(results[1].displayName, 'Yuva, Yenimahalle, Ankara');
        expect(results.last.name, "McDonald's");
      },
    );

    test(
      'filters foreign country and out-of-Turkey results from both providers',
      () async {
        final service = RouteService(
          client: MockClient((request) async {
            if (request.url.host == 'photon.komoot.io') {
              return _jsonResponse({
                'type': 'FeatureCollection',
                'features': [
                  _photonFeature(
                    longitude: 32.86,
                    latitude: 39.93,
                    properties: {
                      'name': 'Türkiye içi',
                      'country': 'Türkiye',
                      'countrycode': 'tr',
                    },
                  ),
                  _photonFeature(
                    longitude: 32.87,
                    latitude: 39.94,
                    properties: {
                      'name': 'Yanlış ülke',
                      'country': 'Germany',
                      'countrycode': 'de',
                    },
                  ),
                  _photonFeature(
                    longitude: 13.4,
                    latitude: 52.5,
                    properties: {'name': 'Yurt dışı'},
                  ),
                ],
              });
            }
            expect(request.url.queryParameters['countrycodes'], 'tr');
            expect(request.url.queryParameters['accept-language'], 'tr');
            return _jsonResponse([
              {
                'lat': '39.94',
                'lon': '32.87',
                'name': 'Hatalı ülke metni',
                'display_name': 'Ankara, Türkiye',
                'address': {'country': 'Germany', 'country_code': 'de'},
              },
              {
                'lat': '52.5',
                'lon': '13.4',
                'name': 'Yurt dışı',
                'display_name': 'Berlin, Germany',
                'address': {'country': 'Germany', 'country_code': 'de'},
              },
            ]);
          }),
        );
        addTearDown(service.close);

        final results = await service.searchPlaces('Türkiye');

        expect(results, hasLength(1));
        expect(results.single.name, 'Türkiye içi');
      },
    );

    test(
      'falls back to the requested neighborhood and nearby brand branches',
      () async {
        final photonQueries = <String>[];
        final nominatimQueries = <String>[];
        final service = RouteService(
          client: MockClient((request) async {
            final query = request.url.queryParameters['q']!;
            if (request.url.host == 'photon.komoot.io') {
              photonQueries.add(query);
              if (query == "McDonald's Yuva") {
                return _jsonResponse({
                  'type': 'FeatureCollection',
                  'features': [],
                });
              }
              if (query == 'yuva') {
                return _jsonResponse({
                  'type': 'FeatureCollection',
                  'features': [
                    _photonFeature(
                      longitude: 32.85,
                      latitude: 39.92,
                      properties: {
                        'name': 'Yuva',
                        'city': 'Ankara',
                        'country': 'Türkiye',
                        'countrycode': 'tr',
                      },
                    ),
                  ],
                });
              }
              if (query == "McDonald's") {
                return _jsonResponse({
                  'type': 'FeatureCollection',
                  'features': [
                    _photonFeature(
                      longitude: 32.851,
                      latitude: 39.921,
                      properties: {
                        'name': "McDonald's",
                        'city': 'Ankara',
                        'country': 'Türkiye',
                        'countrycode': 'tr',
                      },
                    ),
                  ],
                });
              }
              return _jsonResponse({
                'type': 'FeatureCollection',
                'features': [],
              });
            }

            nominatimQueries.add(query);
            return _jsonResponse([]);
          }),
        );
        addTearDown(service.close);

        final results = await service.searchPlaces(
          'Yuva McDonalds',
          location: const LatLng(39.9, 32.8),
        );

        expect(photonQueries, contains('yuva'));
        expect(photonQueries, contains("McDonald's"));
        expect(nominatimQueries, contains('yuva'));
        expect(nominatimQueries, contains("McDonald's"));
        expect(results.first.name, "McDonald's");
        expect(results.first.displayName, contains('Yuva'));
        expect(results.first.distanceMeters, isNotNull);
      },
    );

    test(
      'returns a locality center when no matching POI exists nearby',
      () async {
        final service = RouteService(
          client: MockClient((request) async {
            final query = request.url.queryParameters['q'];
            if (request.url.host == 'photon.komoot.io') {
              if (query == "McDonald's Yuva") {
                return _jsonResponse({
                  'type': 'FeatureCollection',
                  'features': [],
                });
              }
              if (query == 'yuva') {
                return _jsonResponse({
                  'type': 'FeatureCollection',
                  'features': [
                    _photonFeature(
                      longitude: 32.85,
                      latitude: 39.92,
                      properties: {
                        'name': 'Yuva',
                        'city': 'Ankara',
                        'country': 'Türkiye',
                        'countrycode': 'tr',
                      },
                    ),
                  ],
                });
              }
              return _jsonResponse({
                'type': 'FeatureCollection',
                'features': [],
              });
            }
            if (query == "McDonald's Yuva" || query == "McDonald's") {
              return _jsonResponse([]);
            }
            if (query == 'yuva') {
              return _jsonResponse([
                {
                  'lat': '39.92',
                  'lon': '32.85',
                  'name': 'Yuva',
                  'display_name': 'Yuva, Ankara, Türkiye',
                  'address': {
                    'country': 'Türkiye',
                    'country_code': 'tr',
                    'city': 'Ankara',
                  },
                },
              ]);
            }
            return _jsonResponse([]);
          }),
        );
        addTearDown(service.close);

        final results = await service.searchPlaces(
          'Yuva McDonalds',
          location: const LatLng(39.9, 32.8),
        );

        expect(results, hasLength(1));
        expect(results.single.name, 'Yuva');
        expect(results.single.displayName, contains('Bölge merkezi'));
        expect(results.single.distanceMeters, isNotNull);
      },
    );

    test(
      'ranks distinctive neighborhood matches ahead of closer brand matches',
      () async {
        final service = RouteService(
          client: MockClient((request) async {
            if (request.url.host == 'photon.komoot.io') {
              return _jsonResponse({
                'type': 'FeatureCollection',
                'features': [
                  _photonFeature(
                    longitude: 32.8598,
                    latitude: 39.9335,
                    properties: {'name': "McDonald's", 'city': 'Ankara'},
                  ),
                ],
              });
            }
            return _jsonResponse([
              {
                'lat': '39.9500',
                'lon': '32.9000',
                'name': "McDonald's",
                'display_name': "McDonald's, Yuva, Yenimahalle, Ankara",
                'address': {
                  'name': "McDonald's",
                  'suburb': 'Yuva',
                  'city_district': 'Yenimahalle',
                  'city': 'Ankara',
                },
              },
            ]);
          }),
        );
        addTearDown(service.close);

        final results = await service.searchPlaces(
          'Ankara Yuva McDonalds',
          location: const LatLng(39.9334, 32.8597),
        );

        expect(results, hasLength(2));
        expect(results.first.displayName, contains('Yuva'));
        expect(results.first.distanceMeters, greaterThan(1000));
      },
    );

    test(
      'queries Photon and Nominatim concurrently and merges both responses',
      () async {
        final photonResponse = Completer<http.Response>();
        final nominatimStarted = Completer<void>();
        final service = RouteService(
          client: MockClient((request) {
            if (request.url.host == 'photon.komoot.io') {
              return photonResponse.future;
            }
            if (!nominatimStarted.isCompleted) nominatimStarted.complete();
            return Future.value(_jsonResponse([]));
          }),
        );
        addTearDown(service.close);

        final search = service.searchPlaces('Ankara Yuva McDonalds');
        await nominatimStarted.future.timeout(const Duration(seconds: 3));
        photonResponse.complete(
          _jsonResponse({
            'type': 'FeatureCollection',
            'features': [
              for (var index = 0; index < 4; index++)
                _photonFeature(
                  longitude: 32.85 + index * 0.01,
                  latitude: 39.92 + index * 0.01,
                  properties: {'name': "McDonald's", 'city': 'Ankara'},
                ),
            ],
          }),
        );

        final results = await search;
        expect(results, hasLength(4));
      },
    );

    test(
      'falls back to Nominatim when Photon returns a network error',
      () async {
        final service = RouteService(
          client: MockClient((request) async {
            if (request.url.host == 'photon.komoot.io') {
              return http.Response('unavailable', 503);
            }
            expect(request.url.host, 'nominatim.openstreetmap.org');
            expect(
              request.headers['user-agent'],
              'FuelTracker/1.0 (com.fueltracker.fuel_tracker)',
            );
            return _jsonResponse([
              {
                'lat': '39.9208',
                'lon': '32.8541',
                'name': 'Kızılay',
                'display_name': 'Kızılay, Çankaya, Ankara, Türkiye',
                'address': {
                  'name': 'Kızılay',
                  'suburb': 'Kızılay',
                  'city_district': 'Çankaya',
                  'city': 'Ankara',
                },
              },
            ]);
          }),
        );
        addTearDown(service.close);

        final results = await service.searchPlaces('Ankara Kızılay');

        expect(results, hasLength(1));
        expect(results.single.name, 'Kızılay');
        expect(results.single.displayName, 'Çankaya, Ankara');
      },
    );

    test('parses OSRM driving geometry, distance, and duration', () async {
      final service = RouteService(
        client: MockClient((request) async {
          expect(request.url.host, 'router.project-osrm.org');
          expect(request.url.path, contains('/route/v1/driving/'));
          return _jsonResponse({
            'code': 'Ok',
            'routes': [
              {
                'distance': 12500,
                'duration': 900,
                'geometry': {
                  'type': 'LineString',
                  'coordinates': [
                    [32.85, 39.92],
                    [32.86, 39.93],
                  ],
                },
              },
            ],
          });
        }),
      );
      addTearDown(service.close);

      final route = await service.getDrivingRoute(
        origin: const LatLng(39.92, 32.85),
        destination: const LatLng(39.93, 32.86),
        destinationName: 'Hedef',
      );

      expect(route.distanceKm, 12.5);
      expect(route.durationMinutes, 15);
      expect(route.points, hasLength(2));
      expect(route.destinationName, 'Hedef');
    });

    test('rejects invalid coordinates before requesting OSRM', () async {
      final service = RouteService(
        client: MockClient((request) async {
          fail('Invalid coordinates must not make a network request.');
        }),
      );
      addTearDown(service.close);

      expect(
        service.getDrivingRoute(
          origin: const LatLng(91, 32),
          destination: const LatLng(39, 32),
          destinationName: 'Hedef',
        ),
        throwsA(isA<RouteServiceException>()),
      );
    });
  });
}

http.Response _jsonResponse(Object json) => http.Response.bytes(
  utf8.encode(jsonEncode(json)),
  200,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _photonFeature({
  required double longitude,
  required double latitude,
  required Map<String, dynamic> properties,
}) => {
  'type': 'Feature',
  'geometry': {
    'type': 'Point',
    'coordinates': [longitude, latitude],
  },
  'properties': properties,
};
