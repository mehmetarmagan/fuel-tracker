import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vehicle_catalog.dart';
import '../models/vehicle_model.dart';
import '../providers/vehicle_provider.dart';

/// Araç ekleme, düzenleme, silme ve seçme ekranı.
class VehicleSettingsScreen extends ConsumerWidget {
  const VehicleSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vehicleListAsync = ref.watch(vehicleListProvider);
    final selectedVehicle = ref.watch(selectedVehicleProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Araç Yönetimi')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showVehicleForm(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('Yeni Araç'),
      ),
      body: vehicleListAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 48, color: colorScheme.error),
                const SizedBox(height: 12),
                Text(
                  'Araçlar yüklenirken hata oluştu',
                  style: TextStyle(color: colorScheme.error),
                ),
                const SizedBox(height: 4),
                Text(
                  error.toString(),
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
        data: (vehicles) {
          if (vehicles.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.garage_outlined,
                      size: 72,
                      color: colorScheme.primary.withAlpha(120),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Henüz Araç Eklenmedi',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Sağ alttaki butona tıklayarak\nilk aracınızı ekleyin.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
            itemCount: vehicles.length,
            itemBuilder: (context, index) {
              final vehicle = vehicles[index];
              final isSelected = selectedVehicle?.id == vehicle.id;

              return _VehicleCard(
                vehicle: vehicle,
                isSelected: isSelected,
                onTap: () {
                  ref.read(selectedVehicleProvider.notifier).state = vehicle;
                  ScaffoldMessenger.of(context)
                    ..clearSnackBars()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          '${vehicle.name} aktif araç olarak seçildi',
                        ),
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(seconds: 2),
                      ),
                    );
                },
                onEdit: () => _showVehicleForm(context, ref, vehicle: vehicle),
                onDelete: () =>
                    _confirmDelete(context, ref, vehicle, isSelected),
              );
            },
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Araç Ekleme / Düzenleme Formu
  // ---------------------------------------------------------------------------

  void _showVehicleForm(
    BuildContext context,
    WidgetRef ref, {
    Vehicle? vehicle,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _VehicleFormSheet(
        vehicle: vehicle,
        onSave: (newVehicle) async {
          if (vehicle != null) {
            await ref
                .read(vehicleListProvider.notifier)
                .updateVehicle(newVehicle);

            // Aktif seçili araç güncellendiyse onu da güncelle
            final selected = ref.read(selectedVehicleProvider);
            if (selected?.id == newVehicle.id) {
              ref.read(selectedVehicleProvider.notifier).state = newVehicle;
            }
          } else {
            await ref.read(vehicleListProvider.notifier).addVehicle(newVehicle);
          }
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Silme Onayı
  // ---------------------------------------------------------------------------

  void _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    Vehicle vehicle,
    bool isSelected,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aracı Sil'),
        content: Text(
          '"${vehicle.name}" aracını silmek istediğinize emin misiniz?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await ref
                  .read(vehicleListProvider.notifier)
                  .removeVehicle(vehicle.id!);

              if (isSelected) {
                ref.read(selectedVehicleProvider.notifier).state = null;
              }
            },
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Araç Kartı
// =============================================================================

class _VehicleCard extends StatelessWidget {
  const _VehicleCard({
    required this.vehicle,
    required this.isSelected,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final Vehicle vehicle;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  Color _fuelColor() {
    return switch (vehicle.fuelType) {
      'Benzin' => const Color(0xFF4CAF50),
      'Dizel' => const Color(0xFFFFC107),
      'LPG' => const Color(0xFF2196F3),
      _ => const Color(0xFF9E9E9E),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final fuelColor = _fuelColor();

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: isSelected
                ? colorScheme.primary
                : colorScheme.outlineVariant.withAlpha(80),
            width: isSelected ? 2 : 1,
          ),
        ),
        color: isSelected
            ? colorScheme.primaryContainer.withAlpha(60)
            : colorScheme.surfaceContainerHigh,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                // Araç ikonu
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer.withAlpha(100),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.directions_car,
                    color: colorScheme.primary,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 14),

                // Araç bilgileri
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              vehicle.name,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: colorScheme.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isSelected) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.primary.withAlpha(40),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'Aktif',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            Icons.bluetooth,
                            size: 14,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              vehicle.bluetoothDeviceName,
                              style: TextStyle(
                                fontSize: 13,
                                color: colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          // Yakıt türü rozeti
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: fuelColor.withAlpha(30),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: fuelColor.withAlpha(80),
                              ),
                            ),
                            child: Text(
                              vehicle.fuelType,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: fuelColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Icon(
                            Icons.speed,
                            size: 14,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              'Şehir ${vehicle.cityConsumption.toStringAsFixed(1)} · '
                              'Yol ${vehicle.highwayConsumption.toStringAsFixed(1)} L/100 km',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Aksiyon butonları
                Column(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      tooltip: 'Düzenle',
                      onPressed: onEdit,
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.delete_outline,
                        size: 20,
                        color: colorScheme.error,
                      ),
                      tooltip: 'Sil',
                      onPressed: onDelete,
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Araç Ekleme / Düzenleme Alt Sayfası
// =============================================================================

class _VehicleFormSheet extends StatefulWidget {
  const _VehicleFormSheet({this.vehicle, required this.onSave});

  final Vehicle? vehicle;
  final Future<void> Function(Vehicle vehicle) onSave;

  @override
  State<_VehicleFormSheet> createState() => _VehicleFormSheetState();
}

class _VehicleFormSheetState extends State<_VehicleFormSheet> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late final TextEditingController _btNameController;
  late final TextEditingController _cityConsumptionController;
  late final TextEditingController _highwayConsumptionController;
  late String _selectedFuelType;
  late String? _selectedCatalogId;

  bool _isSaving = false;

  bool get _isEditing => widget.vehicle != null;

  @override
  void initState() {
    super.initState();
    final catalogEntry = widget.vehicle == null
        ? VehicleCatalog.entries.first
        : VehicleCatalog.findForVehicle(widget.vehicle!);
    _nameController = TextEditingController(
      text: widget.vehicle?.name ?? catalogEntry?.displayName ?? '',
    );
    _btNameController = TextEditingController(
      text:
          widget.vehicle?.bluetoothDeviceName ??
          (widget.vehicle == null ? 'Araç Bluetooth' : ''),
    );
    _selectedCatalogId = catalogEntry?.id;
    _cityConsumptionController = TextEditingController(
      text:
          (widget.vehicle?.cityConsumption ??
                  catalogEntry?.cityConsumption ??
                  6.4)
              .toString(),
    );
    _highwayConsumptionController = TextEditingController(
      text:
          (widget.vehicle?.highwayConsumption ??
                  catalogEntry?.highwayConsumption ??
                  4.5)
              .toString(),
    );
    _selectedFuelType =
        widget.vehicle?.fuelType ?? catalogEntry?.fuelType ?? 'Dizel';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _btNameController.dispose();
    _cityConsumptionController.dispose();
    _highwayConsumptionController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);

    final vehicle = Vehicle(
      id: widget.vehicle?.id,
      name: _nameController.text.trim(),
      bluetoothDeviceName: _btNameController.text.trim(),
      baseFuelConsumption: double.parse(_cityConsumptionController.text.trim()),
      fuelType: _selectedFuelType,
      cityFuelConsumption: double.parse(_cityConsumptionController.text.trim()),
      highwayFuelConsumption: double.parse(
        _highwayConsumptionController.text.trim(),
      ),
    );

    await widget.onSave(vehicle);

    if (mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Tutma çubuğu
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.onSurfaceVariant.withAlpha(80),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Başlık
              Text(
                _isEditing ? 'Aracı Düzenle' : 'Yeni Araç Ekle',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 24),

              DropdownButtonFormField<String?>(
                initialValue: _selectedCatalogId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Araç / motor kataloğu',
                  prefixIcon: Icon(Icons.directions_car_filled_outlined),
                ),
                items: [
                  ...VehicleCatalog.entries.map(
                    (entry) => DropdownMenuItem<String?>(
                      value: entry.id,
                      child: Text(
                        '${entry.displayName} · ${entry.fuelType}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text(
                      'Özel araç / elle gir',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selectedItemBuilder: (context) => [
                  ...VehicleCatalog.entries.map(
                    (entry) => Text(
                      '${entry.displayName} · ${entry.fuelType}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Text(
                    'Özel araç / elle gir',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                onChanged: (id) {
                  final selected = id == null
                      ? null
                      : VehicleCatalog.entries.firstWhere(
                          (entry) => entry.id == id,
                        );
                  setState(() {
                    _selectedCatalogId = id;
                    if (selected != null) {
                      _nameController.text = selected.displayName;
                      _selectedFuelType = selected.fuelType;
                      _cityConsumptionController.text = selected.cityConsumption
                          .toStringAsFixed(1);
                      _highwayConsumptionController.text = selected
                          .highwayConsumption
                          .toStringAsFixed(1);
                    }
                  });
                },
              ),
              const SizedBox(height: 16),

              // Araç Adı
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Araç Adı',
                  hintText: 'örn. Ford Focus',
                  prefixIcon: Icon(Icons.directions_car_outlined),
                ),
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Araç adı zorunludur';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),

              // Bluetooth Cihaz Adı
              TextFormField(
                controller: _btNameController,
                decoration: const InputDecoration(
                  labelText: 'Bluetooth Cihaz Adı',
                  hintText: 'örn. FORD-AUDIO-BT',
                  prefixIcon: Icon(Icons.bluetooth),
                ),
                textInputAction: TextInputAction.next,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Bluetooth cihaz adı zorunludur';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),

              Row(
                children: [
                  Expanded(
                    child: _consumptionField(
                      controller: _cityConsumptionController,
                      label: 'Şehir içi L/100 km',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _consumptionField(
                      controller: _highwayConsumptionController,
                      label: 'Şehir dışı L/100 km',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // Yakıt Türü
              Text(
                'Yakıt Türü',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              SegmentedButton<String>(
                segments: Vehicle.fuelTypes
                    .map(
                      (type) => ButtonSegment<String>(
                        value: type,
                        label: Text(type),
                        icon: Icon(_fuelIcon(type)),
                      ),
                    )
                    .toList(),
                selected: {_selectedFuelType},
                onSelectionChanged: (selection) {
                  setState(() => _selectedFuelType = selection.first);
                },
                style: SegmentedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 28),

              // Kaydet Butonu
              FilledButton.icon(
                onPressed: _isSaving ? null : _save,
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(_isEditing ? 'Güncelle' : 'Kaydet'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _consumptionField({
    required TextEditingController controller,
    required String label,
  }) {
    return TextFormField(
      controller: controller,
      decoration: InputDecoration(labelText: label, suffixText: 'L'),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
      ],
      validator: (value) {
        final parsed = double.tryParse(value?.trim() ?? '');
        if (parsed == null || !parsed.isFinite || parsed <= 0 || parsed > 40) {
          return '1–40 arası değer girin';
        }
        return null;
      },
    );
  }

  IconData _fuelIcon(String type) {
    return switch (type) {
      'Benzin' => Icons.local_gas_station,
      'Dizel' => Icons.local_gas_station_outlined,
      'LPG' => Icons.propane_tank_outlined,
      _ => Icons.help_outline,
    };
  }
}
