import 'package:flutter/foundation.dart';

import '../../data/network/lan_sync_service.dart';
import '../../domain/models/ledger_entry.dart';
import '../../domain/models/sync_peer.dart';
import '../../domain/repositories/ledger_repository.dart';
import '../../domain/services/ledger_engine.dart';
import 'ledger_controller.dart';
import 'settings_controller.dart';

class SyncController extends ChangeNotifier {
  final LedgerEngine engine;
  final LedgerRepository repository;
  final SettingsController settingsController;
  final LedgerController ledgerController;
  late final LanSyncService _service;

  final List<String> _logs = <String>[];
  String? _lastError;

  SyncController({
    required this.engine,
    required this.repository,
    required this.settingsController,
    required this.ledgerController,
    LanSyncService? serviceOverride,
  }) {
    _service = serviceOverride ??
        LanSyncService(
          engine: engine,
          settingsProvider: () => settingsController.settings,
          onPersistRemoteChanges: _handlePersistRemoteChanges,
          onMergeRemoteCategories: _handleMergeRemoteCategories,
          onLog: _addLog,
          onPeersOrSyncChanged: _onServiceChanged,
        );
    ledgerController.onLocalMutationBroadcast = () {
      _service.broadcastBeacon();
    };
  }

  bool get isRunning => _service.isRunning;
  int? get httpPort => _service.httpPort;
  List<SyncPeer> get peers => _service.peers;
  List<String> get logs => List<String>.unmodifiable(_logs);
  String? get lastError => _lastError;

  Future<void> start() async {
    await _service.start();
    notifyListeners();
  }

  Future<void> stop() async {
    await _service.stop();
    notifyListeners();
  }

  void broadcastNow() {
    _service.broadcastBeacon();
    for (final peer in _service.peers) {
      if (peer.stateDigest != engine.stateDigest) {
        _service.syncWithPeer(peer);
      }
    }
  }

  Future<void> syncPeer(SyncPeer peer) async {
    await _service.syncWithPeer(peer);
    ledgerController.refreshFromEngine();
    notifyListeners();
  }

  Future<void> connectManual(String endpoint) async {
    _lastError = null;
    final trimmed = endpoint.trim();
    final idx = trimmed.lastIndexOf(':');
    if (idx <= 0 || idx == trimmed.length - 1) {
      _lastError = 'Enter peer address as IP:PORT (e.g. 192.168.1.42:54321)';
      notifyListeners();
      return;
    }
    final host = trimmed.substring(0, idx).trim();
    final port = int.tryParse(trimmed.substring(idx + 1).trim());
    if (port == null || port <= 0 || port > 65535) {
      _lastError = 'Invalid port number';
      notifyListeners();
      return;
    }
    try {
      await _service.connectAndSyncManual(host, port);
      ledgerController.refreshFromEngine();
      _addLog('Synced with manual peer $host:$port');
    } catch (e) {
      _lastError = e.toString();
      _addLog('Manual sync error ($host:$port): $e');
    }
    notifyListeners();
  }

  Future<void> _handlePersistRemoteChanges(List<LedgerEntry> changed) async {
    await repository.appendMutations(changed);
    ledgerController.refreshFromEngine();
    _addLog('Merged ${changed.length} remote change(s)');
  }

  Future<void> _handleMergeRemoteCategories(RemoteCategoryUpdate update) async {
    await settingsController.mergeCategories(
      expenseCategories: update.expenseCategories,
      incomeCategories: update.incomeCategories,
      expenseLimitsCents: update.expenseCategoryLimitsCents,
    );
  }

  void _onServiceChanged() {
    notifyListeners();
  }

  void _addLog(String message) {
    final now = DateTime.now();
    final stamp =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    _logs.insert(0, '[$stamp] $message');
    if (_logs.length > 50) _logs.removeLast();
    notifyListeners();
  }

  @override
  void dispose() {
    _service.stop();
    super.dispose();
  }
}
