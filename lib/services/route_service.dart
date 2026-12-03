import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class PlaceSearchResult {
  const PlaceSearchResult({
    required this.name,
    required this.displayName,
    required this.location,
    this.distanceMeters,
  });

  final String name;
  final String displayName;
  final LatLng location;
  final double? distanceMeters;
}

class DrivingRoute {
  const DrivingRoute({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.destinationName,
  });

  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;
  final String destinationName;

  double get distanceKm => distanceMeters / 1000;
  double get durationMinutes => durationSeconds / 60;
}

class RouteService {
  RouteService({http.Client? client}) : _client = client ?? http.Client();

  static const _timeout = Duration(seconds: 12);
  static const _headers = {
    'Accept': 'application/json',
    'User-Agent': 'FuelTracker/1.0 (com.fueltracker.fuel_tracker)',
  };
  static final _distance = Distance();
  static DateTime? _lastNominatimRequestAt;
  static Future<void> _nominatimRequestQueue = Future<void>.value();

  final http.Client _client;

  Future<List<PlaceSearchResult>> searchPlaces(
    String query, {
    LatLng? location,
  }) async {
    final normalizedQuery = normalizeSearchQuery(query);
    if (normalizedQuery.length < 3) return const [];
    final queryTokens = _tokenize(normalizedQuery).toSet();
    final localityTokens =
        queryTokens
            .where(
              (token) =>
                  !_genericSearchTerms.contains(token) &&
                  !_businessSearchTerms.contains(token),
            )
            .toList()
          ..sort();
    final localityQuery = localityTokens.join(' ');
    final businessTokens =
        queryTokens.where(_businessSearchTerms.contains).toList()..sort();
    final businessQuery = normalizeSearchQuery(businessTokens.join(' '));

    Future<_PlaceSearchAttempt> attempt(
      Future<List<PlaceSearchResult>> Function() search,
    ) async {
      try {
        return _PlaceSearchAttempt(results: await search());
      } catch (error) {
        return _PlaceSearchAttempt(error: error);
      }
    }

    final attempts = await Future.wait([
      attempt(() => _searchPhoton(normalizedQuery, location)),
      attempt(() => _searchNominatim(normalizedQuery, location)),
    ]);
    final photon = attempts[0];
    final nominatim = attempts[1];

    if (photon.error != null && nominatim.error != null) {
      throw RouteServiceException(
        'Yer arama kaynaklarına ulaşılamadı '
        '(Photon: ${photon.error}, Nominatim: ${nominatim.error}).',
      );
    }

    var mergedResults = _mergeResults(photon.results, nominatim.results);
    final requiredLocalityMatches = (localityTokens.length * 3 + 3) ~/ 4;
    final hasLocalityMatch =
        localityTokens.isEmpty ||
        mergedResults.any((result) {
          final localityMatches =
              _matchedTokenCount(result, localityTokens) >=
              requiredLocalityMatches;
          final placeMatches =
              businessTokens.isEmpty ||
              _matchedTokenCount(result, businessTokens) > 0;
          return localityMatches && placeMatches;
        });
    LatLng? localityCenter;
    if (!hasLocalityMatch &&
        localityQuery.isNotEmpty &&
        businessQuery.isNotEmpty) {
      final localityAttempts = await Future.wait([
        attempt(() => _searchPhoton(localityQuery, location)),
        attempt(() => _searchNominatim(localityQuery, location)),
      ]);
      final localityResults = _rankResults(
        _mergeResults(localityAttempts[0].results, localityAttempts[1].results),
        localityQuery,
        location,
      );
      if (localityResults.isNotEmpty) {
        localityCenter = localityResults.first.location;
        final nearbyAttempts = await Future.wait([
          attempt(() => _searchPhoton(businessQuery, localityCenter)),
          attempt(() => _searchNominatim(businessQuery, localityCenter)),
        ]);
        var nearbyResults =
            _mergeResults(nearbyAttempts[0].results, nearbyAttempts[1].results)
                .where((result) {
                  return _haversineMeters(localityCenter!, result.location) <=
                      15000;
                })
                .map((result) {
                  final context = localityResults.first.displayName.isEmpty
                      ? localityResults.first.name
                      : '${localityResults.first.name}, '
                            '${localityResults.first.displayName}';
                  final displayName = result.displayName.isEmpty
                      ? 'Yakınında: $context'
                      : 'Yakınında: $context · ${result.displayName}';
                  return PlaceSearchResult(
                    name: result.name,
                    displayName: displayName,
                    location: result.location,
                    distanceMeters: location == null
                        ? null
                        : _haversineMeters(location, result.location),
                  );
                })
                .toList();
        if (nearbyResults.isEmpty) {
          final locality = localityResults.first;
          nearbyResults = [
            PlaceSearchResult(
              name: locality.name,
              displayName: locality.displayName.isEmpty
                  ? 'Bölge merkezi'
                  : '${locality.displayName} · Bölge merkezi',
              location: locality.location,
              distanceMeters: location == null
                  ? null
                  : _haversineMeters(location, locality.location),
            ),
          ];
        }
        mergedResults = _mergeResults(mergedResults, nearbyResults);
      }
    }

    return _rankResults(
      mergedResults,
      normalizedQuery,
      location,
      proximityLocation: localityCenter,
    );
  }

