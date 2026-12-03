import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/trip_state.dart';
import '../models/vehicle_model.dart';
import '../providers/radar_provider.dart';
import '../providers/route_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/vehicle_provider.dart';
import '../services/radar_service.dart';
import '../services/trip_overlay_service.dart';
import '../services/automatic_trip_controller.dart';
import '../services/database_service.dart';
import '../services/app_permission_service.dart';
import '../services/fuel_price_service.dart';
import '../services/saved_places_service.dart';
import 'settings_screen.dart';
import 'trip_history_screen.dart';
import 'google_map_route_view.dart';
import 'home_dashboard_widgets.dart';

/// Harita/Telemetri görünüm geçişini tutan UI provider.
final mapToggleProvider = StateProvider.autoDispose<bool>((ref) => false);

(DateTime?, DateTime?) _summaryPeriodRange(SummaryPeriod period) {
  final now = DateTime.now();
  switch (period) {
    case SummaryPeriod.today:
      final start = DateTime(now.year, now.month, now.day);
      return (start, start.add(const Duration(days: 1)));
    case SummaryPeriod.week:
      final today = DateTime(now.year, now.month, now.day);
      final start = today.subtract(Duration(days: now.weekday - 1));
      return (start, start.add(const Duration(days: 7)));
    case SummaryPeriod.month:
      final start = DateTime(now.year, now.month);
      return (start, DateTime(now.year, now.month + 1));
  }
}

Future<void> _returnToSavedCenter(WidgetRef ref, BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final favorites = await SavedPlacesService().getFavorites();
    if (!context.mounted) return;
    if (favorites.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Önce haritada bir favori merkez kaydedin.'),
        ),
      );
      return;
    }
    final center = favorites.firstWhere(
      (place) => place.name.toLowerCase().contains('merkez'),
      orElse: () => favorites.first,
    );
    ref.read(routeDestinationRequestProvider.notifier).state = center;
    ref.read(mapToggleProvider.notifier).state = true;
    messenger.showSnackBar(
      SnackBar(content: Text('${center.name} için rota hazırlanıyor.')),
    );
  } catch (error) {
    if (!context.mounted) return;
    messenger.showSnackBar(
      SnackBar(content: Text('Favori merkez alınamadı: $error')),
    );
  }
}

