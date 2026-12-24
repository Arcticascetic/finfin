import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/formatters/money_formatter.dart';
import '../../domain/models/ledger_entry.dart';
import '../controllers/ledger_controller.dart';
import '../controllers/settings_controller.dart';
import '../controllers/sync_controller.dart';
import '../widgets/entry_editor_sheet.dart';
import '../widgets/ledger_entry_tile.dart';

sealed class _FeedRow {}

final class _DayHeaderRow extends _FeedRow {
  final int dayKey;
  final int netCents;
  _DayHeaderRow({required this.dayKey, required this.netCents});
}

final class _EntryRow extends _FeedRow {
  final LedgerEntry entry;
  _EntryRow(this.entry);
}

class LedgerFeedScreen extends StatefulWidget {
  final LedgerController ledgerController;
  final SettingsController settingsController;
  final SyncController syncController;
  final VoidCallback onOpenSyncTab;

  const LedgerFeedScreen({
    super.key,
    required this.ledgerController,
    required this.settingsController,
    required this.syncController,
    required this.onOpenSyncTab,
  });

  @override
  State<LedgerFeedScreen> createState() => _LedgerFeedScreenState();
}

class _LedgerFeedScreenState extends State<LedgerFeedScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  static final DateFormat _dayFmt = DateFormat('EEE, MMM d, y');

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 350) {
      widget.ledgerController.loadMoreWindow();
    }
  }

  List<_FeedRow> _buildFeedRows(List<LedgerEntry> entries) {
    final List<_FeedRow> rows = <_FeedRow>[];
    int? currentDayKey;
    int headerIndex = -1;
    int dayNet = 0;

    for (final entry in entries) {
      final dKey = entry.dayKey;
      if (currentDayKey != dKey) {
        if (headerIndex >= 0) {
          rows[headerIndex] =
              _DayHeaderRow(dayKey: currentDayKey!, netCents: dayNet);
        }
        currentDayKey = dKey;
        dayNet = 0;
        headerIndex = rows.length;
        rows.add(_DayHeaderRow(dayKey: dKey, netCents: 0));
      }
      dayNet += entry.signedCents;
      rows.add(_EntryRow(entry));
    }

    if (headerIndex >= 0 && currentDayKey != null) {
      rows[headerIndex] =
          _DayHeaderRow(dayKey: currentDayKey, netCents: dayNet);
    }
    return rows;
  }

  Future<void> _openEditor({
    LedgerEntry? existing,
    TransactionType initialType = TransactionType.expense,
  }) async {
    final settings = widget.settingsController.settings;
    final collidingPartner = existing?.collidingEntryId != null
        ? widget.ledgerController.engine.getById(existing!.collidingEntryId!)
        : null;

    final result = await EntryEditorSheet.show(
      context,
      existing: existing,
      collidingPartner: collidingPartner,
      initialType: initialType,
      expenseCategories: settings.expenseCategories,
      incomeCategories: settings.incomeCategories,
      expenseCategoryLimitsCents: settings.expenseCategoryLimitsCents,
      currentMonthSpendCents: widget.ledgerController.currentMonthCategorySpend(),
      currencySymbol: settings.currencySymbol,
      defaultInputMethod: settings.inputMethod,
    );

    if (result == null || !mounted) return;

    if (existing == null) {
      await widget.ledgerController.addEntry(
        amountCents: result.amountCents,
        type: result.type,
        category: result.category,
        note: result.note,
        occurredAt: DateTime.fromMillisecondsSinceEpoch(
          result.occurredAtMillis,
          isUtc: true,
        ),
      );
    } else if (result.deleted) {
      await _deleteWithUndo(existing);
    } else if (result.markVerified) {
      await widget.ledgerController.acknowledgeSuspicion(
        existing.id,
        acknowledgePartner: true,
      );
    } else if (result.usePeerConflictVersion) {
      await widget.ledgerController.applyConflictSnapshot(existing);
    } else {
      await widget.ledgerController.editEntry(
        existing,
        amountCents: result.amountCents,
        type: result.type,
        category: result.category,
        note: result.note,
        occurredAtMillis: result.occurredAtMillis,
      );
    }
  }

  Future<void> _deleteWithUndo(LedgerEntry entry) async {
    final tombstone = await widget.ledgerController.deleteEntry(entry);
    if (!mounted || tombstone == null) return;
    final symbol = widget.settingsController.settings.currencySymbol;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Deleted ${entry.category} (${MoneyFormatter.formatCents(entry.amountCents, symbol)})',
        ),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            widget.ledgerController.restoreEntry(tombstone);
          },
        ),
      ),
    );
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now.add(const Duration(days: 30)),
      initialDateRange: widget.ledgerController.dateRange,
    );
    if (picked != null) {
      widget.ledgerController.setFilters(dateRange: picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = widget.ledgerController;
    final sc = widget.settingsController;
    final sync = widget.syncController;
    final settings = sc.settings;
    final slice = lc.currentSlice;
    final rows = _buildFeedRows(slice.entries);
    final monthSummary = lc.currentMonthSummary();
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            key: const ValueKey('ledger_scroll_view'),
            controller: _scrollController,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  child: Card(
                    elevation: 0,
                    color: cs.primaryContainer,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Net Balance',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelLarge
                                    ?.copyWith(color: cs.onPrimaryContainer),
                              ),
                              ActionChip(
                                avatar: Icon(
                                  sync.peers.isEmpty
                                      ? Icons.wifi_tethering_off
                                      : Icons.sync,
                                  size: 16,
                                ),
                                label: Text(
                                  sync.peers.isEmpty
                                      ? 'LAN: Idle'
                                      : 'LAN: ${sync.peers.length} peer(s)',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onPressed: widget.onOpenSyncTab,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            MoneyFormatter.formatCents(
                              lc.totalBalanceCents,
                              settings.currencySymbol,
                            ),
                            key: const ValueKey('total_balance_text'),
                            style: Theme.of(context)
                                .textTheme
                                .headlineMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: cs.onPrimaryContainer,
                                ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 14,
                            runSpacing: 4,
                            children: [
                              Text(
                                'This month In: ${MoneyFormatter.formatCents(monthSummary?.incomeCents ?? 0, settings.currencySymbol, plusOnPositive: true)}',
                                style: TextStyle(
                                  color: Colors.green.shade800,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                'Out: ${MoneyFormatter.formatCents(-(monthSummary?.expenseCents ?? 0), settings.currencySymbol)}',
                                style: TextStyle(
                                  color: Colors.red.shade800,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                '${lc.activeEntryCount} total entries',
                                style: TextStyle(
                                  color: cs.onPrimaryContainer.withAlpha(180),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              if (lc.suspiciousCount > 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Material(
                      color: Colors.amber.withAlpha(46),
                      borderRadius: BorderRadius.circular(14),
                      child: ListTile(
                        key: const ValueKey('suspicious_banner'),
                        leading: Icon(
                          Icons.warning_amber_rounded,
                          color: Colors.amber.shade900,
                        ),
                        title: Text(
                          '${lc.suspiciousCount} suspicious discrepancy item(s)',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: const Text(
                          'Tap to review concurrent edits or millisecond duplicates.',
                        ),
                        trailing: FilledButton.tonal(
                          onPressed: () {
                            lc.setFilters(suspiciousOnly: !lc.suspiciousOnly);
                          },
                          child: Text(lc.suspiciousOnly ? 'Show All' : 'Filter'),
                        ),
                      ),
                    ),
                  ),
                ),

              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                  child: Column(
                    children: [
                      TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          hintText: 'Search category, note, or author...',
                          prefixIcon: const Icon(Icons.search),
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          suffixIcon: _searchController.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear),
                                  onPressed: () {
                                    _searchController.clear();
                                    lc.setFilters(searchQuery: '');
                                  },
                                )
                              : null,
                        ),
                        onChanged: (q) => lc.setFilters(searchQuery: q),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            FilterChip(
                              label: const Text('Expenses'),
                              selected: lc.typeFilter == TransactionType.expense,
                              onSelected: (sel) => lc.setFilters(
                                typeFilter:
                                    sel ? TransactionType.expense : null,
                                clearTypeFilter: !sel,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilterChip(
                              label: const Text('Income'),
                              selected: lc.typeFilter == TransactionType.income,
                              onSelected: (sel) => lc.setFilters(
                                typeFilter: sel ? TransactionType.income : null,
                                clearTypeFilter: !sel,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilterChip(
                              label: Text('Suspicious (${lc.suspiciousCount})'),
                              selected: lc.suspiciousOnly,
                              onSelected: (sel) =>
                                  lc.setFilters(suspiciousOnly: sel),
                            ),
                            const SizedBox(width: 8),
                            ActionChip(
                              avatar: const Icon(Icons.date_range, size: 16),
                              label: Text(
                                lc.dateRange == null
                                    ? 'Date Range'
                                    : '${DateFormat('MM/dd').format(lc.dateRange!.start)}-${DateFormat('MM/dd').format(lc.dateRange!.end)}',
                              ),
                              onPressed: _pickDateRange,
                            ),
                            if (lc.typeFilter != null ||
                                lc.categoryFilter != null ||
                                lc.suspiciousOnly ||
                                lc.dateRange != null ||
                                lc.searchQuery.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () {
                                  _searchController.clear();
                                  lc.clearAllFilters();
                                },
                                child: const Text('Reset'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              if (rows.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No ledger entries match the current view.\nTap + Expense or + Income below to add one.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: rows.length + 1,
                  itemBuilder: (context, index) {
                    if (index == rows.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 16,
                        ),
                        child: Column(
                          children: [
                            Text(
                              'Showing ${slice.entries.length} of ${slice.totalMatchingCount} matching entries',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (slice.hasMore) ...[
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                key: const ValueKey('load_more_btn'),
                                onPressed: lc.loadMoreWindow,
                                icon: const Icon(Icons.expand_more),
                                label: const Text('Load older entries'),
                              ),
                            ],
                          ],
                        ),
                      );
                    }

                    final row = rows[index];
                    if (row is _DayHeaderRow) {
                      final dt = MoneyFormatter.dateTimeFromDayKey(row.dayKey);
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _dayFmt.format(dt),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: cs.onSurfaceVariant,
                                  ),
                            ),
                            Text(
                              MoneyFormatter.formatCents(
                                row.netCents,
                                settings.currencySymbol,
                                plusOnPositive: true,
                              ),
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: row.netCents >= 0
                                        ? Colors.green.shade700
                                        : Colors.red.shade700,
                                  ),
                            ),
                          ],
                        ),
                      );
                    }

                    final entry = (row as _EntryRow).entry;
                    return LedgerEntryTile(
                      entry: entry,
                      currencySymbol: settings.currencySymbol,
                      onTap: () => _openEditor(existing: entry),
                      onDelete: () => _deleteWithUndo(entry),
                    );
                  },
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('add_expense_btn'),
                    onPressed: () =>
                        _openEditor(initialType: TransactionType.expense),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.red.shade700,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    icon: const Icon(Icons.remove),
                    label: const Text('Add Expense'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('add_income_btn'),
                    onPressed: () =>
                        _openEditor(initialType: TransactionType.income),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('Add Income'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