  static String normalizeSearchQuery(String query) {
    var normalized = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    normalized = normalized.replaceAll(
      RegExp(r"\bmc\s*donald(?:\s*'?s)?\b", caseSensitive: false),
      "McDonald's",
    );

    final tokens = normalized.split(' ').where((token) => token.isNotEmpty);
    final sortedTokens = tokens.toList()
      ..sort((a, b) => _foldText(a).compareTo(_foldText(b)));
    return sortedTokens.join(' ');
  }

  Future<List<PlaceSearchResult>> _searchPhoton(
    String query,
    LatLng? location,
  ) async {
    final parameters = <String, String>{
      'q': query,
      'limit': '20',
      'lang': 'tr',
      'bbox': '25.6,35.8,44.9,42.2',
    };
    if (location != null && _isValidLocation(location)) {
      parameters['lat'] = location.latitude.toStringAsFixed(6);
      parameters['lon'] = location.longitude.toStringAsFixed(6);
    }
    final uri = Uri.https('photon.komoot.io', '/api/', parameters);
    final response = await _client
        .get(uri, headers: _headers)
        .timeout(_timeout);
    if (response.statusCode != 200) {
      throw RouteServiceException(
        'Photon HTTP ${response.statusCode} yanıtı verdi.',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic> || decoded['features'] is! List) {
      throw const RouteServiceException('Photon yanıtı geçersiz.');
    }

    final results = <PlaceSearchResult>[];
    for (final feature in decoded['features'] as List) {
      if (feature is! Map<String, dynamic>) continue;
      final geometry = feature['geometry'];
      final coordinates = geometry is Map ? geometry['coordinates'] : null;
      final properties = feature['properties'];
      if (coordinates is! List ||
          coordinates.length < 2 ||
          properties is! Map<String, dynamic>) {
        continue;
      }

      final longitude = _finiteNumber(coordinates[0]);
      final latitude = _finiteNumber(coordinates[1]);
      if (longitude == null ||
          latitude == null ||
          latitude < -90 ||
          latitude > 90 ||
          longitude < -180 ||
          longitude > 180) {
        continue;
      }
      if (!_isInTurkey(
        latitude: latitude,
        longitude: longitude,
        country: properties['country'],
        countryCode: properties['countrycode'] ?? properties['country_code'],
      )) {
        continue;
      }

      final name = _photonName(properties);
      final resolvedName = _canonicalizeKnownPlaceName(name);
      final subtitle = _photonSubtitle(properties, resolvedName);
      if (resolvedName.isEmpty) continue;

      results.add(
        PlaceSearchResult(
          name: resolvedName,
          displayName: subtitle,
          location: LatLng(latitude, longitude),
          distanceMeters: location == null
              ? null
              : _haversineMeters(location, LatLng(latitude, longitude)),
        ),
      );
    }
    return results;
  }

  Future<List<PlaceSearchResult>> _searchNominatim(
    String query,
    LatLng? location,
  ) async {
    final parameters = <String, String>{
      'q': query,
      'format': 'jsonv2',
      'limit': '20',
      'addressdetails': '1',
      'countrycodes': 'tr',
      'accept-language': 'tr',
    };
    if (location != null && _isValidLocation(location)) {
      final latitudeDelta = 0.25;
      final longitudeDelta =
          latitudeDelta / _cosLatitude(location.latitude).abs().clamp(0.2, 1.0);
      parameters['viewbox'] = [
        location.longitude - longitudeDelta,
        location.latitude + latitudeDelta,
        location.longitude + longitudeDelta,
        location.latitude - latitudeDelta,
      ].join(',');
      parameters['bounded'] = '0';
    }

    final uri = Uri.https('nominatim.openstreetmap.org', '/search', parameters);
    final response = await _getNominatim(uri);
    if (response.statusCode != 200) {
      throw RouteServiceException(
        'Nominatim HTTP ${response.statusCode} yanıtı verdi.',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List) {
      throw const RouteServiceException('Nominatim yanıtı geçersiz.');
    }

    final results = <PlaceSearchResult>[];
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final latitude = _finiteNumber(item['lat']);
      final longitude = _finiteNumber(item['lon']);
      final displayName = item['display_name']?.toString().trim();
      if (latitude == null ||
          longitude == null ||
          latitude < -90 ||
          latitude > 90 ||
          longitude < -180 ||
          longitude > 180 ||
          displayName == null ||
          displayName.isEmpty) {
        continue;
      }
      final rawAddress = item['address'];
      final addressMap = rawAddress is Map<String, dynamic> ? rawAddress : null;
      if (!_isInTurkey(
        latitude: latitude,
        longitude: longitude,
        country: addressMap?['country'] ?? item['country'],
        countryCode:
            addressMap?['country_code'] ??
            item['country_code'] ??
            item['countrycodes'],
      )) {
        continue;
      }

      final name = _shortName(item, displayName);
      final address = _nominatimSubtitle(item, name, displayName);
      final resultLocation = LatLng(latitude, longitude);
      results.add(
        PlaceSearchResult(
          name: name,
          displayName: address,
          location: resultLocation,
          distanceMeters: location == null
              ? null
              : _haversineMeters(location, resultLocation),
        ),
      );
    }
    return results;
  }

  static List<PlaceSearchResult> _mergeResults(
    List<PlaceSearchResult> primary,
    List<PlaceSearchResult> fallback,
  ) {
    final merged = <PlaceSearchResult>[];
    for (final candidate in [...primary, ...fallback]) {
      final duplicate = merged.any((existing) {
        final sameName = _foldText(existing.name) == _foldText(candidate.name);
        final distance = _distance.as(
          LengthUnit.Meter,
          existing.location,
          candidate.location,
        );
        return (sameName && distance <= 100) || distance <= 5;
      });
      if (!duplicate) merged.add(candidate);
    }
    return merged;
  }

  static List<PlaceSearchResult> _rankResults(
    List<PlaceSearchResult> results,
    String query,
    LatLng? location, {
    LatLng? proximityLocation,
  }) {
    final ranked = [...results];
    final queryTokens = _tokenize(query).toSet();
    final distinctiveTokens = queryTokens
        .where((token) => !_genericSearchTerms.contains(token))
        .toList();
    final generalTokens = queryTokens
        .where((token) => _genericSearchTerms.contains(token))
        .toList();

    double distanceFor(PlaceSearchResult result) =>
        result.distanceMeters ??
        (location == null
            ? double.infinity
            : _haversineMeters(location, result.location));
    double proximityDistanceFor(PlaceSearchResult result) =>
        proximityLocation == null
        ? double.infinity
        : _haversineMeters(proximityLocation, result.location);

    ranked.sort((a, b) {
      final aDistinctiveMatches = _matchedTokenCount(a, distinctiveTokens);
      final bDistinctiveMatches = _matchedTokenCount(b, distinctiveTokens);
      final distinctiveOrder = bDistinctiveMatches.compareTo(
        aDistinctiveMatches,
      );
      if (distinctiveOrder != 0) return distinctiveOrder;

      final aGeneralMatches = _matchedTokenCount(a, generalTokens);
      final bGeneralMatches = _matchedTokenCount(b, generalTokens);
      final generalOrder = bGeneralMatches.compareTo(aGeneralMatches);
      if (generalOrder != 0) return generalOrder;

      final proximityOrder = proximityDistanceFor(a)
          .compareTo(proximityDistanceFor(b));
      if (proximityOrder != 0) return proximityOrder;
      return distanceFor(a).compareTo(distanceFor(b));
    });
    return List.unmodifiable(ranked.take(10));
  }

  Future<DrivingRoute> getDrivingRoute({
    required LatLng origin,
    required LatLng destination,
    required String destinationName,
  }) async {
    if (!_isValidLocation(origin) || !_isValidLocation(destination)) {
      throw const RouteServiceException(
        'Başlangıç veya hedef konumu geçersiz.',
      );
    }

    final coordinates =
        '${origin.longitude},${origin.latitude};'
        '${destination.longitude},${destination.latitude}';
    final uri = Uri.https(
      'router.project-osrm.org',
      '/route/v1/driving/$coordinates',
      {'overview': 'full', 'geometries': 'geojson', 'steps': 'false'},
    );
    final response = await _client
        .get(uri, headers: _headers)
        .timeout(_timeout);
    if (response.statusCode != 200) {
      throw RouteServiceException(
        'Rota servisi HTTP ${response.statusCode} yanıtı verdi.',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic> || decoded['code'] != 'Ok') {
      throw const RouteServiceException(
        'Bu hedef için araç rotası bulunamadı.',
      );
    }
    final routes = decoded['routes'];
    if (routes is! List || routes.isEmpty || routes.first is! Map) {
      throw const RouteServiceException('Rota yanıtı boş veya geçersiz.');
    }

    final route = routes.first as Map;
    final distanceMeters = _finiteNumber(route['distance']);
    final durationSeconds = _finiteNumber(route['duration']);
    final geometry = route['geometry'];
    final coordinatesList = geometry is Map ? geometry['coordinates'] : null;
    if (distanceMeters == null ||
        distanceMeters <= 0 ||
        durationSeconds == null ||
        durationSeconds < 0 ||
        coordinatesList is! List) {
      throw const RouteServiceException('Rota ölçümleri geçersiz.');
    }

    final points = <LatLng>[];
    for (final coordinate in coordinatesList) {
      if (coordinate is! List || coordinate.length < 2) continue;
      final longitude = _finiteNumber(coordinate[0]);
      final latitude = _finiteNumber(coordinate[1]);
      if (longitude == null ||
          latitude == null ||
          longitude < -180 ||
          longitude > 180 ||
          latitude < -90 ||
          latitude > 90) {
        continue;
      }
      points.add(LatLng(latitude, longitude));
    }
    if (points.length < 2) {
      throw const RouteServiceException('Rota geometrisi geçersiz.');
    }

    return DrivingRoute(
      points: List.unmodifiable(points),
      distanceMeters: distanceMeters,
      durationSeconds: durationSeconds,
      destinationName: destinationName,
    );
  }

  void close() => _client.close();

  Future<http.Response> _getNominatim(Uri uri) {
    final completer = Completer<http.Response>();
    _nominatimRequestQueue = _nominatimRequestQueue.then((_) async {
      final previousRequestAt = _lastNominatimRequestAt;
      if (previousRequestAt != null) {
        final elapsed = DateTime.now().difference(previousRequestAt);
        const minimumInterval = Duration(seconds: 1);
        if (elapsed < minimumInterval) {
          await Future<void>.delayed(minimumInterval - elapsed);
        }
      }

      _lastNominatimRequestAt = DateTime.now();
      try {
        final response = await _client
            .get(uri, headers: _headers)
            .timeout(_timeout);
        completer.complete(response);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  static bool _isValidLocation(LatLng location) =>
      location.latitude.isFinite &&
      location.longitude.isFinite &&
      location.latitude >= -90 &&
      location.latitude <= 90 &&
      location.longitude >= -180 &&
      location.longitude <= 180;

  static bool _isInTurkey({
    required double latitude,
    required double longitude,
    Object? country,
    Object? countryCode,
  }) {
    if (latitude < 35.8 ||
        latitude > 42.2 ||
        longitude < 25.6 ||
        longitude > 44.9) {
      return false;
    }
    final code = countryCode?.toString().trim().toLowerCase();
    if (code != null && code.isNotEmpty && code != 'tr') return false;
    final countryName = country?.toString().trim();
    if (countryName != null && countryName.isNotEmpty) {
      return const {
        'turkiye',
        'turkey',
        'republicofturkey',
      }.contains(_foldText(countryName));
    }
    return true;
  }

  static double _haversineMeters(LatLng from, LatLng to) {
    const earthRadiusMeters = 6371000.0;
    final latitudeDelta = _toRadians(to.latitude - from.latitude);
    final longitudeDelta = _toRadians(to.longitude - from.longitude);
    final fromLatitude = _toRadians(from.latitude);
    final toLatitude = _toRadians(to.latitude);
    final haversine =
        math.pow(math.sin(latitudeDelta / 2), 2) +
        math.cos(fromLatitude) *
            math.cos(toLatitude) *
            math.pow(math.sin(longitudeDelta / 2), 2);
    return 2 *
        earthRadiusMeters *
        math.asin(math.sqrt(haversine.clamp(0.0, 1.0)));
  }

  static double _toRadians(double degrees) => degrees * math.pi / 180;

  static int _matchedTokenCount(
    PlaceSearchResult result,
    List<String> queryTokens,
  ) {
    final resultTokens = _tokenize('${result.name} ${result.displayName}');
    return queryTokens
        .where(
          (queryToken) => resultTokens.any(
            (resultToken) => _tokensMatch(queryToken, resultToken),
          ),
        )
        .length;
  }

  static bool _tokensMatch(String queryToken, String resultToken) {
    if (queryToken == resultToken) return true;
    if (queryToken.length >= 3 && resultToken.contains(queryToken)) return true;
    if (resultToken.length >= 3 && queryToken.contains(resultToken)) {
      return true;
    }
    return queryToken.length >= 4 &&
        resultToken.length >= 4 &&
        _editDistanceAtMostOne(queryToken, resultToken);
  }

  static bool _editDistanceAtMostOne(String first, String second) {
    if ((first.length - second.length).abs() > 1) return false;
    var firstIndex = 0;
    var secondIndex = 0;
    var differences = 0;
    while (firstIndex < first.length && secondIndex < second.length) {
      if (first[firstIndex] == second[secondIndex]) {
        firstIndex++;
        secondIndex++;
      } else {
        differences++;
        if (differences > 1) return false;
        if (first.length > second.length) {
          firstIndex++;
        } else if (second.length > first.length) {
          secondIndex++;
        } else {
          firstIndex++;
          secondIndex++;
        }
      }
    }
    if (firstIndex < first.length || secondIndex < second.length) {
      differences++;
    }
    return differences <= 1;
  }

  static double? _finiteNumber(Object? value) {
    final number = value is num ? value.toDouble() : double.tryParse('$value');
    return number != null && number.isFinite ? number : null;
  }

  static String _photonName(Map<String, dynamic> properties) {
    for (final key in const [
      'name',
      'street',
      'district',
      'city',
      'county',
      'state',
    ]) {
      final value = properties[key]?.toString().trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return '';
  }

  static String _photonSubtitle(Map<String, dynamic> properties, String name) {
    final parts = <String>[];
    for (final key in const [
      'street',
      'housenumber',
      'suburb',
      'neighbourhood',
      'district',
      'city',
      'county',
      'state',
      'country',
    ]) {
      final value = properties[key]?.toString().trim();
      if (value != null &&
          value.isNotEmpty &&
          _foldText(value) != _foldText(name) &&
          !parts.any((part) => _foldText(part) == _foldText(value))) {
        parts.add(value);
      }
    }
    return parts.join(', ');
  }

  static String _shortName(Map<String, dynamic> item, String fallback) {
    final name = item['name']?.toString().trim();
    if (name != null && name.isNotEmpty) return name;
    final address = item['address'];
    if (address is Map<String, dynamic>) {
      for (final key in const [
        'restaurant',
        'shop',
        'leisure',
        'tourism',
        'amenity',
        'building',
        'neighbourhood',
        'suburb',
        'city',
        'town',
        'village',
      ]) {
        final value = address[key]?.toString().trim();
        if (value != null && value.isNotEmpty) return value;
      }
    }
    return fallback.split(',').first.trim();
  }

  static String _nominatimSubtitle(
    Map<String, dynamic> item,
    String name,
    String fallback,
  ) {
    final address = item['address'];
    if (address is! Map<String, dynamic>) {
      return fallback
          .split(',')
          .map((part) => part.trim())
          .where((part) => _foldText(part) != _foldText(name))
          .take(4)
          .join(', ');
    }

    final parts = <String>[];
    for (final key in const [
      'road',
      'neighbourhood',
      'suburb',
      'city_district',
      'municipality',
      'city',
      'town',
      'village',
      'state',
    ]) {
      final value = address[key]?.toString().trim();
      if (value != null &&
          value.isNotEmpty &&
          _foldText(value) != _foldText(name) &&
          !parts.any((part) => _foldText(part) == _foldText(value))) {
        parts.add(value);
      }
    }
    return parts.take(4).join(', ');
  }

  static String _foldText(String value) {
    const replacements = {
      'ç': 'c',
      'ğ': 'g',
      'ı': 'i',
      'ö': 'o',
      'ş': 's',
      'ü': 'u',
      'İ': 'i',
      'Ç': 'c',
      'Ğ': 'g',
      'Ö': 'o',
      'Ş': 's',
      'Ü': 'u',
    };
    var folded = value.toLowerCase();
    replacements.forEach((character, replacement) {
      folded = folded.replaceAll(character, replacement);
    });
    return folded.replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  static List<String> _tokenize(String value) {
    const replacements = {
      'ç': 'c',
      'ğ': 'g',
      'ı': 'i',
      'ö': 'o',
      'ş': 's',
      'ü': 'u',
      'İ': 'i',
      'Ç': 'c',
      'Ğ': 'g',
      'Ö': 'o',
      'Ş': 's',
      'Ü': 'u',
    };
    var normalized = value.toLowerCase().replaceAll(
      RegExp(r"mcdonald'?s", caseSensitive: false),
      'mcdonalds',
    );
    replacements.forEach((character, replacement) {
      normalized = normalized.replaceAll(character, replacement);
    });
    return normalized
        .split(RegExp(r'[^a-z0-9]+'))
        .where((token) => token.length > 1)
        .toList();
  }

  static const _genericSearchTerms = {
    'ankara',
    'istanbul',
    'izmir',
    'mcdonalds',
    'mcdonald',
    'turkiye',
    'turkey',
    'restaurant',
    'restoran',
    'cafe',
    'kafe',
    'adana',
    'adiyaman',
    'afyon',
    'agri',
    'amasya',
    'antalya',
    'artvin',
    'aydin',
    'balikesir',
    'bilecik',
    'bingol',
    'bitlis',
    'bolu',
    'burdur',
    'bursa',
    'canakkale',
    'cankiri',
    'corum',
    'denizli',
    'diyarbakir',
    'edirne',
    'elazig',
    'erzincan',
    'erzurum',
    'eskisehir',
    'gaziantep',
    'giresun',
    'gumushane',
    'hakkari',
    'hatay',
    'igdir',
    'isparta',
    'mersin',
    'kars',
    'kastamonu',
    'kayseri',
    'kirikkale',
    'kirklareli',
    'kirsehir',
    'kocaeli',
    'kutahya',
    'malatya',
    'manisa',
    'kahramanmaras',
    'mardin',
    'mugla',
    'mus',
    'nevsehir',
    'nigde',
    'ordu',
    'rize',
    'sakarya',
    'samsun',
    'siirt',
    'sinop',
    'sivas',
    'tekirdag',
    'tokat',
    'trabzon',
    'tunceli',
    'sanliurfa',
    'usak',
    'van',
    'yozgat',
    'zonguldak',
    'aksaray',
    'bayburt',
    'karaman',
    'konya',
    'batman',
    'sirnak',
    'bartin',
    'ardahan',
    'karabuk',
    'kilis',
    'osmaniye',
    'duzce',
    'mahalle',
    'mahallesi',
    'semt',
    'ilcesi',
    'ilce',
    'cumhuriyeti',
    'mc',
    'donald',
    'donalds',
  };

  static const _businessSearchTerms = {
    'mcdonald',
    'mcdonalds',
    'starbucks',
    'burgerking',
    'kfc',
    'popeyes',
    'subway',
    'shell',
    'opet',
    'bp',
    'migros',
    'a101',
    'bim',
    'sok',
    'carrefour',
    'cafe',
    'kafe',
    'restaurant',
    'restoran',
    'market',
  };

  static String _canonicalizeKnownPlaceName(String name) => name.replaceAll(
    RegExp(r'\bmcdonalds\b', caseSensitive: false),
    "McDonald's",
  );

  static double _cosLatitude(double latitude) =>
      math.cos(latitude * math.pi / 180);
}

class _PlaceSearchAttempt {
  const _PlaceSearchAttempt({this.results = const [], this.error});

  final List<PlaceSearchResult> results;
  final Object? error;
}

class RouteServiceException implements Exception {
  const RouteServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}