/// Minimalist Ana Ekran.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  late final StreamSubscription<TripState> _tripSubscription;
  late final StreamSubscription<void> _overlayTapSubscription;
  late TripState _latestTripState;
  bool _isInBackground = false;
  bool _overlayPermissionRequestPending = false;
  bool _hasOverlayPermission = false;
  late final AutomaticTripController _automaticTripController;
  int _selectedTabIndex = 0;
  late Future<List<Map<String, dynamic>>> _tripsFuture;
  final Map<String, DateTime> _alertCooldowns = {};
  DateTime? _lastBackPressAt;

  @override
  void initState() {
    super.initState();
    _tripsFuture = DatabaseService.instance.getTrips();
    WidgetsBinding.instance.addObserver(this);
    final tripService = ref.read(tripServiceProvider);
    _automaticTripController = AutomaticTripController(
      ref.read(bluetoothServiceProvider),
    );
    _latestTripState = tripService.currentState;
    _tripSubscription = tripService.tripStream.listen(_handleTripState);
    _overlayTapSubscription = TripOverlayService.onBubbleTapped.listen((_) {
      unawaited(TripOverlayService.hide());
    });
    unawaited(_restoreSettings());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_promptForMissingPermissions());
    });
  }

  Future<void> _restoreSettings() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted) return;
      ref.read(hudModeProvider.notifier).state =
          preferences.getBool('hud_mode_enabled') ?? false;
      ref.read(radarAlertsEnabledProvider.notifier).state =
          preferences.getBool('radar_alerts_enabled') ?? true;
      ref.read(speedLimitAlertsEnabledProvider.notifier).state =
          preferences.getBool('speed_limit_alerts_enabled') ?? true;
      ref.read(voiceAlertsEnabledProvider.notifier).state =
          preferences.getBool('voice_alerts_enabled') ?? true;
      ref.read(tripBubbleEnabledProvider.notifier).state =
          preferences.getBool('trip_bubble_enabled') ?? true;
      final autoTripEnabled = preferences.getBool('auto_trip_enabled') ?? false;
      final bluetoothTrigger =
          preferences.getBool('auto_trip_bluetooth_enabled') ?? false;
      final speedTrigger =
          preferences.getBool('auto_trip_speed_enabled') ?? false;
      final courierMode = preferences.getBool('courier_mode_enabled') ?? false;
      ref.read(autoTripEnabledProvider.notifier).state = autoTripEnabled;
      ref.read(autoTripBluetoothEnabledProvider.notifier).state =
          bluetoothTrigger;
      ref.read(autoTripSpeedEnabledProvider.notifier).state = speedTrigger;
      ref.read(courierModeEnabledProvider.notifier).state = courierMode;
      ref.read(tripServiceProvider).setCourierModeEnabled(courierMode);
      _syncAutomaticTripController();
    } catch (error) {
      debugPrint('Could not restore app settings: $error');
    }
  }

  void _handleTripState(TripState state) {
    final previous = _latestTripState;
    _latestTripState = state;
    _syncAutomaticTripController();
    if (state.isActive && ref.read(voiceAlertsEnabledProvider)) {
      final now = DateTime.now();
      if (state.speedLimitStatus == SpeedLimitStatus.dangerZone &&
          previous.speedLimitStatus != SpeedLimitStatus.dangerZone &&
          _cooldownElapsed('speed-limit', now, const Duration(minutes: 1))) {
        unawaited(SystemSound.play(SystemSoundType.alert));
      }

      final latitude = state.latitude;
      final longitude = state.longitude;
      if (latitude != null && longitude != null) {
        final alerts = ref
            .read(radarServiceProvider)
            .getActiveAlerts(latitude, longitude);
        if (alerts.isNotEmpty &&
            _cooldownElapsed(
              'radar:${alerts.first.camera.name}',
              now,
              const Duration(minutes: 3),
            )) {
          unawaited(SystemSound.play(SystemSoundType.alert));
        }
      }
    }
    if (!state.isActive) {
      unawaited(TripOverlayService.hide());
    } else if (_isInBackground) {
      unawaited(_showOrUpdateBubble(state));
    }
  }

  void _syncAutomaticTripController() {
    if (!mounted) return;
    final service = ref.read(tripServiceProvider);
    unawaited(
      _automaticTripController.configure(
        enabled: ref.read(autoTripEnabledProvider),
        speedTriggerEnabled: ref.read(autoTripSpeedEnabledProvider),
        bluetoothTriggerEnabled: ref.read(autoTripBluetoothEnabledProvider),
        tripIsActive: service.isActive,
        vehicle: ref.read(selectedVehicleProvider),
        startTrip: _startAutomatically,
        stopTrip: _stopAutomatically,
        onError: (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(SnackBar(content: Text('Otomatik sürüş: $error')));
        },
      ),
    );
  }

  Future<void> _startAutomatically() async {
    final vehicle = ref.read(selectedVehicleProvider);
    if (vehicle == null) {
      throw StateError('Otomatik sürüş için önce bir araç seçin.');
    }
    await ref.read(tripServiceProvider).startTrip(vehicle);
  }

  Future<void> _stopAutomatically() async {
    final state = await ref.read(tripServiceProvider).stopTrip();
    ref.read(mapToggleProvider.notifier).state = false;
    ref.read(plannedRouteProvider.notifier).state = null;
    _tripsFuture = DatabaseService.instance.getTrips();
    if (mounted && !_isInBackground) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Otomatik sürüş tamamlandı · ${state.distanceKm.toStringAsFixed(1)} km · '
            '₺${state.totalCostTry.toStringAsFixed(2)}',
          ),
        ),
      );
    }
  }

  bool _cooldownElapsed(String key, DateTime now, Duration cooldown) {
    final lastAlert = _alertCooldowns[key];
    if (lastAlert != null && now.difference(lastAlert) < cooldown) return false;
    _alertCooldowns[key] = now;
    return true;
  }

  Future<void> _promptForMissingPermissions() async {
    try {
      final statuses = await AppPermissionService.checkStatuses();
      if (!mounted || statuses.values.every((status) => status.isGranted)) {
        return;
      }
      final shouldRequest = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('İzinler hakkında'),
          content: const Text(
            'Sürüş takibi için konum, uyarılar için bildirim, araç '
            'Bluetooth bağlantısı ve isteğe bağlı yüzen sürüş baloncuğu '
            'izinleri gerekir. İzinleri sırayla şimdi gözden geçirebilirsiniz; '
            'seçiminizi daha sonra Profil > İzinleri Gözden Geçir bölümünden '
            'de değiştirebilirsiniz.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Şimdi değil'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('İzinleri gözden geçir'),
            ),
          ],
        ),
      );
      if (shouldRequest == true && mounted) {
        final results = await AppPermissionService.requestMissing();
        if (!mounted) return;
        final missing = results.entries
            .where((entry) => !entry.value.isGranted)
            .map((entry) => entry.key)
            .toList();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              missing.isEmpty
                  ? 'Gerekli izinler etkin.'
                  : 'İzin verilmedi: ${missing.join(', ')}',
            ),
          ),
        );
      }
    } catch (error) {
      debugPrint('Could not check or request app permissions: $error');
    }
  }

  Future<void> _showOrUpdateBubble(TripState state) async {
    if (!ref.read(tripBubbleEnabledProvider)) return;
    if (!_hasOverlayPermission) {
      if (_overlayPermissionRequestPending) return;
      _overlayPermissionRequestPending = true;
      _hasOverlayPermission = await TripOverlayService.requestPermission();
      if (!_hasOverlayPermission) return;
    }
    await TripOverlayService.show(
      speedKmh: state.currentSpeedKmh,
      costTry: state.totalCostTry,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _isInBackground = true;
      if (_latestTripState.isActive) {
        unawaited(_showOrUpdateBubble(_latestTripState));
      }
    } else if (state == AppLifecycleState.resumed) {
      _isInBackground = false;
      _overlayPermissionRequestPending = false;
      _hasOverlayPermission = false;
      unawaited(TripOverlayService.hide());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tripSubscription.cancel();
    _overlayTapSubscription.cancel();
    unawaited(_automaticTripController.dispose());
    unawaited(TripOverlayService.hide());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      autoTripEnabledProvider,
      (_, _) => _syncAutomaticTripController(),
    );
    ref.listen<bool>(
      autoTripBluetoothEnabledProvider,
      (_, _) => _syncAutomaticTripController(),
    );
    ref.listen<bool>(
      autoTripSpeedEnabledProvider,
      (_, _) => _syncAutomaticTripController(),
    );
    ref.listen<bool>(courierModeEnabledProvider, (_, next) {
      ref.read(tripServiceProvider).setCourierModeEnabled(next);
    });
    ref.listen<Vehicle?>(
      selectedVehicleProvider,
      (_, _) => _syncAutomaticTripController(),
    );
    final selectedVehicle = ref.watch(selectedVehicleProvider);
    final tripAsync = ref.watch(tripStateProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final showMap = ref.watch(mapToggleProvider);
    final hudEnabled = ref.watch(hudModeProvider);

    final tripState = tripAsync.valueOrNull ?? TripState.initial();
    final isTripping = tripState.isActive;
    final mapWidget = GoogleMapRouteView(
      tripState: tripState,
      vehicle: selectedVehicle,
      plannedRoute: ref.watch(plannedRouteProvider),
      routeService: ref.read(routeServiceProvider),
      fuelPriceService: ref.read(fuelPriceServiceProvider),
      searchPlaces: (query, location) => ref.read(
        placeSearchProvider(
          PlaceSearchRequest(query: query, location: location),
        ).future,
      ),
      cameras: ref.watch(radarServiceProvider).cameras,
      onRouteChanged: (route) {
        ref.read(plannedRouteProvider.notifier).state = route;
      },
    );
    final Widget page = switch (_selectedTabIndex) {
      0 =>
        isTripping
            ? _ActiveTripContainer(
                tripState: tripState,
                colorScheme: colorScheme,
                ref: ref,
                showMap: showMap,
              )
            : HomeDashboard(
                vehicle: selectedVehicle,
                tripState: tripState,
                tripsFuture: _tripsFuture,
                onStartTrip: _startTripFromDashboard,
                onOpenMap: () => setState(() => _selectedTabIndex = 1),
                onOpenHistory: () => setState(() => _selectedTabIndex = 2),
                onOpenSummary: () => setState(() => _selectedTabIndex = 3),
                onOpenSettings: () => setState(() => _selectedTabIndex = 4),
              ),
      1 =>
        isTripping
            ? _ActiveTripContainer(
                tripState: tripState,
                colorScheme: colorScheme,
                ref: ref,
                showMap: true,
              )
            : mapWidget,
      2 => const TripHistoryScreen(),
      3 => FuelSummaryTab(
        tripsFuture: _tripsFuture,
        onOpenHistory: () => setState(() => _selectedTabIndex = 2),
        onReset: (period) async {
          final messenger = ScaffoldMessenger.of(context);
          try {
            final range = _summaryPeriodRange(period);
            await DatabaseService.instance.deleteTripsInRange(
              start: range.$1,
              end: range.$2,
            );
            final refreshedTrips = DatabaseService.instance.getTrips();
            await refreshedTrips;
            if (!mounted) return;
            setState(() {
              _tripsFuture = refreshedTrips;
            });
            messenger
              ..clearSnackBars()
              ..showSnackBar(
                const SnackBar(
                  content: Text(
                    'Seçilen kapsamdaki sürüş kayıtları sıfırlandı.',
                  ),
                ),
              );
          } catch (error) {
            if (!mounted) return;
            messenger.showSnackBar(
              SnackBar(content: Text('Kayıtlar sıfırlanamadı: $error')),
            );
          }
        },
      ),
      _ => const SettingsScreen(),
    };

    Widget scaffold = PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_selectedTabIndex != 0) {
          setState(() => _selectedTabIndex = 0);
          ref.read(mapToggleProvider.notifier).state = false;
          return;
        }

        final now = DateTime.now();
        final lastPress = _lastBackPressAt;
        if (lastPress != null &&
            now.difference(lastPress) <= const Duration(seconds: 2)) {
          unawaited(SystemNavigator.pop());
          return;
        }
        _lastBackPressAt = now;
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              content: Text('Çıkmak için tekrar geri tuşuna basın.'),
              duration: Duration(seconds: 2),
            ),
          );
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B100D),
        appBar: _selectedTabIndex == 0
            ? AppBar(
                title: const Text(
                  'FuelTracker',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                actions: [
                  IconButton(
                    icon: Icon(
                      hudEnabled ? Icons.flip : Icons.flip_outlined,
                      color: hudEnabled
                          ? const Color(0xFF6F9B72)
                          : colorScheme.onSurface,
                    ),
                    tooltip: 'HUD Modu',
                    onPressed: () async {
                      final enabled = !ref.read(hudModeProvider);
                      ref.read(hudModeProvider.notifier).state = enabled;
                      try {
                        final preferences =
                            await SharedPreferences.getInstance();
                        await preferences.setBool('hud_mode_enabled', enabled);
                      } catch (error) {
                        debugPrint('Could not save HUD preference: $error');
                      }
                    },
                  ),
                  if (isTripping)
                    IconButton(
                      icon: Icon(showMap ? Icons.speed : Icons.map_outlined),
                      tooltip: showMap ? 'Telemetri' : 'Harita',
                      onPressed: () {
                        ref.read(mapToggleProvider.notifier).state = !showMap;
                      },
                    ),
                ],
              )
            : null,
        body: SafeArea(top: _selectedTabIndex != 0, bottom: false, child: page),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _selectedTabIndex,
          onDestinationSelected: (index) {
            setState(() => _selectedTabIndex = index);
            if (index == 1) {
              ref.read(mapToggleProvider.notifier).state = true;
            } else if (index == 0) {
              ref.read(mapToggleProvider.notifier).state = false;
            }
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Ana Sayfa',
            ),
            NavigationDestination(
              icon: Icon(Icons.map_outlined),
              selectedIcon: Icon(Icons.map_rounded),
              label: 'Harita',
            ),
            NavigationDestination(
              icon: Icon(Icons.route_outlined),
              selectedIcon: Icon(Icons.route_rounded),
              label: 'Yolculuk',
            ),
            NavigationDestination(
              icon: Icon(Icons.local_gas_station_outlined),
              selectedIcon: Icon(Icons.local_gas_station_rounded),
              label: 'Yakıt & Özet',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline_rounded),
              selectedIcon: Icon(Icons.person_rounded),
              label: 'Profil',
            ),
          ],
        ),
      ),
    );

    if (hudEnabled) {
      return Transform(
        alignment: Alignment.center,
        transform: Matrix4.rotationX(math.pi),
        child: scaffold,
      );
    }

    return scaffold;
  }

  Future<void> _startTripFromDashboard() async {
    final vehicle = ref.read(selectedVehicleProvider);
    if (vehicle == null) {
      setState(() => _selectedTabIndex = 4);
      return;
    }
    try {
      await ref.read(tripServiceProvider).startTrip(vehicle);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Sürüş başlatılamadı: $error')));
    }
  }
}

