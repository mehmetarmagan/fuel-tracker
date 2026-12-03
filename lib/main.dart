import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'screens/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  runApp(const ProviderScope(child: FuelTrackerApp()));
}

/// FuelTracker uygulamasının kök widget'ı.
class FuelTrackerApp extends StatelessWidget {
  const FuelTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF6F9B72);
    const background = Color(0xFF0B100D);
    const surface = Color(0xFF121915);
    const surfaceContainer = Color(0xFF19221C);
    const outline = Color(0xFF2A382E);
    return MaterialApp(
      title: 'FuelTracker',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
        colorScheme: const ColorScheme.dark(
          primary: accent,
          onPrimary: Color(0xFF16200F),
          secondary: Color(0xFF7FA989),
          surface: surface,
          surfaceContainer: surfaceContainer,
          outline: outline,
          onSurface: Color(0xFFF0F4EF),
          onSurfaceVariant: Color(0xFF9AA79D),
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: false,
          backgroundColor: background,
          foregroundColor: Color(0xFFF0F4EF),
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: outline),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: surfaceContainer,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: outline),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: outline),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: accent, width: 1.4),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1F2421),
          contentTextStyle: const TextStyle(
            color: Color(0xFFF5F7F6),
            fontWeight: FontWeight.w600,
          ),
          actionTextColor: const Color(0xFFB8C99A),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFF557A58), width: 1.2),
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          height: 74,
          backgroundColor: const Color(0xFF101612),
          indicatorColor: accent.withValues(alpha: 0.14),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 10,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? accent : const Color(0xFF829087),
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return IconThemeData(
              color: selected ? accent : const Color(0xFF829087),
              size: 21,
            );
          }),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
