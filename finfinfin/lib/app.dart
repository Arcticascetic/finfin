import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/material.dart';

import 'presentation/controllers/ledger_controller.dart';
import 'presentation/controllers/settings_controller.dart';
import 'presentation/controllers/sync_controller.dart';
import 'presentation/screens/shell_screen.dart';

class FinFinApp extends StatelessWidget {
  final LedgerController ledgerController;
  final SettingsController settingsController;
  final SyncController syncController;

  const FinFinApp({
    super.key,
    required this.ledgerController,
    required this.settingsController,
    required this.syncController,
  });

  @override
  Widget build(BuildContext context) {
    const FlexScheme usedScheme = FlexScheme.bahamaBlue;

    return AnimatedBuilder(
      animation: settingsController,
      builder: (context, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'FinFinFin',
          themeMode: settingsController.settings.themeMode,
          theme: FlexThemeData.light(
            scheme: usedScheme,
            surfaceMode: FlexSurfaceMode.levelSurfacesLowScaffold,
            blendLevel: 7,
            useMaterial3: true,
            fontFamily: 'Outfit',
          ),
          darkTheme: FlexThemeData.dark(
            scheme: usedScheme,
            surfaceMode: FlexSurfaceMode.levelSurfacesLowScaffold,
            blendLevel: 13,
            useMaterial3: true,
            fontFamily: 'Outfit',
          ),
          home: ShellScreen(
            ledgerController: ledgerController,
            settingsController: settingsController,
            syncController: syncController,
          ),
        );
      },
    );
  }
}