class _ActiveTripContainer extends StatelessWidget {
  const _ActiveTripContainer({
    required this.tripState,
    required this.colorScheme,
    required this.ref,
    required this.showMap,
  });

  final TripState tripState;
  final ColorScheme colorScheme;
  final WidgetRef ref;
  final bool showMap;

  @override
  Widget build(BuildContext context) {
    final vehicle = ref.watch(selectedVehicleProvider);
    final radarEnabled = ref.watch(radarAlertsEnabledProvider);
    final speedLimitEnabled = ref.watch(speedLimitAlertsEnabledProvider);
    final plannedRoute = ref.watch(plannedRouteProvider);
    final radarService = ref.watch(radarServiceProvider);
    final radarAlerts = radarEnabled
        ? ref.watch(
            radarAlertsProvider((tripState.latitude, tripState.longitude)),
          )
        : const <RadarAlert>[];
    final nearestAlert = radarAlerts.isNotEmpty ? radarAlerts.first : null;

    return Stack(
      children: [
        if (showMap)
          GoogleMapRouteView(
            tripState: tripState,
            vehicle: vehicle,
            plannedRoute: plannedRoute,
            routeService: ref.read(routeServiceProvider),
            fuelPriceService: ref.read(fuelPriceServiceProvider),
            searchPlaces: (query, location) => ref.read(
              placeSearchProvider(
                PlaceSearchRequest(query: query, location: location),
              ).future,
            ),
            cameras: radarService.cameras,
            onRouteChanged: (route) {
              ref.read(plannedRouteProvider.notifier).state = route;
            },
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              children: [
                _ConnectionStatusHeader(
                  colorScheme: colorScheme,
                  isTripping: true,
                ),
                const SizedBox(height: 32),
                Expanded(
                  child: _ActiveTripTelemetry(
                    tripState: tripState,
                    colorScheme: colorScheme,
                    ref: ref,
                  ),
                ),
              ],
            ),
          ),

        if (speedLimitEnabled && tripState.currentSpeedLimit != null)
          Positioned(
            top: 16,
            right: 16,
            child: _SpeedLimitBadge(
              speedLimit: tripState.currentSpeedLimit!,
              status: tripState.speedLimitStatus,
            ),
          ),

        if (nearestAlert != null)
          Positioned(
            top: 16,
            left: 16,
            right: speedLimitEnabled && tripState.currentSpeedLimit != null
                ? 96
                : 16,
            child: _RadarWarningBanner(alert: nearestAlert),
          ),

        if (showMap)
          Positioned(
            top: nearestAlert == null ? 16 : 72,
            left: 16,
            child: _TripModeBadge(isLongTrip: tripState.isLongTripMode),
          ),

        if (showMap && tripState.courierModeEnabled)
          Positioned(
            top: nearestAlert == null ? 56 : 112,
            left: 16,
            right: 16,
            child: Wrap(
              spacing: 6,
              children: [
                _CourierPackageCounter(
                  tripState: tripState,
                  onAddPackage: () =>
                      ref.read(tripServiceProvider).addDeliveredPackage(),
                ),
                const SizedBox(width: 6),
                _CourierReturnButton(
                  onPressed: () => _returnToSavedCenter(ref, context),
                ),
              ],
            ),
          ),

        if (showMap)
          Positioned(
            bottom: 24,
            left: 24,
            right: 24,
            child: SizedBox(
              height: 56,
              child: FilledButton(
                onPressed: () => _stopTripAndShowSummary(context),
                style: FilledButton.styleFrom(
                  backgroundColor: colorScheme.surface,
                  foregroundColor: colorScheme.onSurface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'SÜRÜŞÜ BİTİR',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _stopTripAndShowSummary(BuildContext context) async {
    final state = await ref.read(tripServiceProvider).stopTrip();
    if (context.mounted) {
      ref.read(mapToggleProvider.notifier).state = false;
      ref.read(plannedRouteProvider.notifier).state = null;
      _showTripSummary(context, state);
    }
  }

  void _showTripSummary(BuildContext context, TripState state) {
    showModalBottomSheet(
      context: context,
      backgroundColor: colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        final avgSpeed = state.distanceKm > 0 && state.elapsedSeconds > 0
            ? (state.distanceKm / (state.elapsedSeconds / 3600))
            : 0.0;
        final summaryText =
            'Yolculuk ${(state.elapsedSeconds / 60).toStringAsFixed(1)} dk '
            '(${state.isLongTripMode ? "Uzun Yol" : "Şehir İçi"}) '
            '(${state.distanceKm.toStringAsFixed(1)} km) sürdü. '
            'Toplam Yakıt: ${state.totalFuelUsedLiters.toStringAsFixed(2)} L '
            '(${state.totalCostTry.toStringAsFixed(2)} ₺)';

        return Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Sürüş Özeti',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 24),
              _TripModeBadge(isLongTrip: state.isLongTripMode),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  _SummaryItem(
                    label: 'MESAFE',
                    value: '${state.distanceKm.toStringAsFixed(1)} km',
                  ),
                  _SummaryItem(
                    label: 'SÜRE',
                    value:
                        '${(state.elapsedSeconds / 60).toStringAsFixed(1)} dk',
                  ),
                  _SummaryItem(
                    label: 'ORT HIZ',
                    value: '${avgSpeed.toStringAsFixed(1)} km/s',
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _SummaryItem(
                    label: 'YAKIT',
                    value: '${state.totalFuelUsedLiters.toStringAsFixed(2)} L',
                  ),
                  _SummaryItem(
                    label: 'TOPLAM MALİYET',
                    value: '₺ ${state.totalCostTry.toStringAsFixed(2)}',
                    valueColor: const Color(0xFF6F9B72),
                  ),
                  _SummaryItem(
                    label: '₺/100KM',
                    value: '₺ ${state.costPer100Km.toStringAsFixed(2)}',
                  ),
                ],
              ),
              if (state.courierModeEnabled) ...[
                const SizedBox(height: 14),
                Text(
                  'Teslim edilen: ${state.deliveredPackages} paket  ·  '
                  'Paket başı: ${state.deliveredPackages > 0 ? (state.totalCostTry / state.deliveredPackages).toStringAsFixed(2) : "-"} ₺',
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: summaryText));
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Sürüş özeti panoya kopyalandı'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text(
                    'KOPYALA / PAYLAŞ',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.0,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.onSurface,
                    foregroundColor: colorScheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }
}

class _RadarWarningBanner extends StatelessWidget {
  const _RadarWarningBanner({required this.alert});

  final RadarAlert alert;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.red.shade900.withAlpha(230),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.red.shade400, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.red.shade900.withAlpha(120),
            blurRadius: 12,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.speed, color: Colors.white, size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Sabit Hız Kamerası',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                Text(
                  '${alert.camera.maxSpeedKmh} km/s  |  Kalan: ${alert.distanceMeters.toStringAsFixed(0)} m',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryItem extends StatelessWidget {
  const _SummaryItem({
    required this.label,
    required this.value,
    this.valueColor,
  });
  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: valueColor ?? Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}

class _SpeedLimitBadge extends StatelessWidget {
  const _SpeedLimitBadge({required this.speedLimit, required this.status});

  final int speedLimit;
  final SpeedLimitStatus status;

  @override
  Widget build(BuildContext context) {
    Color borderColor;
    Color bgColor = Theme.of(context).colorScheme.surface;
    Color textColor = Theme.of(context).colorScheme.onSurface;

    switch (status) {
      case SpeedLimitStatus.safe:
      case SpeedLimitStatus.unknown:
        borderColor = const Color(0xFFE53935);
        break;
      case SpeedLimitStatus.toleranceZone:
        borderColor = Colors.amber;
        bgColor = Colors.amber.withAlpha(20);
        textColor = Colors.amber;
        break;
      case SpeedLimitStatus.dangerZone:
        borderColor = const Color(0xFFE53935);
        bgColor = const Color(0xFFE53935);
        textColor = Colors.white;
        break;
    }

    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: bgColor,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: 6),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 4)),
        ],
      ),
      alignment: Alignment.center,
      child: Text(
        speedLimit.toString(),
        style: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w900,
          color: textColor,
        ),
      ),
    );
  }
}

