import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fuel_tracker/services/saved_places_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SavedPlacesService service;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = SavedPlacesService();
  });

  test('saves, deduplicates, and removes favorite places', () async {
    const first = SavedPlace(name: 'Ev', location: LatLng(39.9, 32.8));
    const updated = SavedPlace(name: 'Ev', location: LatLng(39.9, 32.8));
    await service.saveFavorite(first);
    await service.saveFavorite(updated);

    final favorites = await service.getFavorites();
    expect(favorites, hasLength(1));
    expect(favorites.single.name, 'Ev');
    expect(favorites.single.isFavorite, isTrue);

    await service.removeFavorite(first);
    expect(await service.getFavorites(), isEmpty);
  });

  test('keeps recent places newest-first and caps the list', () async {
    for (var index = 0; index < 10; index++) {
      await service.recordRecent(
        SavedPlace(
          name: 'Yer $index',
          location: LatLng(39.0 + index / 100, 32.0),
        ),
      );
    }

    final recents = await service.getRecentPlaces();
    expect(recents, hasLength(8));
    expect(recents.first.name, 'Yer 9');
    expect(recents.last.name, 'Yer 2');
  });
}
