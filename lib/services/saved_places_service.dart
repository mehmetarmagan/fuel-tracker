import 'dart:convert';

import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SavedPlace {
  const SavedPlace({
    required this.name,
    required this.location,
    this.isFavorite = false,
  });

  final String name;
  final LatLng location;
  final bool isFavorite;

  Map<String, Object> toJson() => {
    'name': name,
    'latitude': location.latitude,
    'longitude': location.longitude,
  };

  static SavedPlace? fromJson(Object? value, {bool isFavorite = false}) {
    if (value is! Map) return null;
    final name = value['name'];
    final latitude = value['latitude'];
    final longitude = value['longitude'];
    if (name is! String || latitude is! num || longitude is! num) return null;
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      return null;
    }
    return SavedPlace(
      name: name,
      location: LatLng(latitude.toDouble(), longitude.toDouble()),
      isFavorite: isFavorite,
    );
  }
}

class SavedPlacesService {
  static const _favoritesKey = 'saved_favorite_places_v1';
  static const _recentsKey = 'recent_places_v1';
  static const _maxRecentPlaces = 8;

  Future<List<SavedPlace>> getFavorites() async =>
      _readPlaces(_favoritesKey, isFavorite: true);

  Future<List<SavedPlace>> getRecentPlaces() async => _readPlaces(_recentsKey);

  Future<void> saveFavorite(SavedPlace place) async {
    final preferences = await SharedPreferences.getInstance();
    final places = await getFavorites();
    final updated = [
      place,
      ...places.where((saved) => !_samePlace(saved, place)),
    ];
    await preferences.setString(
      _favoritesKey,
      jsonEncode(updated.map((item) => item.toJson()).toList()),
    );
  }

  Future<void> removeFavorite(SavedPlace place) async {
    final preferences = await SharedPreferences.getInstance();
    final places = (await getFavorites())
        .where((saved) => !_samePlace(saved, place))
        .toList();
    await preferences.setString(
      _favoritesKey,
      jsonEncode(places.map((item) => item.toJson()).toList()),
    );
  }

  Future<void> recordRecent(SavedPlace place) async {
    final preferences = await SharedPreferences.getInstance();
    final places = [
      place,
      ...(await getRecentPlaces()).where((saved) => !_samePlace(saved, place)),
    ].take(_maxRecentPlaces);
    await preferences.setString(
      _recentsKey,
      jsonEncode(places.map((item) => item.toJson()).toList()),
    );
  }

  bool _samePlace(SavedPlace first, SavedPlace second) =>
      first.name.toLowerCase() == second.name.toLowerCase() &&
      (first.location.latitude - second.location.latitude).abs() < 0.0001 &&
      (first.location.longitude - second.location.longitude).abs() < 0.0001;

  Future<List<SavedPlace>> _readPlaces(
    String key, {
    bool isFavorite = false,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(key);
    if (raw == null) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .map((value) => SavedPlace.fromJson(value, isFavorite: isFavorite))
        .whereType<SavedPlace>()
        .toList();
  }
}