class _ConnectionStatusHeader extends StatelessWidget {
  const _ConnectionStatusHeader({
    required this.colorScheme,
    required this.isTripping,
  });
  final ColorScheme colorScheme;
  final bool isTripping;
  @override
  Widget build(BuildContext context) {
    final statusColor = isTripping
        ? const Color(0xFF6F9B72)
        : colorScheme.onSurfaceVariant;
    final statusText = isTripping ? 'SÜRÜŞ AKTİF' : 'BLUETOOTH BEKLENİYOR';
    final statusIcon = isTripping
        ? Icons.bluetooth_connected
        : Icons.bluetooth_searching;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(statusIcon, color: statusColor, size: 16),
        const SizedBox(width: 8),
        Text(
          statusText,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
            color: statusColor,
          ),
        ),
      ],
    );
  }
}

class _CourierPackageCounter extends StatelessWidget {
  const _CourierPackageCounter({
    required this.tripState,
    required this.onAddPackage,
  });

  final TripState tripState;
  final VoidCallback onAddPackage;

  @override
  Widget build(BuildContext context) {
    final packageCost = tripState.deliveredPackages > 0
        ? tripState.totalCostTry / tripState.deliveredPackages
        : 0.0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2421).withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF557A58)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${tripState.deliveredPackages} paket · '
            '₺${packageCost.toStringAsFixed(2)}/paket',
            style: const TextStyle(
              color: Color(0xFFF5F7F6),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onAddPackage,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFB8C99A),
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('+1 Paket'),
          ),
        ],
      ),
    );
  }
}

