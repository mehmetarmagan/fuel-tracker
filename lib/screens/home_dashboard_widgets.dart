import 'package:flutter/material.dart';

import '../models/trip_state.dart';
import '../models/vehicle_model.dart';

class HomeDashboard extends StatelessWidget {
  const HomeDashboard({
    super.key,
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

class FuelSummaryTab extends StatefulWidget {
  const FuelSummaryTab({
    super.key,
    required this.tripsFuture,
    required this.onOpenHistory,
    required this.onReset,
  });

  final Future<List<Map<String, dynamic>>> tripsFuture;
  final VoidCallback onOpenHistory;
  final Future<void> Function(SummaryPeriod period) onReset;

  @override
  State<FuelSummaryTab> createState() => _FuelSummaryTabState();
}

class _FuelSummaryTabState extends State<FuelSummaryTab> {
  SummaryPeriod _period = SummaryPeriod.month;

  Future<void> _confirmReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Özet verilerini sıfırla?'),
        content: Text(
          _period == SummaryPeriod.month
              ? 'Bu ayın sürüş kayıtları ve bu kapsamdaki özet metrikleri silinecek. Bu işlem geri alınamaz.'
              : _period == SummaryPeriod.week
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
              SummaryPeriod.today =>
                localDate.year == now.year &&
                    localDate.month == now.month &&
                    localDate.day == now.day,
              SummaryPeriod.week =>
                !localDate.isBefore(
                      DateTime(
                        now.year,
                        now.month,
                        now.day,
                      ).subtract(Duration(days: now.weekday - 1)),
                    ) &&
                    !localDate.isAfter(now),
              SummaryPeriod.month =>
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
              SegmentedButton<SummaryPeriod>(
                segments: const [
                  ButtonSegment(
                    value: SummaryPeriod.today,
                    label: Text('Bugün'),
                  ),
                  ButtonSegment(
                    value: SummaryPeriod.week,
                    label: Text('Hafta'),
                  ),
                  ButtonSegment(value: SummaryPeriod.month, label: Text('Ay')),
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

enum SummaryPeriod { today, week, month }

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
