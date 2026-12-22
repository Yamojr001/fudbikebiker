# fud-bike-biker

Flutter Biker Mobile App for **FUD Campus Bike**.

## Architecture
- Feature-first layout under `lib/features/` (`auth`, `online`, `requests`, `active_trip`, `earnings`, `wallet`, `history`, `profile`), each with `data/`, `domain/`, and `presentation/`.
- Consumes shared package `fud_core` (`fud-bike-core`). Update `pubspec.yaml` to point to the `fud-bike-core` Git repository once pushed.
- Build flavors via entrypoints (`lib/main_dev.dart`, `lib/main_staging.dart`, `lib/main_prod.dart`) with optional `--dart-define=API_BASE_URL=...`.
- Android foreground location service & motion telemetry added in Phase 6.

## Run
```bash
flutter pub get
flutter run -t lib/main_dev.dart
```