class _CourierReturnButton extends StatelessWidget {
  const _CourierReturnButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFF1F2421).withValues(alpha: 0.96),
    borderRadius: BorderRadius.circular(14),
    child: IconButton(
      tooltip: 'Favori merkeze dön',
      onPressed: onPressed,
      icon: const Icon(Icons.home_work_outlined),
      color: const Color(0xFFB8C99A),
    ),
  );
}

class _ActiveTripTelemetry extends StatelessWidget {
  const _ActiveTripTelemetry({
    required this.tripState,
    required this.colorScheme,
    required this.ref,
  });

  final TripState tripState;
  final ColorScheme colorScheme;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Center(child: _buildStateBadge())),
            _TripModeBadge(isLongTrip: tripState.isLongTripMode),
          ],
        ),
        if (tripState.courierModeEnabled) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _CourierPackageCounter(
                tripState: tripState,
                onAddPackage: () =>
                    ref.read(tripServiceProvider).addDeliveredPackage(),
              ),
              _CourierReturnButton(
                onPressed: () => _returnToSavedCenter(ref, context),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Expanded(
          flex: 5,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      TweenAnimationBuilder<double>(
                        tween: Tween<double>(
                          begin: 0,
                          end: tripState.dashboardSpeedKmh,
                        ),
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        builder: (context, value, child) => Text(
                          value.toStringAsFixed(0),
                          style: TextStyle(
                            fontSize: 118,
                            fontWeight: FontWeight.w800,
                            height: 0.95,
                            letterSpacing: -5,
                            color: tripState.isGpsLost
                                ? colorScheme.onSurface.withAlpha(100)
                                : colorScheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'km/h',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        tripState.isGpsLost ? Icons.gps_off : Icons.gps_fixed,
                        size: 14,
                        color: tripState.isGpsLost
                            ? colorScheme.error
                            : colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        tripState.isGpsLost
                            ? 'GPS SİNYALİ ZAYIF'
                            : 'GPS  ·  ${tripState.formattedElapsedTime}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.6,
                          color: tripState.isGpsLost
                              ? colorScheme.error
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Card(
          color: colorScheme.surfaceContainerHighest.withAlpha(110),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                const Icon(
                  Icons.local_gas_station_outlined,
                  color: Color(0xFF53D6A4),
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'YAKIT TUTARI',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '₺${tripState.totalCostTry.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      tripState.fuelPricePerLiter > 0
                          ? '₺${tripState.fuelPricePerLiter.toStringAsFixed(2)}/L'
                          : 'Fiyat yok',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${tripState.totalFuelUsedLiters.toStringAsFixed(2)} L',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 13),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withAlpha(70),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              _TelemetryValue(
                label: 'MESAFE',
                value: '${tripState.distanceKm.toStringAsFixed(1)} km',
              ),
              _TelemetryValue(
                label: 'TÜKETİM',
                value:
                    '${tripState.instantConsumption.toStringAsFixed(1)} L/100',
              ),
              _TelemetryValue(
                label: 'ORT. MALİYET',
                value: '₺${tripState.costPer100Km.toStringAsFixed(0)}/100',
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 54,
          child: FilledButton.icon(
            onPressed: () => _stopTripAndShowSummary(context),
            icon: const Icon(Icons.stop_circle_outlined),
            label: const Text('SÜRÜŞÜ BİTİR'),
            style: FilledButton.styleFrom(
              backgroundColor: colorScheme.errorContainer,
              foregroundColor: colorScheme.onErrorContainer,
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _buildStateBadge() {
    if (tripState.accelerationFactor <= 1.05 &&
        tripState.currentSpeedKmh > 10) {
      return const _StatusBadge(text: 'ECO', color: Color(0xFF6F9B72));
    } else if (tripState.currentSpeedKmh > 10 &&
        tripState.accelerationFactor >= 1.25) {
      return const _StatusBadge(text: 'TORK / TURBO', color: Color(0xFFFF5252));
    }
    return const SizedBox(height: 24);
  }

  Future<void> _stopTripAndShowSummary(BuildContext context) async {
    final state = await ref.read(tripServiceProvider).stopTrip();
    if (context.mounted) {
      ref.read(mapToggleProvider.notifier).state = false;
      ref.read(plannedRouteProvider.notifier).state = null;
      _showTripSummary(context, state);
    }
  }

  void _showTripSummary(BuildContext context, TripState state) {
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      backgroundColor: cs.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        final avgSpeed = state.distanceKm > 0 && state.elapsedSeconds > 0
            ? (state.distanceKm / (state.elapsedSeconds / 3600))
            : 0.0;
        final summaryText =
            'Yolculuk ${(state.elapsedSeconds / 60).toStringAsFixed(1)} dk '
            '(${state.distanceKm.toStringAsFixed(1)} km) sürdü. '
            'Toplam Yakıt: ${state.totalFuelUsedLiters.toStringAsFixed(2)} L '
            '(${state.totalCostTry.toStringAsFixed(2)} ₺)';

        return Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Sürüş Özeti',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _SummaryItem(
                    label: 'MESAFE',
                    value: '${state.distanceKm.toStringAsFixed(1)} km',
                  ),
                  _SummaryItem(
                    label: 'SÜRE',
                    value:
                        '${(state.elapsedSeconds / 60).toStringAsFixed(1)} dk',
                  ),
                  _SummaryItem(
                    label: 'ORT HIZ',
                    value: '${avgSpeed.toStringAsFixed(1)} km/s',
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _SummaryItem(
                    label: 'YAKIT',
                    value: '${state.totalFuelUsedLiters.toStringAsFixed(2)} L',
                  ),
                  _SummaryItem(
                    label: 'TOPLAM MALİYET',
                    value: '₺ ${state.totalCostTry.toStringAsFixed(2)}',
                    valueColor: const Color(0xFF6F9B72),
                  ),
                  _SummaryItem(
                    label: '₺/100KM',
                    value: '₺ ${state.costPer100Km.toStringAsFixed(2)}',
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _TripModeBadge(isLongTrip: state.isLongTripMode),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: summaryText));
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Sürüş özeti panoya kopyalandı'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text(
                    'KOPYALA / PAYLAŞ',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.0,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.onSurface,
                    foregroundColor: cs.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withAlpha(150), width: 1),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.0,
          color: color,
        ),
      ),
    );
  }
}

class _TelemetryValue extends StatelessWidget {
  const _TelemetryValue({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _TripModeBadge extends StatelessWidget {
  const _TripModeBadge({required this.isLongTrip});

  final bool isLongTrip;

  @override
  Widget build(BuildContext context) {
    final color = isLongTrip
        ? const Color(0xFF55C8E8)
        : const Color(0xFF69C58B);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(100)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isLongTrip ? Icons.add_road : Icons.location_city_outlined,
            size: 15,
            color: color,
          ),
          const SizedBox(width: 6),
          Text(
            isLongTrip ? 'UZUN YOL' : 'ŞEHİR İÇİ',
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}
