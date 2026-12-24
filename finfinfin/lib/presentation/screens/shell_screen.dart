import 'package:flutter/material.dart';

import '../controllers/ledger_controller.dart';
import '../controllers/settings_controller.dart';
import '../controllers/sync_controller.dart';
import 'analytics_screen.dart';
import 'ledger_feed_screen.dart';
import 'settings_screen.dart';
import 'sync_screen.dart';

class ShellScreen extends StatefulWidget {
  final LedgerController ledgerController;
  final SettingsController settingsController;
  final SyncController syncController;

  const ShellScreen({
    super.key,
    required this.ledgerController,
    required this.settingsController,
    required this.syncController,
  });

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  int _selectedIndex = 0;
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onPause: _handleAppPause,
      onDetach: _handleAppPause,
      onResume: _handleAppResume,
    );
  }

  void _handleAppPause() {
    widget.ledgerController.repository.flush();
    if (widget.syncController.isRunning) {
      widget.syncController.stop();
    }
  }

  void _handleAppResume() {
    if (widget.settingsController.settings.autoSyncEnabled &&
        !widget.syncController.isRunning) {
      widget.syncController.start();
    }
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lc = widget.ledgerController;
    final sc = widget.settingsController;
    final sync = widget.syncController;

    return AnimatedBuilder(
      animation: Listenable.merge([lc, sc, sync]),
      builder: (context, _) {
        final bool wide = MediaQuery.sizeOf(context).width >= 720;
        final int suspiciousCount = lc.suspiciousCount;

        final destinations = <NavigationDestination>[
          NavigationDestination(
            icon: Badge(
              isLabelVisible: suspiciousCount > 0,
              label: Text('$suspiciousCount'),
              child: const Icon(Icons.receipt_long_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: suspiciousCount > 0,
              label: Text('$suspiciousCount'),
              child: const Icon(Icons.receipt_long),
            ),
            label: 'Ledger',
          ),
          const NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'Charts',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: sync.peers.isNotEmpty,
              label: Text('${sync.peers.length}'),
              child: const Icon(Icons.sync_outlined),
            ),
            selectedIcon: const Icon(Icons.sync),
            label: 'Sync',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ];

        Widget body;
        if (lc.isLoading) {
          body = const Center(child: CircularProgressIndicator());
        } else if (lc.loadError != null) {
          body = Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48, color: Colors.red),
                  const SizedBox(height: 12),
                  Text('Failed to load ledger: ${lc.loadError}'),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: lc.initialize,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          );
        } else {
          switch (_selectedIndex) {
            case 0:
              body = LedgerFeedScreen(
                ledgerController: lc,
                settingsController: sc,
                syncController: sync,
                onOpenSyncTab: () => setState(() => _selectedIndex = 2),
              );
              break;
            case 1:
              body = AnalyticsScreen(
                ledgerController: lc,
                settingsController: sc,
              );
              break;
            case 2:
              body = SyncScreen(
                syncController: sync,
                ledgerController: lc,
                settingsController: sc,
              );
              break;
            default:
              body = SettingsScreen(
                settingsController: sc,
                ledgerController: lc,
              );
          }
        }

        return Scaffold(
          appBar: AppBar(
            title: const Text('FinFinFin'),
            centerTitle: false,
            actions: [
              if (suspiciousCount > 0 && _selectedIndex != 0)
                TextButton.icon(
                  onPressed: () {
                    lc.setFilters(suspiciousOnly: true);
                    setState(() => _selectedIndex = 0);
                  },
                  icon: Icon(
                    Icons.warning_amber_rounded,
                    color: Colors.amber.shade800,
                  ),
                  label: Text('$suspiciousCount suspicious'),
                ),
            ],
          ),
          body: wide
              ? Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _selectedIndex,
                      onDestinationSelected: (i) =>
                          setState(() => _selectedIndex = i),
                      labelType: NavigationRailLabelType.all,
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.receipt_long_outlined),
                          selectedIcon: Icon(Icons.receipt_long),
                          label: Text('Ledger'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.bar_chart_outlined),
                          selectedIcon: Icon(Icons.bar_chart),
                          label: Text('Charts'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.sync_outlined),
                          selectedIcon: Icon(Icons.sync),
                          label: Text('Sync'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.settings_outlined),
                          selectedIcon: Icon(Icons.settings),
                          label: Text('Settings'),
                        ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: body),
                  ],
                )
              : body,
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (i) =>
                      setState(() => _selectedIndex = i),
                  destinations: destinations,
                ),
        );
      },
    );
  }
}
