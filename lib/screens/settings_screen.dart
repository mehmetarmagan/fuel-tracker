import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/vehicle_model.dart';
import '../providers/radar_provider.dart';
import '../providers/trip_provider.dart';
import '../providers/vehicle_provider.dart';
import '../services/app_permission_service.dart';
import '../services/fuel_price_service.dart';
import '../services/future_feature_services.dart';
import '../services/trip_overlay_service.dart';
import 'legal_information_screen.dart';
import 'vehicle_settings_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _priceController = TextEditingController();
  String _provinceCode = '06';
  FuelPriceQuote? _quote;
  bool _isLoadingPrice = true;
  bool _isRefreshingPrice = false;
  String? _priceError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadInitialSettings());
  }

  Future<void> _loadInitialSettings() async {
    try {
      final provinceCode = await ref
          .read(fuelPriceServiceProvider)
          .getSelectedProvinceCode();
      if (!mounted) return;
      setState(() => _provinceCode = provinceCode);
      await _loadPrice();
    } catch (error) {
      _setPriceError('Ayarlar yüklenemedi: $error');
    }
  }

  Future<void> _loadPrice({bool forceRefresh = false}) async {
    if (!mounted) return;
    setState(() {
      _isLoadingPrice = true;
      _priceError = null;
    });
    final selectedFuel = ref.read(selectedVehicleProvider)?.fuelType ?? 'Dizel';
    try {
      final quote = await ref
          .read(fuelPriceServiceProvider)
          .getPriceQuote(
            fuelType: selectedFuel,
            provinceCode: _provinceCode,
            forceRefresh: forceRefresh,
          );
      final manualPrice = await ref
          .read(fuelPriceServiceProvider)
          .getManualPrice(fuelType: selectedFuel, provinceCode: _provinceCode);
      if (!mounted) return;
      setState(() {
        _quote = quote;
        _priceController.text =
            (manualPrice ?? quote.price)?.toStringAsFixed(2) ?? '';
        _isLoadingPrice = false;
        if (forceRefresh && quote.source != FuelPriceSource.opet) {
          _priceError = 'OPET fiyatı alınamadı; kayıtlı fiyat korunuyor veya manuel fiyat girin.';
        }
      });
    } catch (error) {
      _setPriceError('Yakıt fiyatı alınamadı: $error');
    }
  }

  void _setPriceError(String message) {
    if (!mounted) return;
    setState(() {
      _priceError = message;
      _isLoadingPrice = false;
    });
  }

  Future<void> _saveManualPrice() async {
    final price = double.tryParse(
      _priceController.text.trim().replaceAll(',', '.'),
    );
    if (price == null || !price.isFinite || price <= 0 || price > 500) {
      setState(
        () => _priceError = '0 ile 500 arasında geçerli bir fiyat girin.',
      );
      return;
    }

    try {
      final fuelType = ref.read(selectedVehicleProvider)?.fuelType ?? 'Dizel';
      await ref
          .read(fuelPriceServiceProvider)
          .setManualPrice(
            price,
            fuelType: fuelType,
            provinceCode: _provinceCode,
          );
      await _loadPrice();
      if (mounted) _showMessage('Manuel yakıt fiyatı kaydedildi.');
    } catch (error) {
      _setPriceError('Fiyat kaydedilemedi: $error');
    }
  }

  Future<void> _changeProvince(String? provinceCode) async {
    if (provinceCode == null) return;
    try {
      await ref
          .read(fuelPriceServiceProvider)
          .setSelectedProvinceCode(provinceCode);
      if (!mounted) return;
      setState(() => _provinceCode = provinceCode);
      await _loadPrice();
    } catch (error) {
      _setPriceError('Şehir tercihi kaydedilemedi: $error');
    }
  }

  Future<void> _savePreference(String key, bool value) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool(key, value);
    } catch (error) {
      if (mounted) _showMessage('Tercih kaydedilemedi: $error');
    }
  }

  Future<void> _toggleBubble(bool enabled) async {
    if (enabled) {
      try {
        await TripOverlayService.requestPermission();
      } catch (error) {
        if (mounted) _showMessage('Overlay izni açılamadı: $error');
      }
    } else {
      unawaited(TripOverlayService.hide());
    }
    ref.read(tripBubbleEnabledProvider.notifier).state = enabled;
    await _savePreference('trip_bubble_enabled', enabled);
  }

  Future<void> _toggleAutomaticTrip(bool enabled) async {
    if (enabled &&
        !ref.read(autoTripBluetoothEnabledProvider) &&
        !ref.read(autoTripSpeedEnabledProvider)) {
      _showMessage('Önce Bluetooth veya hız tetikleyicilerinden birini açın.');
      return;
    }
    ref.read(autoTripEnabledProvider.notifier).state = enabled;
    await _savePreference('auto_trip_enabled', enabled);
  }

  Future<void> _toggleBluetoothAutoTrip(bool enabled) async {
    if (enabled) {
      if (ref.read(selectedVehicleProvider) == null) {
        _showMessage('Bluetooth tetikleyicisi için önce bir araç seçin.');
        return;
      }
      final status = await Permission.bluetoothConnect.request();
      if (!status.isGranted) {
        _showMessage('Bluetooth tetikleyicisi için Bluetooth izni gerekiyor.');
        return;
      }
    }
    ref.read(autoTripBluetoothEnabledProvider.notifier).state = enabled;
    await _savePreference('auto_trip_bluetooth_enabled', enabled);
    if (enabled && !ref.read(autoTripEnabledProvider)) {
      ref.read(autoTripEnabledProvider.notifier).state = true;
      await _savePreference('auto_trip_enabled', true);
    } else if (!enabled &&
        !ref.read(autoTripSpeedEnabledProvider) &&
        ref.read(autoTripEnabledProvider)) {
      ref.read(autoTripEnabledProvider.notifier).state = false;
      await _savePreference('auto_trip_enabled', false);
    }
  }

  Future<void> _toggleSpeedAutoTrip(bool enabled) async {
    if (enabled) {
      var locationStatus = await Permission.locationWhenInUse.status;
      if (!locationStatus.isGranted) {
        locationStatus = await Permission.locationWhenInUse.request();
      }
      if (!locationStatus.isGranted) {
        _showMessage('Hız tetikleyicisi için konum izni gerekiyor.');
        return;
      }
      var backgroundStatus = await Permission.locationAlways.status;
      if (!backgroundStatus.isGranted) {
        backgroundStatus = await Permission.locationAlways.request();
      }
      if (!backgroundStatus.isGranted) {
        _showMessage(
          'Arka plan hız takibi için konum iznini "Her zaman izin ver" olarak ayarlayın.',
        );
        return;
      }
    }
    ref.read(autoTripSpeedEnabledProvider.notifier).state = enabled;
    await _savePreference('auto_trip_speed_enabled', enabled);
    if (enabled && !ref.read(autoTripEnabledProvider)) {
      ref.read(autoTripEnabledProvider.notifier).state = true;
      await _savePreference('auto_trip_enabled', true);
    } else if (!enabled &&
        !ref.read(autoTripBluetoothEnabledProvider) &&
        ref.read(autoTripEnabledProvider)) {
      ref.read(autoTripEnabledProvider.notifier).state = false;
      await _savePreference('auto_trip_enabled', false);
    }
  }

  Future<void> _reviewPermissions() async {
    try {
      final statuses = await AppPermissionService.requestMissing();
      if (!mounted) return;
      final missing = statuses.entries
          .where((entry) => !entry.value.isGranted)
          .toList();
      if (missing.isEmpty) {
        _showMessage('Gerekli izinler etkin.');
        return;
      }
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Eksik izinler'),
          content: Text(missing.map((entry) => '• ${entry.key}').join('\n')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Kapat'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.pop(context);
                await openAppSettings();
              },
              child: const Text('Uygulama ayarları'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) _showMessage('İzinler kontrol edilemedi: $error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _priceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final selectedVehicle = ref.watch(selectedVehicleProvider);
    final fuelType = selectedVehicle?.fuelType ?? 'Dizel';
    ref.listen<Vehicle?>(selectedVehicleProvider, (previous, next) {
      if (previous?.fuelType != next?.fuelType) unawaited(_loadPrice());
    });
    final hudEnabled = ref.watch(hudModeProvider);
    final radarEnabled = ref.watch(radarAlertsEnabledProvider);
    final speedLimitEnabled = ref.watch(speedLimitAlertsEnabledProvider);
    final voiceAlertsEnabled = ref.watch(voiceAlertsEnabledProvider);
    final bubbleEnabled = ref.watch(tripBubbleEnabledProvider);
    final autoTripEnabled = ref.watch(autoTripEnabledProvider);
    final bluetoothAutoTripEnabled = ref.watch(
      autoTripBluetoothEnabledProvider,
    );
    final speedAutoTripEnabled = ref.watch(autoTripSpeedEnabledProvider);
    final courierModeEnabled = ref.watch(courierModeEnabledProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Ayarlar')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF17211A),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFF2A382E)),
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: const Color(0xFF6F9B72).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Icon(
                    Icons.person_rounded,
                    color: Color(0xFF6F9B72),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sürüş profilin',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        selectedVehicle?.name ?? 'Henüz araç seçilmedi',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Araç profilini düzenle',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const VehicleSettingsScreen(),
                    ),
                  ),
                  icon: const Icon(
                    Icons.edit_outlined,
                    color: Color(0xFF6F9B72),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _SettingsSection(
            title: 'Araç',
            children: [
              ListTile(
                leading: const Icon(Icons.directions_car_outlined),
                title: const Text('Araçları yönet'),
                subtitle: Text(
                  selectedVehicle == null
                      ? 'Araç seçin, ekleyin veya bilgilerini düzenleyin'
                      : '${selectedVehicle.name} · ${selectedVehicle.fuelType} · '
                            '${selectedVehicle.baseFuelConsumption.toStringAsFixed(1)} L/100 km',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const VehicleSettingsScreen(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SettingsSection(
            title: 'Sürüş, uyarılar ve ekran',
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.flip_outlined),
                title: const Text('HUD yansıtma'),
                subtitle: const Text('Ekranı ön cama yansımaya uygun çevir'),
                value: hudEnabled,
                onChanged: (value) {
                  ref.read(hudModeProvider.notifier).state = value;
                  unawaited(_savePreference('hud_mode_enabled', value));
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.speed_outlined),
                title: const Text('Hız sınırı uyarıları'),
                value: speedLimitEnabled,
                onChanged: (value) {
                  ref.read(speedLimitAlertsEnabledProvider.notifier).state =
                      value;
                  unawaited(
                    _savePreference('speed_limit_alerts_enabled', value),
                  );
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.radar),
                title: const Text('Radar uyarıları'),
                value: radarEnabled,
                onChanged: (value) {
                  ref.read(radarAlertsEnabledProvider.notifier).state = value;
                  unawaited(_savePreference('radar_alerts_enabled', value));
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.volume_up_outlined),
                title: const Text('Sesli uyarılar'),
                subtitle: const Text(
                  'Radar yaklaşımı ve hız sınırı aşımında kısa uyarı sesi',
                ),
                value: voiceAlertsEnabled,
                onChanged: (value) {
                  ref.read(voiceAlertsEnabledProvider.notifier).state = value;
                  unawaited(_savePreference('voice_alerts_enabled', value));
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.picture_in_picture_alt_outlined),
                title: const Text('Yüzen sürüş baloncuğu'),
                subtitle: const Text('Diğer uygulamaların üzerinde göster'),
                value: bubbleEnabled,
                onChanged: _toggleBubble,
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SettingsSection(
            title: 'Otomatik sürüş başlatma',
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.auto_mode_outlined),
                title: const Text('Otomatik başlatma'),
                subtitle: const Text(
                  'Aşağıdaki tetikleyicilerden en az birini etkinleştirin',
                ),
                value: autoTripEnabled,
                onChanged: _toggleAutomaticTrip,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.bluetooth_connected_outlined),
                title: const Text('Araç Bluetooth tetikleyicisi'),
                subtitle: Text(
                  selectedVehicle == null
                      ? 'Önce araç ayarlarından Bluetooth cihaz adını seçin'
                      : 'Bağlanınca başlat, bağlantı kesilince bitir · '
                            '${selectedVehicle.bluetoothDeviceName}',
                ),
                value: bluetoothAutoTripEnabled,
                onChanged: _toggleBluetoothAutoTrip,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.speed_outlined),
                title: const Text('Hız tetikleyicisi'),
                subtitle: const Text(
                  '20 km/sa üzeri 15 sn başlatır; 3 dk hareketsizlikte bitirir',
                ),
                value: speedAutoTripEnabled,
                onChanged: _toggleSpeedAutoTrip,
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SettingsSection(
            title: 'Çalışma modu',
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.delivery_dining_outlined),
                title: const Text('Kurye modu'),
                subtitle: const Text(
                  'Paket sayacı ve dur-kalk sürüşlerinde artırılmış tüketim tahmini',
                ),
                value: courierModeEnabled,
                onChanged: (enabled) {
                  ref.read(courierModeEnabledProvider.notifier).state = enabled;
                  unawaited(_savePreference('courier_mode_enabled', enabled));
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SettingsSection(
            title: 'İzinler',
            children: [
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('İzinleri Gözden Geçir'),
                subtitle: const Text(
                  'Konum, bildirim, Bluetooth ve yüzen baloncuk izinleri',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _reviewPermissions,
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SettingsSection(
            title: 'Yasal ve bilgilendirme',
            children: [
              _LegalSettingsTile(
                title: 'Radar nasıl takip edilir?',
                icon: Icons.radar,
                kind: LegalInformationKind.radar,
              ),
              _LegalSettingsTile(
                title: 'Kesinlik ve sorumluluk uyarısı',
                icon: Icons.warning_amber_outlined,
                kind: LegalInformationKind.accuracy,
              ),
              _LegalSettingsTile(
                title: 'KVKK aydınlatma metni',
                icon: Icons.policy_outlined,
                kind: LegalInformationKind.kvkk,
              ),
              _LegalSettingsTile(
                title: 'Gizlilik politikası',
                icon: Icons.privacy_tip_outlined,
                kind: LegalInformationKind.privacy,
              ),
              _LegalSettingsTile(
                title: 'Kullanım koşulları',
                icon: Icons.description_outlined,
                kind: LegalInformationKind.terms,
              ),
            ],
          ),
          const SizedBox(height: 12),
          const _FutureFeaturesSection(),
          const SizedBox(height: 20),
          Center(
            child: Text(
              'FuelTracker · Built by ceo',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                letterSpacing: 0.4,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _SettingsSection(
            title: 'Akaryakıt fiyatı',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: DropdownButtonFormField<String>(
                  initialValue: _provinceCode,
                  decoration: const InputDecoration(
                    labelText: 'Fiyat şehri',
                    prefixIcon: Icon(Icons.location_city_outlined),
                  ),
                  items: FuelPriceService.provinces.entries
                      .map(
                        (province) => DropdownMenuItem(
                          value: province.key,
                          child: Text(province.value),
                        ),
                      )
                      .toList(),
                  onChanged: _changeProvince,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.local_gas_station_outlined),
                title: Text('Seçili yakıt: $fuelType'),
                subtitle: Text(_quoteDescription(_quote)),
                trailing: IconButton(
                  tooltip: 'OPET fiyatını yenile',
                  onPressed: _isRefreshingPrice
                      ? null
                      : () async {
                          setState(() => _isRefreshingPrice = true);
                          await _loadPrice(forceRefresh: true);
                          if (mounted) {
                            setState(() => _isRefreshingPrice = false);
                          }
                        },
                  icon: _isRefreshingPrice
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  'OPET fiyatı seçilen şehir için listelenen istasyon/ilçe '
                  'değerlerinden hesaplanır. Kaynakta bulunmayan yakıt türleri '
                  'için fiyat üretilmez.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              if (_isLoadingPrice)
                const LinearProgressIndicator(minHeight: 2)
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _priceController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Manuel fiyat',
                            suffixText: '₺/L',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: _saveManualPrice,
                        child: const Text('Kaydet'),
                      ),
                    ],
                  ),
                ),
              if (_quote?.price == null && !_isLoadingPrice)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    'Bu yakıt/şehir için kayıtlı OPET fiyatı yok. Sürüş maliyeti '
                    'hesaplanabilmesi için fiyatı elle girin.',
                  ),
                ),
              if (_priceError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    _priceError!,
                    style: TextStyle(color: colorScheme.error),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _quoteDescription(FuelPriceQuote? quote) {
    if (quote == null || quote.price == null) {
      return 'Fiyat alınamadı; manuel giriş veya kayıtlı fiyat kullanılabilir.';
    }
    final source = switch (quote.source) {
      FuelPriceSource.opet => 'OPET fiyatı',
      FuelPriceSource.manual => 'Manuel fiyat',
      FuelPriceSource.cached => 'Son kaydedilen OPET fiyatı',
      FuelPriceSource.unavailable => 'Fiyat yok',
    };
    final updatedAt = quote.updatedAt;
    final updateLabel = updatedAt == null
        ? ''
        : ' · ${updatedAt.day.toString().padLeft(2, '0')}.'
              '${updatedAt.month.toString().padLeft(2, '0')}.'
              '${updatedAt.year}';
    return '$source: ₺${quote.price!.toStringAsFixed(2)}/L$updateLabel';
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          ...children,
        ],
      ),
    );
  }
}

class _FutureFeaturesSection extends StatelessWidget {
  const _FutureFeaturesSection();

  @override
  Widget build(BuildContext context) {
    final community = const CommunityRoadAlertService().status;
    final cloud = const CloudSyncService().status;
    final paidFeatures = const PremiumEntitlementService().status;
    return _SettingsSection(
      title: 'Gelecek altyapısı',
      children: [
        _UnavailableFeatureTile(
          icon: Icons.campaign_outlined,
          title: 'Topluluk yol uyarıları',
          message: community.message,
        ),
        _UnavailableFeatureTile(
          icon: Icons.cloud_outlined,
          title: 'Bulut eşitlemesi',
          message: cloud.message,
        ),
        _UnavailableFeatureTile(
          icon: Icons.workspace_premium_outlined,
          title: 'Ücretli özellik altyapısı',
          message: paidFeatures.message,
        ),
      ],
    );
  }
}

class _UnavailableFeatureTile extends StatelessWidget {
  const _UnavailableFeatureTile({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => ListTile(
    enabled: false,
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(message),
  );
}

class _LegalSettingsTile extends StatelessWidget {
  const _LegalSettingsTile({
    required this.title,
    required this.icon,
    required this.kind,
  });

  final String title;
  final IconData icon;
  final LegalInformationKind kind;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => LegalInformationScreen(kind: kind)),
    ),
  );
}
