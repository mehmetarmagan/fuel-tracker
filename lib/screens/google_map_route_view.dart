import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as google;
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' as geo;

import '../models/trip_state.dart';
import '../models/vehicle_model.dart';
import '../providers/route_provider.dart';
import '../services/fuel_price_service.dart';
import '../services/radar_service.dart';
import '../services/route_service.dart';
import '../services/saved_places_service.dart';

const _googleMapsApiKey = String.fromEnvironment('GOOGLE_MAPS_API_KEY');

class GoogleMapRouteView extends ConsumerStatefulWidget {
  const GoogleMapRouteView({
    super.key,
    required this.tripState,
    required this.vehicle,
    required this.plannedRoute,
    required this.routeService,
    required this.fuelPriceService,
    required this.searchPlaces,
    required this.cameras,
    required this.onRouteChanged,
  });

  final TripState tripState;
  final Vehicle? vehicle;
  final DrivingRoute? plannedRoute;
  final RouteService routeService;
  final FuelPriceService fuelPriceService;
  final Future<List<PlaceSearchResult>> Function(String, geo.LatLng?)
  searchPlaces;
  final List<SpeedCamera> cameras;
  final ValueChanged<DrivingRoute?> onRouteChanged;

  @override
  ConsumerState<GoogleMapRouteView> createState() => _GoogleMapRouteViewState();
}

class _GoogleMapRouteViewState extends ConsumerState<GoogleMapRouteView> {
  static const _darkMapStyle = '''
[
  {"elementType":"geometry","stylers":[{"color":"#17201a"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#c3d0c4"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#101510"}]},
  {"featureType":"administrative","elementType":"geometry","stylers":[{"color":"#344336"}]},
  {"featureType":"poi","elementType":"geometry","stylers":[{"color":"#202b22"}]},
  {"featureType":"poi","elementType":"labels.text.fill","stylers":[{"color":"#a8b8a9"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#38483a"}]},
  {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#111811"}]},
  {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#d4ddd5"}]},
  {"featureType":"transit","elementType":"geometry","stylers":[{"color":"#29372b"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#101b19"}]}
]
''';

  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _savedPlaces = SavedPlacesService();
  final Map<String, google.Marker> _favoriteMarkers = {};
  google.GoogleMapController? _mapController;
  Timer? _searchDebounce;
  Timer? _mapLoadTimer;
  List<PlaceSearchResult> _searchResults = const [];
  List<SavedPlace> _favorites = const [];
  List<SavedPlace> _recents = const [];
  geo.LatLng? _currentLocation;
  String? _error;
  String? _locationError;
  String? _mapLoadError;
  double? _fuelPrice;
  String _fuelPriceSource = 'Yaklaşık';
  bool _searching = false;
  bool _routing = false;
  bool _followingLocation = true;
  bool _programmaticCameraMove = false;
  bool _loadingPrice = false;
  int _requestId = 0;
  int _routeRequestId = 0;
  int _mapGeneration = 0;

