import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/trip_state.dart';
import '../models/vehicle_model.dart';
import '../providers/radar_provider.dart';
import '../providers/route_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/vehicle_provider.dart';
import '../services/radar_service.dart';
import '../services/route_service.dart';
import '../services/trip_overlay_service.dart';
import '../services/automatic_trip_controller.dart';
import '../services/database_service.dart';
import '../services/app_permission_service.dart';
import '../services/fuel_price_service.dart';
import 'settings_screen.dart';
import 'trip_history_screen.dart';

/// Harita/Telemetri görünüm geçişini tutan UI provider.
final mapToggleProvider = StateProvider.autoDispose<bool>((ref) => false);

(DateTime?, DateTime?) _summaryPeriodRange(_SummaryPeriod period) {
  final now = DateTime.now();
  switch (period) {
    case _SummaryPeriod.today:
      final start = DateTime(now.year, now.month, now.day);
      return (start, start.add(const Duration(days: 1)));
    case _SummaryPeriod.week:
      final today = DateTime(now.year, now.month, now.day);
      final start = today.subtract(Duration(days: now.weekday - 1));
      return (start, start.add(const Duration(days: 7)));
    case _SummaryPeriod.month:
      final start = DateTime(now.year, now.month);
      return (start, DateTime(now.year, now.month + 1));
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
    final mapWidget = _MinimalMapView(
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
            : _HomeDashboard(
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
      3 => _FuelSummaryTab(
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
            if (!mounted) return;
            setState(() => _tripsFuture = DatabaseService.instance.getTrips());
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

class _HomeDashboard extends StatelessWidget {
  const _HomeDashboard({
    required this.vehicle,
    required this.tripState,
    required this.tripsFuture,
    required this.onStartTrip,
    required this.onOpenMap,
    required this.onOpenHistory,
    required this.onOpenSummary,
    required this.onOpenSettings,
  });

  final Vehicle? vehicle;
  final TripState tripState;
  final Future<List<Map<String, dynamic>>> tripsFuture;
  final VoidCallback onStartTrip;
  final VoidCallback onOpenMap;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenSummary;
  final VoidCallback onOpenSettings;

  static const _accent = Color(0xFF6F9B72);
  static const _card = Color(0xFF121915);
  static const _border = Color(0xFF2A382E);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'YOLUN AÇIK OLSUN',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _accent,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.4,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    vehicle?.name ?? 'Aracını tanımla',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                  if (vehicle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        '${vehicle!.fuelType} · Şehir içi '
                        '${vehicle!.cityConsumption.toStringAsFixed(1)} L/100 km',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: onOpenSettings,
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: const Color(0xFF1E2A20),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: _border),
                ),
                child: const Icon(
                  Icons.directions_car_filled_rounded,
                  color: _accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: _border),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF19241B), Color(0xFF111713)],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.route_rounded, color: _accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          vehicle == null
                              ? 'Aracını ekle'
                              : 'Sürüşe hazır mısın?',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          vehicle == null
                              ? 'Kataloğundan aracını seç'
                              : 'Yolculuğunu takip etmeye başla',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.more_horiz, color: Color(0xFF839087)),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton.icon(
                  onPressed: vehicle == null ? onOpenSettings : onStartTrip,
                  icon: Icon(
                    vehicle == null
                        ? Icons.add_rounded
                        : Icons.play_arrow_rounded,
                  ),
                  label: Text(
                    vehicle == null ? 'ARAÇ EKLE' : 'SÜRÜŞÜ BAŞLAT',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: const Color(0xFF172012),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _DashboardSectionTitle(
          title: 'Sürüş özeti',
          actionLabel: 'Tümünü gör',
          onAction: onOpenSummary,
        ),
        const SizedBox(height: 11),
        FutureBuilder<List<Map<String, dynamic>>>(
          future: tripsFuture,
          builder: (context, snapshot) {
            final trips = snapshot.data ?? const <Map<String, dynamic>>[];
            final distance = trips.fold<double>(
              0,
              (sum, trip) => sum + _mapNumber(trip['distanceKm']),
            );
            final spent = trips.fold<double>(
              0,
              (sum, trip) => sum + _mapNumber(trip['totalCostTry']),
            );
            final fuel = trips.fold<double>(
              0,
              (sum, trip) => sum + _mapNumber(trip['fuelConsumedLiters']),
            );
            return Row(
              children: [
                Expanded(
                  child: _DashboardMetric(
                    label: 'TOPLAM MESAFE',
                    value: '${distance.toStringAsFixed(1)} km',
                    icon: Icons.near_me_outlined,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _DashboardMetric(
                    label: 'YAKIT GİDERİ',
                    value: '₺${spent.toStringAsFixed(0)}',
                    icon: Icons.payments_outlined,
                    accent: true,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: _DashboardMetric(
                    label: 'TÜKETİM',
                    value: '${fuel.toStringAsFixed(1)} L',
                    icon: Icons.local_gas_station_outlined,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        _DashboardSectionTitle(title: 'Hızlı erişim'),
        const SizedBox(height: 11),
        Row(
          children: [
            Expanded(
              child: _DashboardAction(
                icon: Icons.map_outlined,
                title: 'Harita & rota',
                subtitle: 'Yer ara, rota oluştur',
                onTap: onOpenMap,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _DashboardAction(
                icon: Icons.receipt_long_outlined,
                title: 'Yakıt özeti',
                subtitle: 'Gider ve istatistikler',
                onTap: onOpenSummary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _DashboardAction(
          icon: Icons.notifications_active_outlined,
          title: 'Uyarılar ve araç ayarları',
          subtitle: 'Radar, hız sınırı, yakıt fiyatı ve araç kataloğu',
          onTap: onOpenSettings,
          horizontal: true,
        ),
        if (tripState.isActive) ...[
          const SizedBox(height: 16),
          Text(
            'Aktif sürüş: ${tripState.distanceKm.toStringAsFixed(1)} km · '
            '₺${tripState.totalCostTry.toStringAsFixed(2)}',
            style: theme.textTheme.bodySmall?.copyWith(color: _accent),
          ),
        ],
      ],
    );
  }
}

class _FuelSummaryTab extends StatefulWidget {
  const _FuelSummaryTab({
    required this.tripsFuture,
    required this.onOpenHistory,
    required this.onReset,
  });

  final Future<List<Map<String, dynamic>>> tripsFuture;
  final VoidCallback onOpenHistory;
  final Future<void> Function(_SummaryPeriod period) onReset;

  @override
  State<_FuelSummaryTab> createState() => _FuelSummaryTabState();
}

class _FuelSummaryTabState extends State<_FuelSummaryTab> {
  _SummaryPeriod _period = _SummaryPeriod.month;

  Future<void> _confirmReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Özet verilerini sıfırla?'),
        content: Text(
          _period == _SummaryPeriod.month
              ? 'Bu ayın sürüş kayıtları ve bu kapsamdaki özet metrikleri silinecek. Bu işlem geri alınamaz.'
              : _period == _SummaryPeriod.week
              ? 'Bu haftanın sürüş kayıtları ve bu kapsamdaki özet metrikleri silinecek. Bu işlem geri alınamaz.'
              : 'Bugünün sürüş kayıtları ve bu kapsamdaki özet metrikleri silinecek. Bu işlem geri alınamaz.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('İptal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Evet, Sıfırla'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await widget.onReset(_period);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Yakıt & Özet'),
        actions: [
          TextButton.icon(
            onPressed: _confirmReset,
            icon: const Icon(Icons.delete_sweep_outlined),
            label: const Text('Sıfırla'),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: widget.tripsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(color: Color(0xFF6F9B72)),
            );
          }
          if (snapshot.hasError) {
            return Center(child: Text('Özet yüklenemedi: ${snapshot.error}'));
          }
          final allTrips = snapshot.data ?? const <Map<String, dynamic>>[];
          final now = DateTime.now();
          final filtered = allTrips.where((trip) {
            final rawDate = trip['startTime'] as String?;
            final date = rawDate == null ? null : DateTime.tryParse(rawDate);
            if (date == null) return false;
            final localDate = date.toLocal();
            return switch (_period) {
              _SummaryPeriod.today =>
                localDate.year == now.year &&
                    localDate.month == now.month &&
                    localDate.day == now.day,
              _SummaryPeriod.week =>
                !localDate.isBefore(
                      DateTime(
                        now.year,
                        now.month,
                        now.day,
                      ).subtract(Duration(days: now.weekday - 1)),
                    ) &&
                    !localDate.isAfter(now),
              _SummaryPeriod.month =>
                localDate.year == now.year && localDate.month == now.month,
            };
          }).toList();
          final totalCost = filtered.fold<double>(
            0,
            (sum, trip) => sum + _mapNumber(trip['totalCostTry']),
          );
          final totalDistance = filtered.fold<double>(
            0,
            (sum, trip) => sum + _mapNumber(trip['distanceKm']),
          );
          final totalFuel = filtered.fold<double>(
            0,
            (sum, trip) => sum + _mapNumber(trip['fuelConsumedLiters']),
          );
          final avgSpeed = filtered.isEmpty
              ? 0.0
              : filtered.fold<double>(
                      0,
                      (sum, trip) => sum + _mapNumber(trip['avgSpeedKmh']),
                    ) /
                    filtered.length;
          final costPerKm = totalDistance > 0 ? totalCost / totalDistance : 0.0;

          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: const Color(0xFF2A382E)),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF203222), Color(0xFF121915)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TOPLAM YAKIT GİDERİ',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: const Color(0xFF6F9B72),
                        letterSpacing: 1.3,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '₺${totalCost.toStringAsFixed(2)}',
                      style: theme.textTheme.headlineLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                        letterSpacing: -1,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        _InlineSummary(
                          icon: Icons.route_outlined,
                          text: '${totalDistance.toStringAsFixed(1)} km',
                        ),
                        const SizedBox(width: 18),
                        _InlineSummary(
                          icon: Icons.local_gas_station_outlined,
                          text: '${totalFuel.toStringAsFixed(1)} L',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SegmentedButton<_SummaryPeriod>(
                segments: const [
                  ButtonSegment(
                    value: _SummaryPeriod.today,
                    label: Text('Bugün'),
                  ),
                  ButtonSegment(
                    value: _SummaryPeriod.week,
                    label: Text('Hafta'),
                  ),
                  ButtonSegment(value: _SummaryPeriod.month, label: Text('Ay')),
                ],
                selected: {_period},
                onSelectionChanged: (selection) =>
                    setState(() => _period = selection.first),
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: const Color(0xFF263725),
                  selectedForegroundColor: const Color(0xFF6F9B72),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _DashboardMetric(
                      label: '₺ / KM',
                      value: '₺${costPerKm.toStringAsFixed(2)}',
                      icon: Icons.price_check_outlined,
                      accent: true,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DashboardMetric(
                      label: 'ORT. HIZ',
                      value: '${avgSpeed.toStringAsFixed(0)} km/h',
                      icon: Icons.speed_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _DashboardMetric(
                      label: 'SÜRÜŞ SAYISI',
                      value: '${filtered.length}',
                      icon: Icons.directions_car_outlined,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DashboardMetric(
                      label: 'TOPLAM YAKIT',
                      value: '${totalFuel.toStringAsFixed(1)} L',
                      icon: Icons.local_gas_station_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _DashboardSectionTitle(
                title: 'Son işlemler',
                actionLabel: 'Tüm yolculuklar',
                onAction: widget.onOpenHistory,
              ),
              const SizedBox(height: 8),
              if (filtered.isEmpty)
                const _EmptyTripsCard()
              else
                ...filtered.take(5).map((trip) => _RecentTripRow(trip: trip)),
            ],
          );
        },
      ),
    );
  }
}

enum _SummaryPeriod { today, week, month }

double _mapNumber(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : 0;

class _DashboardSectionTitle extends StatelessWidget {
  const _DashboardSectionTitle({
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        if (actionLabel != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF6F9B72),
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            child: Text(actionLabel!),
          ),
      ],
    );
  }
}

class _DashboardMetric extends StatelessWidget {
  const _DashboardMetric({
    required this.label,
    required this.value,
    required this.icon,
    this.accent = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = accent ? const Color(0xFF6F9B72) : const Color(0xFF9AA79D);
    return Container(
      constraints: const BoxConstraints(minHeight: 100),
      padding: const EdgeInsets.fromLTRB(11, 12, 9, 11),
      decoration: BoxDecoration(
        color: const Color(0xFF121915),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: const Color(0xFF2A382E)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 10),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 9,
              letterSpacing: 0.45,
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _DashboardAction extends StatelessWidget {
  const _DashboardAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.horizontal = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: const Color(0xFF121915),
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: Container(
          constraints: BoxConstraints(minHeight: horizontal ? 74 : 108),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: const Color(0xFF2A382E)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFF6F9B72).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: const Color(0xFF6F9B72)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (horizontal)
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFF829087),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineSummary extends StatelessWidget {
  const _InlineSummary({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 16, color: const Color(0xFF9AA79D)),
      const SizedBox(width: 6),
      Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: const Color(0xFFD8E0D9),
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

class _RecentTripRow extends StatelessWidget {
  const _RecentTripRow({required this.trip});

  final Map<String, dynamic> trip;

  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(trip['startTime'] as String? ?? '')
        ?.toLocal();
    final time = date == null
        ? 'Saat bilgisi yok'
        : '${date.day.toString().padLeft(2, '0')}.'
              '${date.month.toString().padLeft(2, '0')} · '
              '${date.hour.toString().padLeft(2, '0')}:'
              '${date.minute.toString().padLeft(2, '0')}';
    return Container(
      margin: const EdgeInsets.only(top: 7),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF121915),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF2A382E)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.directions_car_outlined,
            color: Color(0xFF6F9B72),
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$time · ${_mapNumber(trip['distanceKm']).toStringAsFixed(1)} km',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Text(
            '₺${_mapNumber(trip['totalCostTry']).toStringAsFixed(2)}',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: const Color(0xFF6F9B72),
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyTripsCard extends StatelessWidget {
  const _EmptyTripsCard();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: const Color(0xFF121915),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFF2A382E)),
    ),
    child: Text(
      'Henüz bu dönemde kaydedilmiş yolculuk yok.',
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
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
          _MinimalMapView(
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
            child: _CourierPackageCounter(
              tripState: tripState,
              onAddPackage: () =>
                  ref.read(tripServiceProvider).addDeliveredPackage(),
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

class _MinimalMapView extends StatefulWidget {
  const _MinimalMapView({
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
  final Future<List<PlaceSearchResult>> Function(String, LatLng?) searchPlaces;
  final List<SpeedCamera> cameras;
  final ValueChanged<DrivingRoute?> onRouteChanged;

  @override
  State<_MinimalMapView> createState() => _MinimalMapViewState();
}

class _MinimalMapViewState extends State<_MinimalMapView>
    with SingleTickerProviderStateMixin {
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  late final AnimationController _centerAnimationController;
  Animation<LatLng>? _centerAnimation;
  StreamSubscription<MapEvent>? _mapEventSubscription;
  Timer? _searchDebounce;
  List<PlaceSearchResult> _searchResults = const [];
  String? _searchError;
  String? _routeError;
  bool _searching = false;
  bool _routing = false;
  int _searchRequestId = 0;
  int _routeRequestId = 0;
  bool _mapReady = false;
  bool _followingLocation = true;
  bool _loggedTileError = false;
  bool _routeLocationNeedsSettings = false;
  bool _routeNeedsApplicationSettings = false;
  double? _routeFuelPrice;
  bool _loadingRouteFuelPrice = false;
  String? _routeFuelPriceSourceLabel;
  LatLng? _lastRouteDestination;
  String? _lastRouteDestinationName;
  late List<RouteRadarMatch> _routeRadarMatches;

  @override
  void initState() {
    super.initState();
    _routeRadarMatches = _getRouteRadarMatches(widget.plannedRoute);
    if (widget.plannedRoute != null) {
      _searchController.text = widget.plannedRoute!.destinationName;
    }
    _centerAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
    )..addListener(_updateAnimatedCenter);
    unawaited(_centerOnInitialPosition());
    unawaited(_loadRouteFuelPrice());
  }

  @override
  void didUpdateWidget(covariant _MinimalMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vehicle?.fuelType != widget.vehicle?.fuelType) {
      unawaited(_loadRouteFuelPrice());
    } else if (widget.tripState.fuelPricePerLiter > 0 &&
        widget.tripState.fuelPricePerLiter !=
            oldWidget.tripState.fuelPricePerLiter) {
      setState(() {
        _routeFuelPrice = widget.tripState.fuelPricePerLiter;
        _routeFuelPriceSourceLabel = 'Sürüş fiyatı';
      });
    }
    if (!identical(oldWidget.plannedRoute, widget.plannedRoute)) {
      _routeRadarMatches = _getRouteRadarMatches(widget.plannedRoute);
    }

    if (!_mapReady || !_followingLocation) return;
    final latitude = widget.tripState.latitude;
    final longitude = widget.tripState.longitude;
    if (latitude == null || longitude == null) return;
    if (latitude == oldWidget.tripState.latitude &&
        longitude == oldWidget.tripState.longitude) {
      return;
    }

    _animateTo(LatLng(latitude, longitude));
  }

  Future<void> _loadRouteFuelPrice({bool forceRefresh = false}) async {
    final fuelType = widget.vehicle?.fuelType ?? 'Dizel';
    setState(() => _loadingRouteFuelPrice = true);
    try {
      final quote = await widget.fuelPriceService.getPriceQuote(
        fuelType: fuelType,
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      final price =
          quote.price ??
          (widget.tripState.fuelPricePerLiter > 0
              ? widget.tripState.fuelPricePerLiter
              : fallbackFuelPriceFor(fuelType));
      setState(() {
        _routeFuelPrice = price;
        _routeFuelPriceSourceLabel = quote.price == null
            ? 'Yaklaşık'
            : switch (quote.source) {
                FuelPriceSource.manual => 'Manuel fiyat',
                FuelPriceSource.opet => 'OPET',
                FuelPriceSource.cached => 'Kayıtlı fiyat',
                FuelPriceSource.unavailable => 'Yaklaşık',
              };
        _loadingRouteFuelPrice = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _routeFuelPrice = widget.tripState.fuelPricePerLiter > 0
            ? widget.tripState.fuelPricePerLiter
            : fallbackFuelPriceFor(fuelType);
        _routeFuelPriceSourceLabel = 'Yaklaşık';
        _loadingRouteFuelPrice = false;
      });
      debugPrint('Could not load route fuel price: $error');
    }
  }

  Future<void> _editRouteFuelPrice() async {
    final controller = TextEditingController(
      text:
          (_routeFuelPrice ??
                  fallbackFuelPriceFor(widget.vehicle?.fuelType ?? 'Dizel'))
              .toStringAsFixed(2),
    );
    final fuelType = widget.vehicle?.fuelType ?? 'Dizel';
    final price = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$fuelType litre fiyatı'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: '₺ / litre',
            suffixText: '₺/L',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await _loadRouteFuelPrice(forceRefresh: true);
            },
            child: const Text('OPET’ten güncelle'),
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
                  const SnackBar(
                    content: Text(
                      '0 ile 500 arasında geçerli litre fiyatı girin.',
                    ),
                  ),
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
      await widget.fuelPriceService.setManualPrice(price, fuelType: fuelType);
      if (!mounted) return;
      setState(() {
        _routeFuelPrice = price;
        _routeFuelPriceSourceLabel = 'Manuel fiyat';
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Yakıt fiyatı kaydedilemedi: $error')),
      );
    }
  }

  Future<void> _centerOnInitialPosition() async {
    try {
      final origin = await resolveRouteOrigin(
        currentLocation: _tripLocation(widget.tripState),
      );
      if (!mounted) return;
      if (_mapReady) {
        _animateTo(origin, immediate: true);
      } else {
        _pendingInitialCenter = origin;
      }
    } on RouteLocationException catch (error) {
      debugPrint('Could not center map on current location: $error');
      if (mounted) {
        setState(() {
          _routeError = error.message;
          _routeLocationNeedsSettings = error.canOpenSettings;
          _routeNeedsApplicationSettings = error.openApplicationSettings;
        });
      }
    } catch (error) {
      debugPrint('Could not resolve initial map location: $error');
    }
  }

  LatLng? _pendingInitialCenter;

  LatLng? _tripLocation(TripState state) {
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
    return LatLng(latitude, longitude);
  }

  List<RouteRadarMatch> _getRouteRadarMatches(DrivingRoute? route) {
    if (route == null) return const [];
    return RadarService().getCamerasNearRoute(route.points);
  }

  void _schedulePlaceSearch(String query) {
    _searchDebounce?.cancel();
    _searchRequestId++;
    _searchError = null;
    if (query.trim().length < 3) {
      setState(() {
        _searchResults = const [];
        _searching = false;
      });
      return;
    }

    _searchDebounce = Timer(const Duration(milliseconds: 380), () {
      _searchPlaces(query);
    });
  }

  Future<void> _searchPlaces(String query) async {
    final requestId = ++_searchRequestId;
    setState(() {
      _searching = true;
      _searchError = null;
    });

    try {
      final latitude = widget.tripState.latitude;
      final longitude = widget.tripState.longitude;
      final location = latitude != null && longitude != null
          ? LatLng(latitude, longitude)
          : null;
      final results = await widget.searchPlaces(query, location);
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _searchResults = results;
        _searching = false;
        if (results.isEmpty) _searchError = 'Sonuç bulunamadı.';
      });
    } catch (error) {
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _searchResults = const [];
        _searching = false;
        _searchError = 'Yer aranamadı: $error';
      });
    }
  }

  Future<void> _createRoute(LatLng destination, String destinationName) async {
    _searchDebounce?.cancel();
    _searchRequestId++;
    final requestId = ++_routeRequestId;
    _lastRouteDestination = destination;
    _lastRouteDestinationName = destinationName;

    setState(() {
      _routing = true;
      _routeError = null;
      _routeLocationNeedsSettings = false;
      _routeNeedsApplicationSettings = false;
      _searchResults = const [];
    });
    FocusScope.of(context).unfocus();

    try {
      final origin = await resolveRouteOrigin(
        currentLocation: _tripLocation(widget.tripState),
      );
      if (!mounted || requestId != _routeRequestId) return;
      final route = await widget.routeService.getDrivingRoute(
        origin: origin,
        destination: destination,
        destinationName: destinationName,
      );
      if (!mounted || requestId != _routeRequestId) return;
      widget.onRouteChanged(route);
      setState(() {
        _routing = false;
        _followingLocation = false;
        _searchController.text = destinationName;
      });
      _mapController.fitCamera(
        CameraFit.coordinates(
          coordinates: route.points,
          padding: const EdgeInsets.fromLTRB(40, 120, 40, 220),
          maxZoom: 17,
        ),
      );
    } catch (error) {
      if (!mounted || requestId != _routeRequestId) return;
      setState(() {
        _routing = false;
        _routeLocationNeedsSettings =
            error is RouteLocationException && error.canOpenSettings;
        _routeNeedsApplicationSettings =
            error is RouteLocationException && error.openApplicationSettings;
        _routeError = error is RouteLocationException
            ? error.message
            : 'Rota oluşturulamadı: $error';
      });
    }
  }

  Future<void> _openLocationSettingsAndRetry() async {
    try {
      if (_routeNeedsApplicationSettings) {
        await openAppSettings();
      } else {
        await Geolocator.openLocationSettings();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Ayarlar açılamadı: $error')));
    }
  }

  void _clearRoute() {
    _routeRequestId++;
    _searchRequestId++;
    _searchDebounce?.cancel();
    widget.onRouteChanged(null);
    _searchController.clear();
    setState(() {
      _searchResults = const [];
      _searchError = null;
      _routeError = null;
      _routing = false;
    });
  }

  void _updateAnimatedCenter() {
    final animation = _centerAnimation;
    if (!_mapReady || animation == null) return;
    _mapController.move(animation.value, _mapController.camera.zoom);
  }

  void _animateTo(LatLng target, {bool immediate = false}) {
    if (!_mapReady) return;
    _centerAnimationController.stop();
    final current = _mapController.camera.center;
    if (const Distance().as(LengthUnit.Meter, current, target) < 3) return;

    if (immediate) {
      _mapController.move(target, _mapController.camera.zoom);
      return;
    }

    _centerAnimation = _LatLngTween(begin: current, end: target).animate(
      CurvedAnimation(
        parent: _centerAnimationController,
        curve: Curves.easeOutCubic,
      ),
    );
    _centerAnimationController.forward(from: 0);
  }

  void _handleMapEvent(MapEvent event) {
    const userGestureSources = {
      MapEventSource.dragStart,
      MapEventSource.onDrag,
      MapEventSource.dragEnd,
      MapEventSource.multiFingerGestureStart,
      MapEventSource.onMultiFinger,
      MapEventSource.multiFingerEnd,
      MapEventSource.scrollWheel,
      MapEventSource.doubleTap,
      MapEventSource.doubleTapZoomAnimationController,
      MapEventSource.flingAnimationController,
    };
    if (mounted &&
        userGestureSources.contains(event.source) &&
        _followingLocation) {
      setState(() => _followingLocation = false);
    }
  }

  void _followCurrentLocation() {
    final latitude = widget.tripState.latitude;
    final longitude = widget.tripState.longitude;
    if (latitude == null || longitude == null) return;

    setState(() => _followingLocation = true);
    _animateTo(LatLng(latitude, longitude));
  }

  void _handleTileError(Object error) {
    if (_loggedTileError) return;
    _loggedTileError = true;
    debugPrint('Map tile unavailable; fallback tiles are enabled: $error');
  }

  @override
  Widget build(BuildContext context) {
    final lat = widget.tripState.latitude ?? 39.9334;
    final lon = widget.tripState.longitude ?? 32.8597;

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: LatLng(lat, lon),
            initialZoom: 16,
            minZoom: 3,
            maxZoom: 22,
            onLongPress: (tapPosition, point) {
              _createRoute(point, 'Seçilen konum');
            },
            onMapReady: () {
              _mapReady = true;
              _mapEventSubscription = _mapController.mapEventStream.listen(
                _handleMapEvent,
              );
              if (_pendingInitialCenter != null) {
                _animateTo(_pendingInitialCenter!, immediate: true);
                _pendingInitialCenter = null;
              } else if (widget.tripState.latitude != null &&
                  widget.tripState.longitude != null) {
                _animateTo(
                  LatLng(
                    widget.tripState.latitude!,
                    widget.tripState.longitude!,
                  ),
                  immediate: true,
                );
              }
            },
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              maxNativeZoom: 19,
              maxZoom: 22,
              keepBuffer: 3,
              panBuffer: 1,
              userAgentPackageName: 'com.fueltracker.fuel_tracker',
              tileProvider: NetworkTileProvider(
                headers: Map<String, String>.of({
                  'Accept': 'image/png,image/*;q=0.9,*/*;q=0.8',
                }),
                silenceExceptions: true,
              ),
              errorTileCallback: (tile, error, stackTrace) {
                _handleTileError(error);
              },
            ),
            if (widget.plannedRoute != null)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: widget.plannedRoute!.points,
                    color: const Color(0xFF0D47A1),
                    strokeWidth: 10,
                    strokeCap: StrokeCap.round,
                    strokeJoin: StrokeJoin.round,
                  ),
                  Polyline(
                    points: widget.plannedRoute!.points,
                    color: const Color(0xFF1687FF),
                    strokeWidth: 6,
                    strokeCap: StrokeCap.round,
                    strokeJoin: StrokeJoin.round,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                if (widget.tripState.latitude != null &&
                    widget.tripState.longitude != null)
                  Marker(
                    point: LatLng(
                      widget.tripState.latitude!,
                      widget.tripState.longitude!,
                    ),
                    width: 44,
                    height: 44,
                    child: Transform.rotate(
                      angle: widget.tripState.headingDegrees * math.pi / 180,
                      child: const Icon(
                        Icons.navigation,
                        color: Color(0xFF1687FF),
                        size: 38,
                        shadows: [
                          Shadow(color: Colors.white, blurRadius: 4),
                          Shadow(color: Colors.black54, blurRadius: 8),
                        ],
                      ),
                    ),
                  ),
                for (final camera in widget.cameras)
                  Marker(
                    point: camera.location,
                    width: 64,
                    height: 56,
                    child: _RadarMapMarker(
                      camera: camera,
                      highlighted: _routeRadarMatches.any(
                        (match) => match.camera.name == camera.name,
                      ),
                    ),
                  ),
              ],
            ),
            RichAttributionWidget(
              attributions: [
                TextSourceAttribution('© OpenStreetMap contributors'),
                TextSourceAttribution('© CARTO'),
              ],
            ),
          ],
        ),
        Positioned(
          top: 72,
          left: 16,
          right: 16,
          child: _buildSearchBox(context),
        ),
        if (_searchResults.isNotEmpty ||
            _searchError != null ||
            _routeError != null)
          Positioned(
            top: 132,
            left: 16,
            right: 16,
            child: _buildSearchResults(context),
          ),
        if (widget.plannedRoute != null)
          Positioned(
            left: 16,
            right: 76,
            bottom: 92,
            child: _buildRouteSummary(context, widget.plannedRoute!),
          ),
        Positioned(
          right: 16,
          bottom: widget.plannedRoute == null ? 96 : 190,
          child: Column(
            children: [
              _MapControlButton(
                tooltip: _followingLocation
                    ? 'Konum takibi açık'
                    : 'Konumuma dön',
                icon: _followingLocation
                    ? Icons.my_location
                    : Icons.location_searching,
                onPressed: _followCurrentLocation,
              ),
            ],
          ),
        ),
        if (_routing)
          const Positioned.fill(
            child: IgnorePointer(
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
      ],
    );
  }

  Widget _buildSearchBox(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      elevation: 5,
      borderRadius: BorderRadius.circular(14),
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        onChanged: _schedulePlaceSearch,
        onSubmitted: _searchPlaces,
        decoration: InputDecoration(
          hintText: 'Nereye gitmek istiyorsun?',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searching
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : IconButton(
                  tooltip: 'Rotayı temizle',
                  onPressed: _clearRoute,
                  icon: const Icon(Icons.close),
                ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: theme.colorScheme.surface,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
        ),
      ),
    );
  }

  Widget _buildSearchResults(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      elevation: 6,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: _searchResults.isNotEmpty
          ? ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _searchResults.length,
                separatorBuilder: (context, index) =>
                    const Divider(height: 1, indent: 56),
                itemBuilder: (context, index) {
                  final result = _searchResults[index];
                  return ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: Text(
                      result.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      result.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: result.distanceMeters == null
                        ? null
                        : Text(
                            _formatPlaceDistance(result.distanceMeters!),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                    onTap: () => _createRoute(result.location, result.name),
                  );
                },
              ),
            )
          : Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _searchError ?? _routeError ?? '',
                    style: TextStyle(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (_routeError != null) ...[
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _routeLocationNeedsSettings
                          ? _openLocationSettingsAndRetry
                          : _lastRouteDestination == null
                          ? null
                          : () => _createRoute(
                              _lastRouteDestination!,
                              _lastRouteDestinationName ?? 'Hedef',
                            ),
                      icon: Icon(
                        _routeLocationNeedsSettings
                            ? Icons.settings_outlined
                            : Icons.my_location,
                      ),
                      label: Text(
                        _routeLocationNeedsSettings
                            ? 'Konum ayarlarını aç'
                            : 'Yeniden dene',
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  String _formatPlaceDistance(double meters) {
    if (!meters.isFinite || meters < 0) return '';
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  Widget _buildRouteSummary(BuildContext context, DrivingRoute route) {
    final theme = Theme.of(context);
    final vehicle = widget.vehicle;
    final cityConsumption = vehicle == null
        ? null
        : vehicle.cityConsumption > 0
        ? vehicle.cityConsumption
        : vehicle.baseFuelConsumption;
    final highwayConsumption = vehicle == null
        ? null
        : vehicle.highwayConsumption > 0
        ? vehicle.highwayConsumption
        : vehicle.baseFuelConsumption;
    final fuelPrice =
        _routeFuelPrice ??
        (widget.tripState.fuelPricePerLiter > 0
            ? widget.tripState.fuelPricePerLiter
            : fallbackFuelPriceFor(vehicle?.fuelType ?? 'Dizel'));
    final estimate = estimateRouteFuel(
      route: route,
      vehicle: vehicle,
      fuelPricePerLiter: fuelPrice,
    );
    final durationMinutes = route.durationMinutes.round();
    final durationLabel = durationMinutes >= 60
        ? '${durationMinutes ~/ 60} sa ${durationMinutes % 60} dk'
        : '$durationMinutes dk';

    return Material(
      color: theme.colorScheme.surface,
      elevation: 6,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.route, color: Color(0xFF1687FF)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    route.destinationName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Rotayı temizle',
                  visualDensity: VisualDensity.compact,
                  onPressed: _clearRoute,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Text(
              '${route.distanceKm.toStringAsFixed(1)} km  ·  $durationLabel',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              cityConsumption == null || highwayConsumption == null
                  ? 'Tüketim için araç seçin'
                  : 'Tüketim: Şehir içi ${cityConsumption.toStringAsFixed(1)} / '
                        'dışı ${highwayConsumption.toStringAsFixed(1)} L/100 km',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    estimate == null
                        ? 'Yakıt tahmini için araç bilgisi gerekli'
                        : 'Tahmini yakıt (${estimate.usesHighwayConsumption ? 'şehir dışı' : 'şehir içi'} '
                              '${estimate.consumptionLPer100Km.toStringAsFixed(1)} L/100 km): '
                              '₺${estimate.fuelCostTry.toStringAsFixed(2)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: estimate == null
                          ? theme.colorScheme.error
                          : const Color(0xFF1687FF),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Litre fiyatını düzenle veya OPET’ten güncelle',
                  visualDensity: VisualDensity.compact,
                  onPressed: _loadingRouteFuelPrice
                      ? null
                      : _editRouteFuelPrice,
                  icon: _loadingRouteFuelPrice
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.edit_outlined, size: 18),
                ),
              ],
            ),
            Text(
              'Litre: ₺${fuelPrice.toStringAsFixed(2)} · '
              '${_routeFuelPriceSourceLabel ?? 'Yaklaşık'} · ${vehicle?.fuelType ?? 'Dizel'}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _routeRequestId++;
    _searchRequestId++;
    _searchDebounce?.cancel();
    _searchController.dispose();
    _mapEventSubscription?.cancel();
    _centerAnimationController.dispose();
    _mapController.dispose();
    super.dispose();
  }
}

class _LatLngTween extends Tween<LatLng> {
  _LatLngTween({required super.begin, required super.end});

  @override
  LatLng lerp(double t) => LatLng(
    begin!.latitude + (end!.latitude - begin!.latitude) * t,
    begin!.longitude + (end!.longitude - begin!.longitude) * t,
  );
}

class _MapControlButton extends StatelessWidget {
  const _MapControlButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface.withAlpha(235),
      shape: const CircleBorder(),
      elevation: 4,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon),
        color: Theme.of(context).colorScheme.onSurface,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      ),
    );
  }
}

class _RadarMapMarker extends StatelessWidget {
  const _RadarMapMarker({required this.camera, required this.highlighted});

  final SpeedCamera camera;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final color = highlighted ? Colors.deepOrange : Colors.red.shade700;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white, width: 1.5),
            boxShadow: const [
              BoxShadow(
                color: Colors.black45,
                blurRadius: 4,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            '${camera.maxSpeedKmh}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        Icon(
          Icons.speed,
          size: 25,
          color: color,
          shadows: const [Shadow(color: Colors.white, blurRadius: 3)],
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
          _CourierPackageCounter(
            tripState: tripState,
            onAddPackage: () =>
                ref.read(tripServiceProvider).addDeliveredPackage(),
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
