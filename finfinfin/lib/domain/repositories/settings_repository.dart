import '../models/app_settings.dart';

/// Persistence contract for application & sync settings.
abstract interface class SettingsRepository {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}