  @override
  void initState() {
    super.initState();
    _currentLocation = _tripLocation(widget.tripState);
    if (widget.plannedRoute != null) {
      _searchController.text = widget.plannedRoute!.destinationName;
    }
    unawaited(_loadSavedPlaces());
    unawaited(_resolveInitialLocation());
    unawaited(_loadFuelPrice());
    if (_googleMapsApiKey.isNotEmpty) _startMapLoadTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _consumePendingDestination();
    });
  }

  void _consumePendingDestination() {
    final place = ref.read(routeDestinationRequestProvider);
    if (place == null) return;
    ref.read(routeDestinationRequestProvider.notifier).state = null;
    unawaited(_createRoute(place.location, place.name));
  }

  void _startMapLoadTimer() {
    _mapLoadTimer?.cancel();
    _mapLoadTimer = Timer(const Duration(seconds: 15), () {
      if (!mounted || _mapController != null) return;
      setState(
        () => _mapLoadError = 'Google Maps başlatılamadı. API anahtarını, Android Maps SDK etkinliğini ve ağ bağlantısını kontrol edin.',
      );
    });
  }

  void _retryMapLoad() {
    setState(() {
      _mapLoadError = null;
      _mapController = null;
      _mapGeneration++;
    });
    _startMapLoadTimer();
  }

  @override
  void didUpdateWidget(covariant GoogleMapRouteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final tripLocation = _tripLocation(widget.tripState);
    if (tripLocation != null) {
      _currentLocation = tripLocation;
      if (_followingLocation &&
          oldWidget.tripState.latitude != widget.tripState.latitude) {
        unawaited(_moveCamera(tripLocation, zoom: 16));
      }
    }
    if (oldWidget.vehicle?.fuelType != widget.vehicle?.fuelType) {
      unawaited(_loadFuelPrice());
    } else if (widget.tripState.fuelPricePerLiter > 0) {
      _fuelPrice = widget.tripState.fuelPricePerLiter;
      _fuelPriceSource = 'Sürüş fiyatı';
    }
  }

  geo.LatLng? _tripLocation(TripState state) {
    final latitude = state.latitude;
    final longitude = state.longitude;
    if (latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      return null;
    }
    return geo.LatLng(latitude, longitude);
  }

  Future<void> _resolveInitialLocation() async {
    try {
      final location = await resolveRouteOrigin(
        currentLocation: _currentLocation,
      );
      if (!mounted) return;
      setState(() {
        _currentLocation = location;
        _locationError = null;
      });
      await _moveCamera(location, zoom: 16);
    } on RouteLocationException catch (error) {
      if (!mounted) return;
      setState(() => _locationError = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _locationError = 'Konum alınamadı: $error');
    }
  }

  Future<void> _loadSavedPlaces() async {
    try {
      final values = await Future.wait([
        _savedPlaces.getFavorites(),
        _savedPlaces.getRecentPlaces(),
      ]);
      if (!mounted) return;
      setState(() {
        _favorites = values[0];
        _recents = values[1];
        _favoriteMarkers
          ..clear()
          ..addEntries(
            _favorites.map(
              (place) => MapEntry(
                _placeId(place),
                google.Marker(
                  markerId: google.MarkerId('favorite_${_placeId(place)}'),
                  position: _toGoogle(place.location),
                  infoWindow: google.InfoWindow(title: place.name),
                  icon: google.BitmapDescriptor.defaultMarkerWithHue(
                    google.BitmapDescriptor.hueGreen,
                  ),
                  onTap: () => _createRoute(place.location, place.name),
                ),
              ),
            ),
          );
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Kaydedilen yerler yüklenemedi: $error');
      }
    }
  }

  Future<void> _loadFuelPrice({bool refresh = false}) async {
    setState(() => _loadingPrice = true);
    final fuelType = widget.vehicle?.fuelType ?? 'Dizel';
    try {
      final quote = await widget.fuelPriceService.getPriceQuote(
        fuelType: fuelType,
        forceRefresh: refresh,
      );
      if (!mounted) return;
      setState(() {
        _fuelPrice =
            quote.price ??
            (widget.tripState.fuelPricePerLiter > 0
                ? widget.tripState.fuelPricePerLiter
                : fallbackFuelPriceFor(fuelType));
        _fuelPriceSource = quote.price == null
            ? 'Yaklaşık'
            : switch (quote.source) {
                FuelPriceSource.manual => 'Manuel',
                FuelPriceSource.opet => 'OPET',
                FuelPriceSource.cached => 'Kayıtlı',
                FuelPriceSource.unavailable => 'Yaklaşık',
              };
        _loadingPrice = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _fuelPrice = widget.tripState.fuelPricePerLiter > 0
            ? widget.tripState.fuelPricePerLiter
            : fallbackFuelPriceFor(fuelType);
        _fuelPriceSource = 'Yaklaşık';
        _loadingPrice = false;
      });
      debugPrint('Could not load route fuel price: $error');
    }
  }

  void _onSearchChanged(String query) {
    _searchDebounce?.cancel();
    final id = ++_requestId;
    if (query.trim().length < 3) {
      setState(() {
        _searchResults = const [];
        _searching = false;
        _error = null;
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 380), () {
      unawaited(_searchPlaces(query, id));
    });
  }

  Future<void> _searchPlaces(String query, int id) async {
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final results = await widget.searchPlaces(query, _currentLocation);
      if (!mounted || id != _requestId) return;
      setState(() {
        _searchResults = results;
        _searching = false;
        if (results.isEmpty) _error = 'Türkiye içinde sonuç bulunamadı.';
      });
    } catch (error) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _searching = false;
        _error = 'Yer aranamadı: $error';
      });
    }
  }

  Future<void> _createRoute(geo.LatLng destination, String name) async {
    final requestId = ++_routeRequestId;
    _searchDebounce?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      _routing = true;
      _searchResults = const [];
      _error = null;
      _searchController.text = name;
    });
    try {
      final origin = await resolveRouteOrigin(
        currentLocation: _currentLocation,
      );
      if (!mounted || requestId != _routeRequestId) return;
      final route = await widget.routeService.getDrivingRoute(
        origin: origin,
        destination: destination,
        destinationName: name,
      );
      if (!mounted || requestId != _routeRequestId) return;
      widget.onRouteChanged(route);
      _currentLocation = origin;
      _followingLocation = false;
      setState(() => _routing = false);
      try {
        await _savedPlaces.recordRecent(
          SavedPlace(name: name, location: destination),
        );
        await _loadSavedPlaces();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Son arama kaydedilemedi: $error')),
          );
        }
      }
      await _fitRoute(route);
    } catch (error) {
      if (!mounted || requestId != _routeRequestId) return;
      setState(() {
        _routing = false;
        _error = error is RouteLocationException
            ? error.message
            : 'Rota oluşturulamadı: $error';
      });
    }
  }

  Future<void> _fitRoute(DrivingRoute route) async {
    final controller = _mapController;
    if (controller == null || route.points.isEmpty) return;
    var minLat = route.points.first.latitude;
    var maxLat = minLat;
    var minLng = route.points.first.longitude;
    var maxLng = minLng;
    for (final point in route.points.skip(1)) {
      minLat = point.latitude < minLat ? point.latitude : minLat;
      maxLat = point.latitude > maxLat ? point.latitude : maxLat;
      minLng = point.longitude < minLng ? point.longitude : minLng;
      maxLng = point.longitude > maxLng ? point.longitude : maxLng;
    }
    if ((maxLat - minLat).abs() < 0.0002) {
      minLat -= 0.0001;
      maxLat += 0.0001;
    }
    if ((maxLng - minLng).abs() < 0.0002) {
      minLng -= 0.0001;
      maxLng += 0.0001;
    }
    try {
      _programmaticCameraMove = true;
      await controller.animateCamera(
        google.CameraUpdate.newLatLngBounds(
          google.LatLngBounds(
            southwest: google.LatLng(minLat, minLng),
            northeast: google.LatLng(maxLat, maxLng),
          ),
          72,
        ),
      );
    } on PlatformException catch (error) {
      _programmaticCameraMove = false;
      debugPrint('Could not fit route bounds: $error');
    }
  }

  Future<void> _moveCamera(geo.LatLng location, {double zoom = 16}) async {
    try {
      final controller = _mapController;
      if (controller == null) return;
      _programmaticCameraMove = true;
      await controller.animateCamera(
        google.CameraUpdate.newCameraPosition(
          google.CameraPosition(target: _toGoogle(location), zoom: zoom),
        ),
      );
    } on PlatformException catch (error) {
      _programmaticCameraMove = false;
      debugPrint('Could not move Google Maps camera: $error');
    }
  }

  Future<void> _focusCurrentLocation() async {
    if (_currentLocation == null) await _resolveInitialLocation();
    final location = _currentLocation;
    if (location == null) return;
    setState(() => _followingLocation = true);
    await _moveCamera(location);
  }

  Future<void> _showSavedPlaces() async {
    await _loadSavedPlaces();
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            Text('Favoriler', style: Theme.of(context).textTheme.titleLarge),
            if (_favorites.isEmpty)
              const ListTile(
                title: Text('Henüz favori yer yok'),
                subtitle: Text(
                  'Bir arama sonucuna uzun dokunup favorilere ekleyin.',
                ),
              ),
            ..._favorites.map(
              (place) => ListTile(
                leading: const Icon(Icons.star, color: Color(0xFF91AD7D)),
                title: Text(place.name),
                onTap: () {
                  Navigator.pop(context);
                  _createRoute(place.location, place.name);
                },
                trailing: IconButton(
                  tooltip: 'Favorilerden çıkar',
                  onPressed: () async {
                    await _savedPlaces.removeFavorite(place);
                    await _loadSavedPlaces();
                    if (context.mounted) Navigator.pop(context);
                  },
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ),
            if (_recents.isNotEmpty) ...[
              const Divider(),
              Text(
                'Son aramalar',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ..._recents.map(
                (place) => ListTile(
                  leading: const Icon(Icons.history),
                  title: Text(place.name),
                  onTap: () {
                    Navigator.pop(context);
                    _createRoute(place.location, place.name);
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _saveFavorite(PlaceSearchResult place) async {
    try {
      await _savedPlaces.saveFavorite(
        SavedPlace(name: place.name, location: place.location),
      );
      await _loadSavedPlaces();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${place.name} favorilere eklendi.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Favori kaydedilemedi: $error')));
    }
  }

  Future<void> _editFuelPrice() async {
    final controller = TextEditingController(
      text:
          (_fuelPrice ??
                  fallbackFuelPriceFor(widget.vehicle?.fuelType ?? 'Dizel'))
              .toStringAsFixed(2),
    );
    final price = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${widget.vehicle?.fuelType ?? 'Dizel'} litre fiyatı'),
        content: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '₺ / litre'),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              unawaited(_loadFuelPrice(refresh: true));
            },
            child: const Text('OPET’ten yenile'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = double.tryParse(
                controller.text.trim().replaceAll(',', '.'),
              );
              if (parsed == null ||
                  !parsed.isFinite ||
                  parsed <= 0 ||
                  parsed > 500) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Geçerli litre fiyatı girin.')),
                );
                return;
              }
              Navigator.pop(context, parsed);
            },
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (price == null || !mounted) return;
    try {
      await widget.fuelPriceService.setManualPrice(
        price,
        fuelType: widget.vehicle?.fuelType ?? 'Dizel',
      );
      if (!mounted) return;
      setState(() {
        _fuelPrice = price;
        _fuelPriceSource = 'Manuel';
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Yakıt fiyatı kaydedilemedi: $error')),
      );
    }
  }

  Set<google.Marker> _markers() {
    final markers = <google.Marker>{..._favoriteMarkers.values};
    final location = _currentLocation;
    if (location != null) {
      markers.add(
        google.Marker(
          markerId: const google.MarkerId('current_location'),
          position: _toGoogle(location),
          zIndexInt: 10,
          infoWindow: const google.InfoWindow(title: 'Konumun'),
          icon: google.BitmapDescriptor.defaultMarkerWithHue(
            google.BitmapDescriptor.hueAzure,
          ),
        ),
      );
    }
    final route = widget.plannedRoute;
    final nearRoute = route == null
        ? const <RouteRadarMatch>[]
        : RadarService().getCamerasNearRoute(route.points);
    final highlighted = nearRoute.map((match) => match.camera.name).toSet();
    for (final camera in widget.cameras) {
      final isNear = highlighted.contains(camera.name);
      markers.add(
        google.Marker(
          markerId: google.MarkerId('radar_${camera.name}'),
          position: _toGoogle(camera.location),
          infoWindow: google.InfoWindow(
            title: 'Radar · ${camera.maxSpeedKmh} km/h',
            snippet: camera.name,
          ),
          icon: google.BitmapDescriptor.defaultMarkerWithHue(
            isNear
                ? google.BitmapDescriptor.hueOrange
                : google.BitmapDescriptor.hueRed,
          ),
        ),
      );
    }
    return markers;
  }

  Set<google.Polyline> _polylines() {
    final route = widget.plannedRoute;
    if (route == null || route.points.length < 2) return const {};
    return {
      google.Polyline(
        polylineId: const google.PolylineId('planned_route'),
        points: route.points.map(_toGoogle).toList(),
        color: const Color(0xFF60A5FA),
        width: 7,
        geodesic: true,
      ),
    };
  }

  google.LatLng _toGoogle(geo.LatLng value) =>
      google.LatLng(value.latitude, value.longitude);

  String _placeId(SavedPlace place) =>
      '${place.name}_${place.location.latitude}_${place.location.longitude}';

  double _estimatedRouteCost(DrivingRoute route) {
    final vehicle = widget.vehicle;
    final price = _fuelPrice;
    if (vehicle == null || price == null || price <= 0) return 0;
    final consumption = route.distanceKm >= 50
        ? vehicle.highwayConsumption
        : vehicle.cityConsumption;
    return route.distanceKm * consumption / 100 * price;
  }

  Future<void> _clearRoute() async {
    _routeRequestId++;
    widget.onRouteChanged(null);
    setState(() {
      _error = null;
      _routing = false;
      _searchResults = const [];
      _searchController.clear();
    });
    await _focusCurrentLocation();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(routeDestinationRequestProvider, (_, next) {
      if (next != null) _consumePendingDestination();
    });
    final routePoints = widget.plannedRoute?.points ?? const <geo.LatLng>[];
    final fallbackCenter =
        _currentLocation ??
        (routePoints.isNotEmpty
            ? routePoints.first
            : const geo.LatLng(39.9334, 32.8597));
    if (_googleMapsApiKey.isEmpty) {
      return _missingKeyView();
    }

    final route = widget.plannedRoute;
    return Stack(
      children: [
        Positioned.fill(
          child: google.GoogleMap(
            key: ValueKey(_mapGeneration),
            initialCameraPosition: google.CameraPosition(
              target: _toGoogle(fallbackCenter),
              zoom: _currentLocation == null ? 11 : 16,
            ),
            onMapCreated: (controller) {
              _mapController = controller;
              _mapLoadTimer?.cancel();
              if (_mapLoadError != null) {
                setState(() => _mapLoadError = null);
              }
              final location = _currentLocation;
              if (location != null) unawaited(_moveCamera(location));
            },
            style: _darkMapStyle,
            onCameraMoveStarted: () {
              if (_followingLocation && !_programmaticCameraMove) {
                setState(() => _followingLocation = false);
              }
            },
            onCameraIdle: () => _programmaticCameraMove = false,
            onLongPress: (point) {
              _createRoute(
                geo.LatLng(point.latitude, point.longitude),
                'Seçilen konum',
              );
            },
            myLocationButtonEnabled: false,
            myLocationEnabled: false,
            compassEnabled: true,
            mapToolbarEnabled: false,
            zoomControlsEnabled: false,
            rotateGesturesEnabled: false,
            markers: _markers(),
            polylines: _polylines(),
          ),
        ),
        if (_mapLoadError != null)
          Positioned(
            left: 18,
            right: 18,
            bottom: 86,
            child: Card(
              color: const Color(0xFF252D27),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _mapLoadError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                    TextButton.icon(
                      onPressed: _retryMapLoad,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Yeniden dene'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Positioned(top: 12, left: 14, right: 14, child: _searchPanel()),
        if (_error != null || _locationError != null)
          Positioned(
            top: 78,
            left: 14,
            right: 14,
            child: _notice(_error ?? _locationError!),
          ),
        Positioned(
          right: 14,
          top: 170,
          child: Column(
            children: [
              _mapButton(
                Icons.my_location,
                'Konumuma odaklan',
                _focusCurrentLocation,
              ),
              const SizedBox(height: 8),
              _mapButton(
                Icons.bookmarks_outlined,
                'Favoriler ve son aramalar',
                _showSavedPlaces,
              ),
            ],
          ),
        ),
        if (_routing)
          const Positioned.fill(
            child: ColoredBox(
              color: Color(0x33000000),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        if (route != null)
          Positioned(left: 14, right: 14, bottom: 12, child: _routeCard(route)),
      ],
    );
  }

  Widget _missingKeyView() => Container(
    color: const Color(0xFF101510),
    alignment: Alignment.center,
    padding: const EdgeInsets.all(24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.map_outlined,
                size: 42,
                color: Color(0xFF91AD7D),
              ),
              const SizedBox(height: 12),
              Text(
                'Google Maps API anahtarı tanımlı değil',
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              const Text(
                'Android için GOOGLE_MAPS_API_KEY ortam değişkeni veya Gradle özelliği; Flutter için --dart-define=GOOGLE_MAPS_API_KEY=... tanımlayın. '
                'Maps SDK for Android etkin ve anahtar uygulama kimliğine göre kısıtlı olmalıdır.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _resolveInitialLocation,
                icon: const Icon(Icons.my_location),
                label: const Text('Konumu yenile'),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _searchPanel() {
    final showSuggestions =
        _searchResults.isNotEmpty ||
        _searching ||
        _searchController.text.length >= 3;
    return Material(
      elevation: 5,
      color: const Color(0xFF19211B),
      borderRadius: BorderRadius.circular(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _searchController,
            focusNode: _searchFocusNode,
            onChanged: _onSearchChanged,
            onSubmitted: (query) => _searchPlaces(query, ++_requestId),
            decoration: InputDecoration(
              hintText: 'Nereye gitmek istiyorsun?',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                tooltip: 'Favoriler ve son aramalar',
                onPressed: _showSavedPlaces,
                icon: const Icon(Icons.bookmarks_outlined),
              ),
              filled: false,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          if (showSuggestions)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 230),
              child: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: LinearProgressIndicator(),
                    )
                  : ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: _searchResults.map((place) {
                        final distance = place.distanceMeters;
                        final distanceLabel = distance == null
                            ? null
                            : distance >= 1000
                            ? '${(distance / 1000).toStringAsFixed(1)} km'
                            : '${distance.round()} m';
                        return ListTile(
                          dense: true,
                          title: Text(
                            place.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [place.displayName, ?distanceLabel].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _createRoute(place.location, place.name),
                          onLongPress: () => _saveFavorite(place),
                          trailing: IconButton(
                            tooltip: 'Favorilere ekle',
                            icon: const Icon(Icons.star_outline),
                            onPressed: () => _saveFavorite(place),
                          ),
                        );
                      }).toList(),
                    ),
            ),
        ],
      ),
    );
  }

  Widget _routeCard(DrivingRoute route) {
    final consumption = widget.vehicle == null
        ? null
        : route.distanceKm >= 50
        ? widget.vehicle!.highwayConsumption
        : widget.vehicle!.cityConsumption;
    final cost = _estimatedRouteCost(route);
    return Card(
      color: const Color(0xFF19211B).withValues(alpha: 0.98),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    route.destinationName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Rotayı temizle',
                  onPressed: _clearRoute,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              '${route.distanceKm.toStringAsFixed(1)} km · '
              '${route.durationMinutes.round()} dk · '
              '${widget.vehicle?.name ?? 'Araç seçilmedi'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    consumption == null
                        ? 'Tüketim: araç seçilmedi'
                        : 'Tahmini yakıt: ${consumption.toStringAsFixed(1)} L/100 km · '
                              '₺${cost.toStringAsFixed(2)} '
                              '($_fuelPriceSource)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Litre fiyatını düzenle',
                  onPressed: _editFuelPrice,
                  icon: const Icon(Icons.edit_outlined, size: 19),
                ),
                if (_loadingPrice)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _notice(String text) => Material(
    color: const Color(0xFF252D27),
    borderRadius: BorderRadius.circular(14),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          const Icon(Icons.info_outline, color: Color(0xFFB8C99A)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: const TextStyle(color: Colors.white)),
          ),
          if (_locationError != null)
            TextButton(
              onPressed: () async {
                await Geolocator.openLocationSettings();
                await _resolveInitialLocation();
              },
              child: const Text('Ayarlar'),
            ),
        ],
      ),
    ),
  );

  Widget _mapButton(IconData icon, String tooltip, VoidCallback onPressed) =>
      Material(
        color: const Color(0xFF19211B),
        shape: const CircleBorder(),
        elevation: 4,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon),
          color: const Color(0xFFF5F7F6),
        ),
      );

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _mapLoadTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _mapController?.dispose();
    super.dispose();
  }
}
