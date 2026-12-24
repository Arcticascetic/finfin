import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/constants/default_categories.dart';
import '../../core/formatters/money_formatter.dart';
import '../../data/transfer/ledger_import_export.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/ledger_entry.dart';
import '../controllers/ledger_controller.dart';
import '../controllers/settings_controller.dart';

class SettingsScreen extends StatelessWidget {
  final SettingsController settingsController;
  final LedgerController ledgerController;

  const SettingsScreen({
    super.key,
    required this.settingsController,
    required this.ledgerController,
  });

  Future<void> _exportData(BuildContext context, String format) async {
    try {
      final settings = settingsController.settings;
      final String content;
      final String mimeType;
      final String ext;
      if (format == 'json') {
        content = LedgerImportExport.exportLedgerToJson(
          ledgerController.engine.allEntries,
          ledgerId: settings.ledgerId,
          expenseCategories: settings.expenseCategories,
          incomeCategories: settings.incomeCategories,
        );
        mimeType = 'application/json';
        ext = 'json';
      } else {
        content = LedgerImportExport.exportLedgerToCsv(
          ledgerController.engine.activeEntriesDesc,
        );
        mimeType = 'text/csv';
        ext = 'csv';
      }

      final fileName =
          'finfinfin_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.$ext';
      final loc = await getSaveLocation(
        suggestedName: fileName,
        acceptedTypeGroups: [
          XTypeGroup(
            label: format.toUpperCase(),
            extensions: [ext],
            mimeTypes: [mimeType],
          ),
        ],
      );
      if (loc == null) return;

      final bytes = Uint8List.fromList(utf8.encode(content));
      final xfile = XFile.fromData(bytes, mimeType: mimeType, name: fileName);
      await xfile.saveTo(loc.path);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported $format to ${loc.path}')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    }
  }

  Future<void> _showImportDialog(BuildContext context) async {
    final pathCtrl = TextEditingController();
    bool mergeMode = true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setStateDialog) => AlertDialog(
          title: const Text('Import Ledger JSON'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: pathCtrl,
                        decoration: const InputDecoration(
                          labelText: 'JSON file path',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.folder_open),
                      onPressed: () async {
                        final file = await openFile(
                          acceptedTypeGroups: const [
                            XTypeGroup(label: 'JSON', extensions: ['json']),
                          ],
                        );
                        if (file != null) {
                          pathCtrl.text = file.path;
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Merge with current ledger'),
                  subtitle: Text(
                    mergeMode
                        ? 'Keeps existing entries and flags discrepancies.'
                        : 'Replaces current ledger entries with imported file.',
                  ),
                  value: mergeMode,
                  onChanged: (v) => setStateDialog(() => mergeMode = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('Import'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !context.mounted) return;
    final path = pathCtrl.text.trim();
    if (path.isEmpty) return;

    try {
      final file = File(path);
      if (!await file.exists()) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Selected JSON file was not found.')),
          );
        }
        return;
      }
      final raw = await file.readAsString();
      final result = await ledgerController.importFromJsonString(
        raw,
        mergeInsteadOfReplace: mergeMode,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Imported ${result.entries.length} entries (skipped ${result.skippedCount}).',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Import failed: $e')),
        );
      }
    }
  }

  Future<void> _changeDbLocation(BuildContext context) async {
    try {
      final selectedDir = await getDirectoryPath();
      if (selectedDir == null || !context.mounted) return;
      await ledgerController.moveStorageDirectory(selectedDir);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Database moved to $selectedDir')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to change database path: $e')),
        );
      }
    }
  }

  Future<void> _confirmReset(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Reset All Data?'),
        content: const Text(
          'This permanently clears all local ledger transactions. Categories and settings are preserved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dctx, true),
            child: const Text('Reset', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ledgerController.resetAllData();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All ledger entries cleared.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = settingsController.settings;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Appearance & Input',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
        ListTile(
          title: const Text('Theme'),
          trailing: DropdownButton<ThemeMode>(
            value: settings.themeMode,
            onChanged: (m) {
              if (m != null) settingsController.updateThemeMode(m);
            },
            items: const [
              DropdownMenuItem(value: ThemeMode.light, child: Text('Light')),
              DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
              DropdownMenuItem(value: ThemeMode.system, child: Text('System')),
            ],
          ),
        ),
        ListTile(
          title: const Text('Default Amount Input'),
          subtitle: const Text('Swipe gesture pad is recommended on mobile'),
          trailing: DropdownButton<InputMethodPreference>(
            value: settings.inputMethod,
            onChanged: (m) {
              if (m != null) settingsController.updateInputMethod(m);
            },
            items: const [
              DropdownMenuItem(
                value: InputMethodPreference.swipe,
                child: Text('Swipe Pad'),
              ),
              DropdownMenuItem(
                value: InputMethodPreference.keyboard,
                child: Text('Keyboard'),
              ),
            ],
          ),
        ),
        ListTile(
          title: const Text('Currency Symbol'),
          trailing: DropdownButton<String>(
            value: supportedCurrencies.contains(settings.currencySymbol)
                ? settings.currencySymbol
                : supportedCurrencies.first,
            onChanged: (val) {
              if (val != null) settingsController.updateCurrency(val);
            },
            items: supportedCurrencies
                .map(
                  (c) => DropdownMenuItem(value: c, child: Text(c)),
                )
                .toList(growable: false),
          ),
        ),

        const Divider(height: 28),
        _CategoryManagerSection(
          title: 'Expense Categories & Monthly Limits',
          type: TransactionType.expense,
          categories: settings.expenseCategories,
          limitsCents: settings.expenseCategoryLimitsCents,
          currencySymbol: settings.currencySymbol,
          settingsController: settingsController,
        ),
        const SizedBox(height: 20),
        _CategoryManagerSection(
          title: 'Income Categories',
          type: TransactionType.income,
          categories: settings.incomeCategories,
          limitsCents: const <String, int>{},
          currencySymbol: settings.currencySymbol,
          settingsController: settingsController,
        ),

        const Divider(height: 28),
        Text(
          'Data Management',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
        ListTile(
          leading: const Icon(Icons.folder_open),
          title: const Text('Database Directory'),
          subtitle: Text(
            ledgerController.repository.storageDirectoryPath ??
                settings.customDbPath ??
                'Default Application Support Directory',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _changeDbLocation(context),
        ),
        ListTile(
          leading: const Icon(Icons.upload_file),
          title: const Text('Import JSON'),
          subtitle: const Text('Supports legacy finfinfin JSON and v2 exports'),
          onTap: () => _showImportDialog(context),
        ),
        ListTile(
          leading: const Icon(Icons.data_object),
          title: const Text('Export as JSON'),
          onTap: () => _exportData(context, 'json'),
        ),
        ListTile(
          leading: const Icon(Icons.table_chart_outlined),
          title: const Text('Export as CSV'),
          onTap: () => _exportData(context, 'csv'),
        ),
        const SizedBox(height: 12),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('About & Open-Source Licenses'),
          subtitle: const Text('FinFinFin • Arcticascetic'),
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'FinFinFin',
            applicationVersion: '1.0.0',
            applicationLegalese: '© 2026 Arcticascetic. All rights reserved.',
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: TextButton.icon(
            onPressed: () => _confirmReset(context),
            icon: const Icon(Icons.delete_forever, color: Colors.red),
            label: const Text(
              'Reset All Data',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryManagerSection extends StatefulWidget {
  final String title;
  final TransactionType type;
  final List<String> categories;
  final Map<String, int> limitsCents;
  final String currencySymbol;
  final SettingsController settingsController;

  const _CategoryManagerSection({
    required this.title,
    required this.type,
    required this.categories,
    required this.limitsCents,
    required this.currencySymbol,
    required this.settingsController,
  });

  @override
  State<_CategoryManagerSection> createState() =>
      _CategoryManagerSectionState();
}

class _CategoryManagerSectionState extends State<_CategoryManagerSection> {
  final TextEditingController _addCtrl = TextEditingController();

  @override
  void dispose() {
    _addCtrl.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final added =
        await widget.settingsController.addCategory(widget.type, _addCtrl.text);
    if (added) {
      _addCtrl.clear();
    }
  }

  Future<void> _editLimit(String category) async {
    final existing = widget.limitsCents[category];
    final ctrl = TextEditingController(
      text: existing != null && existing > 0
          ? MoneyFormatter.formatPlainCents(existing)
          : '',
    );
    final limitCents = await showDialog<int>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: Text('Monthly Limit for $category'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(hintText: '0 to clear limit'),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final val = MoneyFormatter.parseUserAmountToCents(ctrl.text) ?? 0;
              Navigator.pop(dctx, val);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (limitCents == null) return;
    await widget.settingsController.setExpenseCategoryLimit(
      category,
      limitCents > 0 ? limitCents : null,
    );
  }

  Future<void> _remove(String category) async {
    final removed =
        await widget.settingsController.removeCategory(widget.type, category);
    if (!removed && mounted) {
      showDialog<void>(
        context: context,
        builder: (dctx) => AlertDialog(
          title: const Text('Category in Use'),
          content: Text(
            '"$category" cannot be removed because existing transactions reference it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.title,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _addCtrl,
                decoration: const InputDecoration(
                  labelText: 'New category name',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _add(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final cat in widget.categories)
          ListTile(
            dense: true,
            title: Text(cat),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.type == TransactionType.expense)
                  TextButton(
                    onPressed: () => _editLimit(cat),
                    child: Text(
                      widget.limitsCents.containsKey(cat)
                          ? 'Limit: ${MoneyFormatter.formatCents(widget.limitsCents[cat]!, widget.currencySymbol)}'
                          : 'Set Limit',
                    ),
                  ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () => _remove(cat),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
