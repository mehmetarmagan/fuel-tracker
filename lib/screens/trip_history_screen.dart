import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../services/database_service.dart';
import 'vehicle_settings_screen.dart';

enum _HistoryPeriod { today, week, month, all }

class TripHistoryScreen extends StatefulWidget {
  const TripHistoryScreen({super.key});

  @override
  State<TripHistoryScreen> createState() => _TripHistoryScreenState();
}

class _TripHistoryScreenState extends State<TripHistoryScreen> {
  late Future<List<Map<String, dynamic>>> _tripsFuture;
  _HistoryPeriod _period = _HistoryPeriod.month;
  String? _vehicleFilter;
  List<Map<String, dynamic>> _filteredTripsForExport = const [];
  final _minimumDistanceController = TextEditingController();
  final _minimumCostController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tripsFuture = DatabaseService.instance.getTrips();
  }

  Future<void> _loadTrips() async {
    final request = DatabaseService.instance.getTrips();
    setState(() => _tripsFuture = request);
    await request;
  }

  String _formatDate(String isoString) {
    final date = DateTime.tryParse(isoString)?.toLocal();
    if (date == null) return isoString;
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final year = date.year;
    final hour = date.hour.toString().padLeft(2, '0');
    final min = date.minute.toString().padLeft(2, '0');
    return '$day.$month.$year · $hour:$min';
  }

  String _formatDuration(String startStr, String endStr) {
    final start = DateTime.tryParse(startStr);
    final end = DateTime.tryParse(endStr);
    if (start == null || end == null) return '-';
    final diff = end.difference(start);
    final hours = diff.inHours;
    final minutes = diff.inMinutes.remainder(60);
    return hours > 0 ? '${hours}s ${minutes}dk' : '${diff.inMinutes} dk';
  }

  double _number(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : 0;

  String _csvCell(Object? value) {
    final text = value?.toString() ?? '';
    return '"${text.replaceAll('"', '""')}"';
  }

  Future<void> _exportTrips(List<Map<String, dynamic>> trips) async {
    if (trips.isEmpty) {
      _showMessage('Dışa aktarılacak sürüş kaydı yok.');
      return;
    }
    final columns = [
      'Başlangıç',
      'Bitiş',
      'Araç',
      'Mesafe (km)',
      'Süre (sn)',
      'Ortalama hız (km/sa)',
      'Maksimum hız (km/sa)',
      'Yakıt (L)',
      'Maliyet (TRY)',
      'Şehir içi süre (sn)',
      'Uzun yol süre (sn)',
      'Paket sayısı',
    ];
    final rows = trips.map((trip) {
      final start = trip['startTime'] as String? ?? '';
      final end = trip['endTime'] as String? ?? '';
      final startDate = DateTime.tryParse(start);
      final endDate = DateTime.tryParse(end);
      final duration = startDate != null && endDate != null
          ? endDate.difference(startDate).inSeconds
          : '';
      return [
        start,
        end,
        trip['vehicleName'],
        trip['distanceKm'],
        duration,
        trip['avgSpeedKmh'],
        trip['maxSpeedKmh'],
        trip['fuelConsumedLiters'],
        trip['totalCostTry'],
        trip['cityModeSeconds'],
        trip['highwayModeSeconds'],
        trip['deliveredPackages'],
      ].map(_csvCell).join(',');
    });
    final csv =
        '\uFEFF${columns.map(_csvCell).join(',')}\r\n'
        '${rows.join('\r\n')}';
    try {
      final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}fueltracker_trips.csv',
      );
      await file.writeAsString(csv, encoding: utf8);
      await SharePlus.instance.share(
        ShareParams(
          title: 'FuelTracker sürüş geçmişi',
          text: 'Sürüş geçmişi CSV dışa aktarımı',
          files: [XFile(file.path, mimeType: 'text/csv')],
        ),
      );
    } catch (error) {
      if (mounted) _showMessage('CSV dışa aktarılamadı: $error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  List<Map<String, dynamic>> _filterTrips(List<Map<String, dynamic>> trips) {
    final now = DateTime.now();
    return trips.where((trip) {
      final rawDate = trip['startTime'] as String?;
      final date = rawDate == null ? null : DateTime.tryParse(rawDate);
      if (date == null) return false;
      final local = date.toLocal();
      final matchesPeriod = switch (_period) {
        _HistoryPeriod.today =>
          local.year == now.year &&
              local.month == now.month &&
              local.day == now.day,
        _HistoryPeriod.week =>
          !local.isBefore(
                DateTime(
                  now.year,
                  now.month,
                  now.day,
                ).subtract(Duration(days: now.weekday - 1)),
              ) &&
              !local.isAfter(now),
        _HistoryPeriod.month =>
          local.year == now.year && local.month == now.month,
        _HistoryPeriod.all => true,
      };
      final parsedMinimumDistance =
          double.tryParse(
            _minimumDistanceController.text.trim().replaceAll(',', '.'),
          ) ??
          0;
      final parsedMinimumCost =
          double.tryParse(
            _minimumCostController.text.trim().replaceAll(',', '.'),
          ) ??
          0;
      final minimumDistance = parsedMinimumDistance.isFinite
          ? parsedMinimumDistance.clamp(0, double.infinity)
          : 0.0;
      final minimumCost = parsedMinimumCost.isFinite
          ? parsedMinimumCost.clamp(0, double.infinity)
          : 0.0;
      return matchesPeriod &&
          (_vehicleFilter == null || trip['vehicleName'] == _vehicleFilter) &&
          _number(trip['distanceKm']) >= minimumDistance &&
          _number(trip['totalCostTry']) >= minimumCost;
    }).toList();
  }

  void _showTripDetails(BuildContext context, Map<String, dynamic> trip) {
    final theme = Theme.of(context);
    final citySeconds = _number(trip['cityModeSeconds']);
    final highwaySeconds = _number(trip['highwayModeSeconds']);
    final modeTotal = citySeconds + highwaySeconds;
    final cityShare = modeTotal > 0 ? citySeconds / modeTotal * 100 : null;
    final highwayShare = modeTotal > 0
        ? highwaySeconds / modeTotal * 100
        : null;
    final startTime = trip['startTime'] as String? ?? '';
    final endTime = trip['endTime'] as String? ?? '';
    final totalCost = _number(trip['totalCostTry']);
    final packages = (trip['deliveredPackages'] as num?)?.toInt() ?? 0;
    final courierMode = (trip['courierMode'] as num?)?.toInt() == 1;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Sürüş detayı',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                trip['vehicleName'] as String? ?? 'Araç bilgisi yok',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _DetailMetric(
                    label: 'MESAFE',
                    value:
                        '${_number(trip['distanceKm']).toStringAsFixed(2)} km',
                  ),
                  _DetailMetric(
                    label: 'SÜRE',
                    value: _formatDuration(startTime, endTime),
                  ),
                  _DetailMetric(
                    label: 'ORT. HIZ',
                    value:
                        '${_number(trip['avgSpeedKmh']).toStringAsFixed(1)} km/h',
                  ),
                  _DetailMetric(
                    label: 'MAKS. HIZ',
                    value:
                        '${_number(trip['maxSpeedKmh']).toStringAsFixed(1)} km/h',
                  ),
                  _DetailMetric(
                    label: 'YAKIT',
                    value:
                        '${_number(trip['fuelConsumedLiters']).toStringAsFixed(2)} L',
                  ),
                  _DetailMetric(
                    label: 'TOPLAM MALİYET',
                    value: '₺${totalCost.toStringAsFixed(2)}',
                  ),
                  _DetailMetric(
                    label: 'ŞEHİR İÇİ / DIŞI',
                    value: cityShare == null
                        ? 'Veri yok'
                        : '${cityShare.toStringAsFixed(0)}% / ${highwayShare!.toStringAsFixed(0)}%',
                  ),
                  if (courierMode)
                    _DetailMetric(
                      label: 'PAKET / ₺-PAKET',
                      value:
                          '$packages / ${packages > 0 ? (totalCost / packages).toStringAsFixed(2) : "-"} ₺',
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '${_formatDate(startTime)}  →  ${_formatDate(endTime)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _minimumDistanceController.dispose();
    _minimumCostController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Yolculuklar',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Filtrelenen kayıtları CSV olarak dışa aktar',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: () => _exportTrips(_filteredTripsForExport),
          ),
          IconButton(
            tooltip: 'Yenile',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _loadTrips(),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _tripsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(color: Color(0xFF6F9B72)),
            );
          }
          if (snapshot.hasError) {
            return Center(
              child: Text('Yolculuklar yüklenemedi: ${snapshot.error}'),
            );
          }
          final allTrips = snapshot.data ?? const <Map<String, dynamic>>[];
          final vehicleNames =
              allTrips
                  .map((trip) => trip['vehicleName'] as String?)
                  .whereType<String>()
                  .toSet()
                  .toList()
                ..sort();
          if (_vehicleFilter != null &&
              !vehicleNames.contains(_vehicleFilter)) {
            _vehicleFilter = null;
          }
          final trips = _filterTrips(allTrips);
          _filteredTripsForExport = trips;
          final totalCost = trips.fold<double>(
            0,
            (sum, trip) => sum + _number(trip['totalCostTry']),
          );
          final totalDistance = trips.fold<double>(
            0,
            (sum, trip) => sum + _number(trip['distanceKm']),
          );
          final totalFuel = trips.fold<double>(
            0,
            (sum, trip) => sum + _number(trip['fuelConsumedLiters']),
          );
          final averageSpeed = trips.isEmpty
              ? 0.0
              : trips.fold<double>(
                      0,
                      (sum, trip) => sum + _number(trip['avgSpeedKmh']),
                    ) /
                    trips.length;
          final costPerKm = totalDistance > 0 ? totalCost / totalDistance : 0.0;

          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
            children: [
              Container(
                padding: const EdgeInsets.all(21),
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
                        letterSpacing: 1.4,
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
                        _HeroDetail(
                          icon: Icons.route_outlined,
                          value: '${totalDistance.toStringAsFixed(1)} km',
                        ),
                        const SizedBox(width: 20),
                        _HeroDetail(
                          icon: Icons.local_gas_station_outlined,
                          value: '${totalFuel.toStringAsFixed(1)} L',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _loadTrips(),
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: const Text('Yenile'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const VehicleSettingsScreen(),
                        ),
                      ),
                      icon: const Icon(Icons.directions_car_outlined, size: 18),
                      label: const Text('Araçlar'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SegmentedButton<_HistoryPeriod>(
                segments: const [
                  ButtonSegment(
                    value: _HistoryPeriod.today,
                    label: Text('Bugün'),
                  ),
                  ButtonSegment(
                    value: _HistoryPeriod.week,
                    label: Text('Hafta'),
                  ),
                  ButtonSegment(value: _HistoryPeriod.month, label: Text('Ay')),
                  ButtonSegment(value: _HistoryPeriod.all, label: Text('Tümü')),
                ],
                selected: {_period},
                showSelectedIcon: false,
                onSelectionChanged: (value) =>
                    setState(() => _period = value.first),
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: const Color(0xFF263725),
                  selectedForegroundColor: const Color(0xFF6F9B72),
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String?>(
                initialValue: _vehicleFilter,
                decoration: const InputDecoration(
                  labelText: 'Araç filtresi',
                  prefixIcon: Icon(Icons.directions_car_outlined),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Tüm araçlar'),
                  ),
                  ...vehicleNames.map(
                    (name) => DropdownMenuItem<String?>(
                      value: name,
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _vehicleFilter = value),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _minimumDistanceController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Min. km',
                        prefixIcon: Icon(Icons.route_outlined),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _minimumCostController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Min. ₺',
                        prefixIcon: Icon(Icons.payments_outlined),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _HistoryMetric(
                      label: '₺ / KM',
                      value: '₺${costPerKm.toStringAsFixed(2)}',
                      icon: Icons.price_check_outlined,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _HistoryMetric(
                      label: 'ORTALAMA HIZ',
                      value: '${averageSpeed.toStringAsFixed(0)} km/h',
                      icon: Icons.speed_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _HistoryMetric(
                      label: 'SÜRÜŞ SAYISI',
                      value: '${trips.length}',
                      icon: Icons.directions_car_outlined,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _HistoryMetric(
                      label: 'YAKIT',
                      value: '${totalFuel.toStringAsFixed(1)} L',
                      icon: Icons.local_gas_station_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Text(
                'İşlem kayıtları',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              if (trips.isEmpty)
                const _NoTripsCard()
              else
                ...trips.map((trip) {
                  final distance = _number(trip['distanceKm'])
                      .toStringAsFixed(1);
                  final cost = _number(trip['totalCostTry']).toStringAsFixed(2);
                  final fuel = _number(trip['fuelConsumedLiters'])
                      .toStringAsFixed(2);
                  final averageSpeed = _number(trip['avgSpeedKmh'])
                      .toStringAsFixed(0);
                  final startTime = trip['startTime'] as String? ?? '';
                  final endTime = trip['endTime'] as String? ?? '';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Material(
                      color: const Color(0xFF121915),
                      borderRadius: BorderRadius.circular(17),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(17),
                        onTap: () => _showTripDetails(context, trip),
                        child: Container(
                          padding: const EdgeInsets.all(15),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(17),
                            border: Border.all(color: const Color(0xFF2A382E)),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF6F9B72)
                                          .withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.directions_car_outlined,
                                      color: Color(0xFF6F9B72),
                                      size: 19,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      _formatDate(startTime),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  Text(
                                    '₺$cost',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: const Color(0xFF6F9B72),
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Divider(height: 1),
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: _RecordValue(
                                      icon: Icons.route_outlined,
                                      value: '$distance km',
                                    ),
                                  ),
                                  Expanded(
                                    child: _RecordValue(
                                      icon: Icons.local_gas_station_outlined,
                                      value: '$fuel L',
                                    ),
                                  ),
                                  Expanded(
                                    child: _RecordValue(
                                      icon: Icons.timer_outlined,
                                      value: _formatDuration(
                                        startTime,
                                        endTime,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: _RecordValue(
                                      icon: Icons.speed_outlined,
                                      value: '$averageSpeed km/h',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
            ],
          );
        },
      ),
    );
  }
}

class _HeroDetail extends StatelessWidget {
  const _HeroDetail({required this.icon, required this.value});

  final IconData icon;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 16, color: const Color(0xFFA8B5AA)),
      const SizedBox(width: 6),
      Text(
        value,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: const Color(0xFFDCE4DD),
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

class _DetailMetric extends StatelessWidget {
  const _DetailMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 140),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xFF121915),
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: const Color(0xFF2A382E)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
      ],
    ),
  );
}

class _HistoryMetric extends StatelessWidget {
  const _HistoryMetric({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    height: 96,
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: const Color(0xFF121915),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFF2A382E)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: const Color(0xFF6F9B72)),
        const Spacer(),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 9,
          ),
        ),
      ],
    ),
  );
}

class _RecordValue extends StatelessWidget {
  const _RecordValue({required this.icon, required this.value});

  final IconData icon;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 14, color: const Color(0xFF9AA79D)),
      const SizedBox(width: 4),
      Flexible(
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: const Color(0xFFDDE4DE),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    ],
  );
}

class _NoTripsCard extends StatelessWidget {
  const _NoTripsCard();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: const Color(0xFF121915),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFF2A382E)),
    ),
    child: Text(
      'Seçilen dönemde kayıtlı yolculuk yok.',
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}
