import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/formatters/money_formatter.dart';
import '../../data/network/lan_sync_crypto.dart';
import '../controllers/ledger_controller.dart';
import '../controllers/settings_controller.dart';
import '../controllers/sync_controller.dart';
import '../widgets/entry_editor_sheet.dart';

class SyncScreen extends StatefulWidget {
  final SyncController syncController;
  final LedgerController ledgerController;
  final SettingsController settingsController;

  const SyncScreen({
    super.key,
    required this.syncController,
    required this.ledgerController,
    required this.settingsController,
  });

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  late TextEditingController _nameController;
  late TextEditingController _ledgerIdController;
  late TextEditingController _passphraseController;
  final TextEditingController _manualPeerController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final s = widget.settingsController.settings;
    _nameController = TextEditingController(text: s.nodeName);
    _ledgerIdController = TextEditingController(text: s.ledgerId);
    _passphraseController = TextEditingController(text: s.syncPassphrase);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _ledgerIdController.dispose();
    _passphraseController.dispose();
    _manualPeerController.dispose();
    super.dispose();
  }

  Future<void> _saveIdentity() async {
    await widget.settingsController.updateNodeIdentity(
      nodeName: _nameController.text,
      ledgerId: _ledgerIdController.text,
      syncPassphrase: _passphraseController.text,
    );
    widget.syncController.broadcastNow();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Device identity & sync encryption updated.')),
    );
  }

  Future<void> _copyShareCode() async {
    final code = LanSyncCrypto.encodeShareCode(
      ledgerId: _ledgerIdController.text.trim(),
      passphrase: _passphraseController.text,
    );
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Share Code copied to clipboard.')),
    );
  }

  Future<void> _joinWithShareCode() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Join with Share Code'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Paste Share Code (FIN1:...)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dctx, ctrl.text),
            child: const Text('Join'),
          ),
        ],
      ),
    );
    if (code == null || !mounted) return;
    final parsed = LanSyncCrypto.decodeShareCode(code);
    if (parsed == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid Share Code.')),
      );
      return;
    }
    _ledgerIdController.text = parsed.ledgerId;
    _passphraseController.text = parsed.passphrase;
    await _saveIdentity();
  }

  @override
  Widget build(BuildContext context) {
    final sc = widget.settingsController;
    final sync = widget.syncController;
    final lc = widget.ledgerController;
    final settings = sc.settings;
    final peers = sync.peers;
    final suspicious = lc.suspiciousEntries();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          elevation: 0,
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Shared Network Identity',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Device Display Name',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _ledgerIdController,
                  decoration: const InputDecoration(
                    labelText: 'Shared Ledger Group ID (must match peers)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passphraseController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Sync Passphrase (optional, extra security)',
                    helperText: 'Traffic is always encrypted; add a passphrase on shared Wi-Fi.',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      sync.httpPort != null
                          ? 'Encrypted listener on port ${sync.httpPort}'
                          : 'Sync listener starting...',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          onPressed: _copyShareCode,
                          icon: const Icon(Icons.copy, size: 16),
                          label: const Text('Copy Code'),
                        ),
                        TextButton.icon(
                          onPressed: _joinWithShareCode,
                          icon: const Icon(Icons.group_add_outlined, size: 16),
                          label: const Text('Join'),
                        ),
                        const SizedBox(width: 4),
                        FilledButton.tonal(
                          onPressed: _saveIdentity,
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        SwitchListTile(
          title: const Text('Auto-Sync on Shared Network'),
          subtitle: const Text(
            'Automatically exchange edits when peers on the same Wi-Fi/LAN share this Ledger Group ID.',
          ),
          value: settings.autoSyncEnabled,
          onChanged: (val) => sc.updateAutoSync(val),
        ),
        const SizedBox(height: 8),

        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: sync.broadcastNow,
                icon: const Icon(Icons.sync),
                label: const Text('Broadcast & Sync Now'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _manualPeerController,
                decoration: const InputDecoration(
                  labelText: 'Manual Peer (IP:Port)',
                  hintText: '192.168.1.42:54321',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () =>
                  sync.connectManual(_manualPeerController.text),
              child: const Text('Connect'),
            ),
          ],
        ),
        if (sync.lastError != null) ...[
          const SizedBox(height: 6),
          Text(
            sync.lastError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],

        const SizedBox(height: 20),
        Text(
          'Discovered Peers (${peers.length})',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        if (peers.isEmpty)
          const Card(
            elevation: 0,
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'No other devices discovered yet on this local network.\n'
                'Open FinFinFin on another device with the same Ledger Group ID, or connect via IP:Port.',
              ),
            ),
          )
        else
          for (final peer in peers)
            Card(
              elevation: 0,
              child: ListTile(
                leading: Icon(
                  peer.stateDigest == lc.engine.stateDigest
                      ? Icons.cloud_done_outlined
                      : Icons.sync_problem_outlined,
                  color: peer.stateDigest == lc.engine.stateDigest
                      ? Colors.green.shade700
                      : Colors.orange.shade700,
                ),
                title: Text(peer.nodeName),
                subtitle: Text(
                  '${peer.endpoint} • ${peer.entryCount} entries'
                  '${peer.lastSyncError != null ? '\nError: ${peer.lastSyncError}' : ''}',
                ),
                trailing: peer.isSyncing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : TextButton(
                        onPressed: () => sync.syncPeer(peer),
                        child: Text(
                          peer.stateDigest == lc.engine.stateDigest
                              ? 'In Sync'
                              : 'Sync',
                        ),
                      ),
              ),
            ),

        if (suspicious.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            'Suspicious Discrepancies (${suspicious.length})',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Colors.amber.shade900,
                ),
          ),
          const SizedBox(height: 8),
          for (final entry in suspicious.take(25))
            Card(
              color: Colors.amber.withAlpha(32),
              elevation: 0,
              child: ListTile(
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: Colors.amber.shade900,
                ),
                title: Text(
                  '${entry.category} • ${MoneyFormatter.formatCents(entry.signedCents, settings.currencySymbol, plusOnPositive: true)}',
                ),
                subtitle: Text(entry.suspicionReason ?? 'Flagged discrepancy'),
                trailing: TextButton(
                  onPressed: () => lc.acknowledgeSuspicion(entry.id),
                  child: const Text('Verify'),
                ),
                onTap: () async {
                  final partner = entry.collidingEntryId != null
                      ? lc.engine.getById(entry.collidingEntryId!)
                      : null;
                  final res = await EntryEditorSheet.show(
                    context,
                    existing: entry,
                    collidingPartner: partner,
                    expenseCategories: settings.expenseCategories,
                    incomeCategories: settings.incomeCategories,
                    expenseCategoryLimitsCents:
                        settings.expenseCategoryLimitsCents,
                    currentMonthSpendCents: lc.currentMonthCategorySpend(),
                    currencySymbol: settings.currencySymbol,
                    defaultInputMethod: settings.inputMethod,
                  );
                  if (res == null || !mounted) return;
                  if (res.deleted) {
                    await lc.deleteEntry(entry);
                  } else if (res.markVerified) {
                    await lc.acknowledgeSuspicion(entry.id);
                  } else if (res.usePeerConflictVersion) {
                    await lc.applyConflictSnapshot(entry);
                  } else {
                    await lc.editEntry(
                      entry,
                      amountCents: res.amountCents,
                      type: res.type,
                      category: res.category,
                      note: res.note,
                      occurredAtMillis: res.occurredAtMillis,
                    );
                  }
                },
              ),
            ),
        ],

        if (sync.logs.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            'Recent Sync Log',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 6),
          for (final line in sync.logs.take(15))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                line,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ],
    );
  }
}
