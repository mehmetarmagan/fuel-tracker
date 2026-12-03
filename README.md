# FuelTracker

## Google Maps configuration

Google Maps for Android needs an API key with **Maps SDK for Android** enabled.
Restrict the key to this app's application ID and signing certificate. Do not
commit the key to source control.

Set `GOOGLE_MAPS_API_KEY` in the build environment and pass it to both the
Android Gradle manifest placeholder and Flutter's Dart define:

```powershell
$env:GOOGLE_MAPS_API_KEY = "your-restricted-key"
flutter run --dart-define=GOOGLE_MAPS_API_KEY=$env:GOOGLE_MAPS_API_KEY `
  --android-project-arg=GOOGLE_MAPS_API_KEY=$env:GOOGLE_MAPS_API_KEY
```

For release builds, pass the same parameters to `flutter build appbundle`.
If the key is not provided to Flutter, the map screen shows setup guidance
instead of an empty map. Place search and routing continue to use the existing
Turkey-limited Photon/Nominatim and OSRM services.

## Local trip data

Recent and favorite destinations are stored on-device. CSV export shares the
currently filtered trip history; neither feature uploads trip data to a cloud
service.

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
