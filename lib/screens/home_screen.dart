


import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../models/trip_state.dart';
import '../providers/radar_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/vehicle_provider.dart';
import '../services/radar_service.dart';
import 'trip_history_screen.dart';
import 'settings_screen.dart';
import 'vehicle_settings_screen.dart';

/// Harita/Telemetri görünüm geçişini tutan UI provider.
final mapToggleProvider = StateProvider.autoDispose<bool>((ref) => false);

/// Minimalist Ana Ekran.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedVehicle = ref.watch(selectedVehicleProvider);
    final tripAsync = ref.watch(tripStateProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final showMap = ref.watch(mapToggleProvider);
    final hudEnabled = ref.watch(hudModeProvider);

    final tripState = tripAsync.valueOrNull ?? TripState.initial();
    final isTripping = tripState.isActive;

    Widget scaffold = Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: selectedVehicle != null
            ? Row(
                children: [
                  Flexible(
                    child: Text(
                      selectedVehicle.name,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _FuelTypeBadge(fuelType: selectedVehicle.fuelType),
                ],
              )
            : Text(
                'FuelTracker',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
        centerTitle: false,
        actions: [
          // HUD Modu Butonu
          IconButton(
            icon: Icon(
              hudEnabled ? Icons.flip : Icons.flip_outlined,
              color: hudEnabled ? Colors.amber : colorScheme.onSurface,
            ),
            tooltip: 'HUD Modu',
            iconSize: 26,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              ref.read(hudModeProvider.notifier).state = !hudEnabled;
            },
          ),
          IconButton(
            icon: Icon(Icons.history, color: colorScheme.onSurface),
            tooltip: 'Sürüş Geçmişi',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const TripHistoryScreen()),
              );
            },
          ),
          IconButton(
            icon: Icon(Icons.settings, color: colorScheme.onSurface),
            tooltip: 'Ayarlar',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const SettingsScreen()),
              );
            },
          ),
          if (isTripping)
            IconButton(
              icon: Icon(
                showMap ? Icons.speed : Icons.map_outlined,
                color: colorScheme.onSurface,
              ),
              tooltip: showMap ? 'Telemetri' : 'Harita',
              iconSize: 28,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () {
                ref.read(mapToggleProvider.notifier).state = !showMap;
              },
            ),
          IconButton(
            icon: Icon(Icons.settings_outlined, color: colorScheme.onSurface),
            tooltip: 'Araç Ayarları',
            iconSize: 28,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const VehicleSettingsScreen(),
                ),
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: selectedVehicle == null
          ? _NoVehicleView(colorScheme: colorScheme)
          : isTripping
              ? _ActiveTripContainer(
                  tripState: tripState,
                  colorScheme: colorScheme,
                  ref: ref,
                  showMap: showMap,
                )
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  child: Column(
                    children: [
                      _ConnectionStatusHeader(
                        colorScheme: colorScheme,
                        isTripping: false,
                      ),
                      const SizedBox(height: 32),
                      Expanded(child: _IdleView(colorScheme: colorScheme, ref: ref)),
                    ],
                  ),
                ),
    );

    // HUD Modu: ana içeriği X ekseninde ayna çevir (windshield reflection)
    if (hudEnabled) {
      return Transform(
        alignment: Alignment.center,
        transform: Matrix4.rotationX(pi),
        child: scaffold,
      );
    }

    return scaffold;
  }
}

