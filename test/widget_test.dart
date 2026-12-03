import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fuel_tracker/main.dart';

void main() {
  testWidgets('FuelTracker app smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: FuelTrackerApp()));

    // Uygulama başarıyla yüklenmeli
    expect(find.text('FuelTracker'), findsOneWidget);
    expect(find.text('Ana Sayfa'), findsOneWidget);
    expect(find.text('Harita'), findsOneWidget);
    expect(find.text('Yolculuk'), findsOneWidget);
    expect(find.text('Yakıt & Özet'), findsOneWidget);
    expect(find.text('Profil'), findsOneWidget);
  });
}
