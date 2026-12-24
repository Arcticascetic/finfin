import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'app.dart';
import 'data/storage/file_ledger_repository.dart';
import 'data/storage/prefs_settings_repository.dart';
import 'domain/services/ledger_engine.dart';
import 'presentation/controllers/ledger_controller.dart';
import 'presentation/controllers/settings_controller.dart';
import 'presentation/controllers/sync_controller.dart';

Future<void> main() async {
  Intl.defaultLocale = 'en_US';
  WidgetsFlutterBinding.ensureInitialized();

  LicenseRegistry.addLicense(() async* {
    try {
      final license = await rootBundle.loadString('assets/fonts/OFL.txt');
      yield LicenseEntryWithLineBreaks(const <String>['Outfit'], license);
    } catch (_) {
      // Ignore if asset missing in stripped environments.
    }
  });

  final engine = LedgerEngine();
  final settingsRepo = PrefsSettingsRepository();
  final initialSettings = await settingsRepo.load();
  final ledgerRepo = FileLedgerRepository(
    initialDirectoryPath: initialSettings.customDbPath,
  );

  final settingsController = SettingsController(
    repository: settingsRepo,
    engine: engine,
    initialSettings: initialSettings,
  );

  final ledgerController = LedgerController(
    engine: engine,
    repository: ledgerRepo,
    settingsController: settingsController,
  );

  final syncController = SyncController(
    engine: engine,
    repository: ledgerRepo,
    settingsController: settingsController,
    ledgerController: ledgerController,
  );

  await ledgerController.initialize();
  await syncController.start();

  runApp(
    FinFinApp(
      ledgerController: ledgerController,
      settingsController: settingsController,
      syncController: syncController,
    ),
  );
}