// =============================================================================
// Aktif Sürüş Konteyneri (Harita veya Telemetri) + Radar Overlay
// =============================================================================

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
    // Radar uyarıları mevcut GPS konumuna göre hesapla
    final radarAlerts = ref.watch(
      radarAlertsProvider((tripState.latitude, tripState.longitude)),
    );
    final nearestAlert = radarAlerts.isNotEmpty ? radarAlerts.first : null;

    return Stack(
      children: [
        if (showMap)
          _MinimalMapView(tripState: tripState)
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

        // Hız sınırı rozeti (sağ üst)
        if (tripState.currentSpeedLimit != null)
          Positioned(
            top: 16,
            right: 16,
            child: _SpeedLimitBadge(
              speedLimit: tripState.currentSpeedLimit!,
              status: tripState.speedLimitStatus,
            ),
          ),

        // Radar Uyarı Overlay (sol üst, speed limit rozetinin altında)
        if (nearestAlert != null)
          Positioned(
            top: 16,
            left: 16,
            right: tripState.currentSpeedLimit != null ? 96 : 16,
            child: _RadarWarningBanner(alert: nearestAlert),
          ),

        // Harita modunda "Sürüşü Bitir" butonu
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
        final avgSpeed = state.distanceKm > 0 ? (state.distanceKm / (state.elapsedSeconds / 3600)) : 0.0;
        final summaryText = 'Yolculuk ${(state.elapsedSeconds / 60).toStringAsFixed(1)} dk (${state.distanceKm.toStringAsFixed(1)} km) sürdü. Toplam Yakıt: ${state.totalFuelUsedLiters.toStringAsFixed(2)} L (${state.totalCostTry.toStringAsFixed(2)} ₺)';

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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _SummaryItem(label: 'MESAFE', value: '${state.distanceKm.toStringAsFixed(1)} km'),
                  _SummaryItem(label: 'SÜRE', value: '${(state.elapsedSeconds / 60).toStringAsFixed(1)} dk'),
                  _SummaryItem(label: 'ORT HIZ', value: '${avgSpeed.toStringAsFixed(1)} km/s'),
                ],
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _SummaryItem(label: 'YAKIT', value: '${state.totalFuelUsedLiters.toStringAsFixed(2)} L'),
                  _SummaryItem(label: 'TOPLAM MALİYET', value: '₺ ${state.totalCostTry.toStringAsFixed(2)}', valueColor: Colors.green),
                  _SummaryItem(label: '₺/100KM', value: '₺ ${state.costPer100Km.toStringAsFixed(2)}'),
                ],
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: summaryText));
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Sürüş özeti panoya kopyalandı')),
                    );
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text(
                    'KOPYALA / PAYLAŞ',
                    style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.0),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.onSurface,
                    foregroundColor: colorScheme.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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

// =============================================================================
// Radar Uyarı Banner'ı
// =============================================================================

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

// =============================================================================
// Özet satırı bileşeni
// =============================================================================

class _SummaryItem extends StatelessWidget {
  const _SummaryItem({required this.label, required this.value, this.valueColor});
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

// =============================================================================
// Minimalist Harita Görünümü (CartoDB Dark)
// =============================================================================

class _MinimalMapView extends StatefulWidget {
  const _MinimalMapView({required this.tripState});

  final TripState tripState;

  @override
  State<_MinimalMapView> createState() => _MinimalMapViewState();
}

class _MinimalMapViewState extends State<_MinimalMapView> {
  final MapController _mapController = MapController();

