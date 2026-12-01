import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fuel_tracker/main.dart';

void main() {
  testWidgets('FuelTracker app smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: FuelTrackerApp()),
    );

    // Uygulama başarıyla yüklenmeli
    expect(find.text('FuelTracker'), findsOneWidget);

    // Bluetooth durum göstergesi görünmeli
    expect(find.text('Bluetooth Bekleniyor'), findsOneWidget);
  });
}