  @override
  void didUpdateWidget(covariant _MinimalMapView oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.tripState.latitude != null && widget.tripState.longitude != null) {
      final currentCenter = _mapController.camera.center;
      final newCenter = LatLng(widget.tripState.latitude!, widget.tripState.longitude!);

      if (const Distance().as(LengthUnit.Meter, currentCenter, newCenter) > 5) {
        _mapController.move(newCenter, _mapController.camera.zoom);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lat = widget.tripState.latitude ?? 41.0082;
    final lon = widget.tripState.longitude ?? 28.9784;

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: LatLng(lat, lon),
        initialZoom: 16.0,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png',
          subdomains: const ['a', 'b', 'c', 'd'],
        ),
        MarkerLayer(
          markers: [
            if (widget.tripState.latitude != null && widget.tripState.longitude != null)
              Marker(
                point: LatLng(widget.tripState.latitude!, widget.tripState.longitude!),
                width: 24,
                height: 24,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.blueAccent,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.blueAccent.withAlpha(100),
                        blurRadius: 10,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// Hız Sınırı Rozeti
// =============================================================================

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
          BoxShadow(
            color: Colors.black26,
            blurRadius: 8,
            offset: Offset(0, 4),
          ),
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

// =============================================================================
// Diğer Bileşenler
// =============================================================================

class _FuelTypeBadge extends StatelessWidget {
  const _FuelTypeBadge({required this.fuelType});
  final String fuelType;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.onSurface.withAlpha(20),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        fuelType.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
          color: Theme.of(context).colorScheme.onSurface.withAlpha(150),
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
    final statusColor =
        isTripping ? const Color(0xFF4CAF50) : colorScheme.onSurfaceVariant;
    final statusText = isTripping ? 'SÜRÜŞ AKTİF' : 'BLUETOOTH BEKLENİYOR';
    final statusIcon =
        isTripping ? Icons.bluetooth_connected : Icons.bluetooth_searching;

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

class _IdleView extends StatelessWidget {
  const _IdleView({required this.colorScheme, required this.ref});
  final ColorScheme colorScheme;
  final WidgetRef ref;
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.route_outlined,
          size: 64,
          color: colorScheme.onSurface.withAlpha(50),
        ),
        const SizedBox(height: 24),
        Text(
          'Motor Kapalı',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w300,
            color: colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 48),
        SizedBox(
          width: double.infinity,
          height: 56,
          child: FilledButton(
            onPressed: () => _startTrip(context),
            style: FilledButton.styleFrom(
              backgroundColor: colorScheme.onSurface,
              foregroundColor: colorScheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'SÜRÜŞÜ BAŞLAT (MOCK)',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _startTrip(BuildContext context) async {
    final vehicle = ref.read(selectedVehicleProvider);
    if (vehicle == null) return;
    try {
      await ref.read(tripServiceProvider).startTrip(vehicle);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Hata: $e')),
        );
      }
    }
  }
}

class _NoVehicleView extends StatelessWidget {
  const _NoVehicleView({required this.colorScheme});
  final ColorScheme colorScheme;
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.directions_car_outlined,
          size: 64,
          color: colorScheme.onSurface.withAlpha(50),
        ),
        const SizedBox(height: 24),
        Text(
          'Araç Bulunamadı',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w300,
            color: colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 48),
        SizedBox(
          width: double.infinity,
          height: 56,
          child: OutlinedButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const VehicleSettingsScreen(),
                ),
              );
            },
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: colorScheme.onSurface.withAlpha(100)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              'ARAÇ EKLE',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ],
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
        Center(child: _buildStateBadge()),
        const Spacer(),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: tripState.dashboardSpeedKmh),
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, child) {
                      return Text(
                        value.toStringAsFixed(0),
                        style: TextStyle(
                          fontSize: 112,
                          fontWeight: FontWeight.w900,
                          height: 1.0,
                          letterSpacing: -4,
                          color: tripState.isGpsLost
                              ? colorScheme.onSurface.withAlpha(100)
                              : colorScheme.onSurface,
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'km/h',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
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
                  const SizedBox(width: 4),
                  Text(
                    'GERÇEK: ${tripState.currentSpeedKmh.toStringAsFixed(1)}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.0,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              if (tripState.isGpsLost)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'GPS SİNYALİ KAYIP - TAHMİNİ HIZ',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.error,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Spacer(),

        // HARCANAN TUTAR BÜYÜK YAZI
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '₺ ${tripState.totalCostTry.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 48,
                  fontWeight: FontWeight.w900,
                  color: Colors.green,
                  letterSpacing: -1,
                ),
              ),
              Text(
                'GÜNCEL FİYAT: ₺${tripState.fuelPricePerLiter.toStringAsFixed(2)}/L',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurfaceVariant,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ),
        const Spacer(),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _TelemetryValue(
              label: 'MESAFE (KM)',
              value: tripState.distanceKm.toStringAsFixed(1),
            ),
            _TelemetryValue(
              label: 'TÜKETİM (L)',
              value: tripState.totalFuelUsedLiters.toStringAsFixed(2),
            ),
            _TelemetryValue(
              label: 'ANLIK (L/100)',
              value: tripState.instantConsumption.toStringAsFixed(1),
            ),
          ],
        ),
        const SizedBox(height: 48),
        SizedBox(
          height: 56,
          child: OutlinedButton(
            onPressed: () => _stopTripAndShowSummary(context),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: colorScheme.onSurface),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              'SÜRÜŞÜ BİTİR',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildStateBadge() {
    if (tripState.accelerationFactor <= 1.05 && tripState.currentSpeedKmh > 10) {
      return const _StatusBadge(text: 'ECO', color: Color(0xFF4CAF50));
    } else if (tripState.accelerationFactor >= 1.25) {
      return const _StatusBadge(text: 'TORK / TURBO', color: Color(0xFFFF5252));
    }
    return const SizedBox(height: 24);
  }

  Future<void> _stopTripAndShowSummary(BuildContext context) async {
    final state = await ref.read(tripServiceProvider).stopTrip();
    if (context.mounted) {
      ref.read(mapToggleProvider.notifier).state = false;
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
        final avgSpeed = state.distanceKm > 0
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
                      value: '${state.distanceKm.toStringAsFixed(1)} km'),
                  _SummaryItem(
                      label: 'SÜRE',
                      value:
                          '${(state.elapsedSeconds / 60).toStringAsFixed(1)} dk'),
                  _SummaryItem(
                      label: 'ORT HIZ',
                      value: '${avgSpeed.toStringAsFixed(1)} km/s'),
                ],
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _SummaryItem(
                      label: 'YAKIT',
                      value:
                          '${state.totalFuelUsedLiters.toStringAsFixed(2)} L'),
                  _SummaryItem(
                      label: 'TOPLAM MALİYET',
                      value: '₺ ${state.totalCostTry.toStringAsFixed(2)}',
                      valueColor: Colors.green),
                  _SummaryItem(
                      label: '₺/100KM',
                      value: '₺ ${state.costPer100Km.toStringAsFixed(2)}'),
                ],
              ),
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
                          content: Text('Sürüş özeti panoya kopyalandı')),
                    );
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text(
                    'KOPYALA / PAYLAŞ',
                    style:
                        TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.0),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.onSurface,
                    foregroundColor: cs.surface,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
