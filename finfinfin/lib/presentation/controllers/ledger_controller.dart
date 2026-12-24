import 'package:flutter/material.dart';

import '../../core/formatters/money_formatter.dart';
import '../../data/storage/file_ledger_repository.dart';
import '../../data/transfer/ledger_import_export.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/ledger_entry.dart';
import '../../domain/models/ledger_summary.dart';
import '../../domain/repositories/ledger_repository.dart';
import '../../domain/services/ledger_engine.dart';
import '../../domain/services/ledger_merge_engine.dart';
import 'settings_controller.dart';

class LedgerController extends ChangeNotifier {
  final LedgerEngine engine;
  final LedgerRepository repository;
  final SettingsController settingsController;
  VoidCallback? onLocalMutationBroadcast;

  bool _isLoading = true;
  String? _loadError;

  // Lazy windowed viewer state
  final int initialWindowDays;
  final int minWindowEntries;
  int _extraLoadedCount = 0;

  // Filters
  TransactionType? _typeFilter;
  String? _categoryFilter;
  bool _suspiciousOnly = false;
  DateTimeRange? _dateRange;
  String _searchQuery = '';

  WindowSlice _currentSlice = const WindowSlice(
    entries: <LedgerEntry>[],
    hasMore: false,
    totalMatchingCount: 0,
    totalActiveCount: 0,
  );

  LedgerController({
    required this.engine,
    required this.repository,
    required this.settingsController,
    this.initialWindowDays = 7,
    this.minWindowEntries = 30,
  });

  bool get isLoading => _isLoading;
  String? get loadError => _loadError;
  WindowSlice get currentSlice => _currentSlice;
  TransactionType? get typeFilter => _typeFilter;
  String? get categoryFilter => _categoryFilter;
  bool get suspiciousOnly => _suspiciousOnly;
  DateTimeRange? get dateRange => _dateRange;
  String get searchQuery => _searchQuery;

  int get totalBalanceCents => engine.totalBalanceCents;
  int get suspiciousCount => engine.suspiciousCount;
  int get activeEntryCount => engine.activeEntryCount;

  AppSettings get _settings => settingsController.settings;

  Future<void> initialize() async {
    _isLoading = true;
    _loadError = null;
    notifyListeners();

    try {
      final loaded = await repository.loadAll();
      engine.loadAll(loaded);
      _refreshSlice();
    } catch (e) {
      _loadError = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Refreshes the active windowed slice (e.g. after remote LAN sync merges).
  void refreshFromEngine() {
    _refreshSlice();
    notifyListeners();
  }

  void loadMoreWindow({int stepCount = 60}) {
    if (!_currentSlice.hasMore) return;
    _extraLoadedCount += stepCount;
    _refreshSlice();
    notifyListeners();
  }

  void setFilters({
    TransactionType? typeFilter,
    bool clearTypeFilter = false,
    String? categoryFilter,
    bool clearCategoryFilter = false,
    bool? suspiciousOnly,
    DateTimeRange? dateRange,
    bool clearDateRange = false,
    String? searchQuery,
  }) {
    _typeFilter = clearTypeFilter ? null : (typeFilter ?? _typeFilter);
    _categoryFilter =
        clearCategoryFilter ? null : (categoryFilter ?? _categoryFilter);
    _suspiciousOnly = suspiciousOnly ?? _suspiciousOnly;
    _dateRange = clearDateRange ? null : (dateRange ?? _dateRange);
    _searchQuery = searchQuery ?? _searchQuery;
    _extraLoadedCount = 0;
    _refreshSlice();
    notifyListeners();
  }

  void clearAllFilters() {
    _typeFilter = null;
    _categoryFilter = null;
    _suspiciousOnly = false;
    _dateRange = null;
    _searchQuery = '';
    _extraLoadedCount = 0;
    _refreshSlice();
    notifyListeners();
  }

  Future<LedgerEntry> addEntry({
    required int amountCents,
    required TransactionType type,
    required String category,
    String note = '',
    DateTime? occurredAt,
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final occurredMs = (occurredAt?.toUtc().millisecondsSinceEpoch) ?? now;
    final entry = LedgerEntry(
      id: FastUuidGenerator.nextV4(),
      amountCents: amountCents,
      type: type,
      category: category,
      note: note.trim(),
      occurredAtMillis: occurredMs,
      updatedAtMillis: now,
      authorId: _settings.nodeId,
      authorName: _settings.nodeName,
      clock: <String, int>{_settings.nodeId: 1},
    );

    final changed = engine.upsertLocalEntry(entry);
    await _persistChanges(changed);
    _refreshSlice();
    notifyListeners();
    onLocalMutationBroadcast?.call();
    return engine.getById(entry.id) ?? entry;
  }

  Future<LedgerEntry?> editEntry(
    LedgerEntry original, {
    required int amountCents,
    required TransactionType type,
    required String category,
    required String note,
    required int occurredAtMillis,
    bool clearSuspicion = false,
  }) async {
    final latest = engine.getById(original.id) ?? original;
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;

    final updated = latest.copyWith(
      amountCents: amountCents,
      type: type,
      category: category,
      note: note.trim(),
      occurredAtMillis: occurredAtMillis,
      updatedAtMillis: now,
      authorId: _settings.nodeId,
      authorName: _settings.nodeName,
      isSuspicious: clearSuspicion ? false : latest.isSuspicious,
      isSuspicionAcknowledged: clearSuspicion,
      clearSuspicionReason: clearSuspicion,
      clearCollidingEntryId: clearSuspicion,
      clearConflictSnapshot: clearSuspicion,
      clock: LedgerMergeEngine.incrementClock(latest.clock, _settings.nodeId),
    );

    final changed = engine.upsertLocalEntry(updated);
    await _persistChanges(changed);
    _refreshSlice();
    notifyListeners();
    onLocalMutationBroadcast?.call();
    return engine.getById(updated.id);
  }

  Future<LedgerEntry?> deleteEntry(LedgerEntry entry) async {
    final latest = engine.getById(entry.id) ?? entry;
    if (latest.isDeleted) return latest;
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final tombstone = latest.copyWith(
      isDeleted: true,
      isSuspicious: false,
      clearSuspicionReason: true,
      clearCollidingEntryId: true,
      clearConflictSnapshot: true,
      updatedAtMillis: now,
      authorId: _settings.nodeId,
      authorName: _settings.nodeName,
      clock: LedgerMergeEngine.incrementClock(latest.clock, _settings.nodeId),
    );
    final changed = engine.upsertLocalEntry(tombstone);
    await _persistChanges(changed);
    _refreshSlice();
    notifyListeners();
    onLocalMutationBroadcast?.call();
    return tombstone;
  }

  Future<void> restoreEntry(LedgerEntry tombstone) async {
    final latest = engine.getById(tombstone.id) ?? tombstone;
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final restored = latest.copyWith(
      isDeleted: false,
      updatedAtMillis: now,
      authorId: _settings.nodeId,
      authorName: _settings.nodeName,
      clock: LedgerMergeEngine.incrementClock(latest.clock, _settings.nodeId),
    );
    final changed = engine.upsertLocalEntry(restored);
    await _persistChanges(changed);
    _refreshSlice();
    notifyListeners();
    onLocalMutationBroadcast?.call();
  }

  Future<void> acknowledgeSuspicion(
    String entryId, {
    bool acknowledgePartner = true,
  }) async {
    final changed = engine.acknowledgeSuspicion(
      entryId,
      localNodeId: _settings.nodeId,
      localNodeName: _settings.nodeName,
      acknowledgePartner: acknowledgePartner,
    );
    if (changed.isEmpty) return;
    await _persistChanges(changed);
    _refreshSlice();
    notifyListeners();
    onLocalMutationBroadcast?.call();
  }

  Future<void> applyConflictSnapshot(LedgerEntry entry) async {
    final snap = entry.conflictSnapshot;
    if (snap == null) return;
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final resolved = entry.copyWith(
      amountCents: snap.amountCents,
      type: snap.type,
      category: snap.category,
      note: snap.note,
      occurredAtMillis: snap.occurredAtMillis,
      isDeleted: snap.isDeleted,
      isSuspicious: false,
      isSuspicionAcknowledged: true,
      clearSuspicionReason: true,
      clearCollidingEntryId: true,
      clearConflictSnapshot: true,
      updatedAtMillis: now,
      authorId: _settings.nodeId,
      authorName: _settings.nodeName,
      clock: LedgerMergeEngine.incrementClock(entry.clock, _settings.nodeId),
    );
    final changed = engine.upsertLocalEntry(resolved);
    await _persistChanges(changed);
    _refreshSlice();
    notifyListeners();
    onLocalMutationBroadcast?.call();
  }

  Future<ImportParseResult> importFromJsonString(
    String rawJson, {
    required bool mergeInsteadOfReplace,
  }) async {
    final parsed = await LedgerImportExport.parseJsonImportAsync(
      rawJson,
      fallbackAuthorId: _settings.nodeId,
      fallbackAuthorName: _settings.nodeName,
    );

    if (mergeInsteadOfReplace) {
      final result = engine.mergeEntries(parsed.entries);
      if (result.changedEntries.isNotEmpty) {
        await _persistChanges(result.changedEntries);
      }
    } else {
      engine.loadAll(parsed.entries);
      await repository.replaceAll(engine.allEntries);
    }

    await settingsController.mergeCategories(
      expenseCategories: parsed.discoveredExpenseCategories,
      incomeCategories: parsed.discoveredIncomeCategories,
    );

    _extraLoadedCount = 0;
    _refreshSlice();
    notifyListeners();
    onLocalMutationBroadcast?.call();
    return parsed;
  }

  Future<void> resetAllData() async {
    engine.loadAll(const <LedgerEntry>[]);
    await repository.replaceAll(const <LedgerEntry>[]);
    _extraLoadedCount = 0;
    _refreshSlice();
    notifyListeners();
    onLocalMutationBroadcast?.call();
  }

  Future<void> moveStorageDirectory(String newPath) async {
    await repository.moveStorageDirectory(newPath, engine.allEntries);
    await settingsController.updateCustomDbPath(newPath);
  }

  List<LedgerEntry> suspiciousEntries() {
    return engine.activeEntriesDesc
        .where((e) => e.isSuspicious)
        .toList(growable: false);
  }

  AnalyticsSnapshot computeAnalytics({
    DateTimeRange? range,
    AnalyticsGrouping grouping = AnalyticsGrouping.day,
  }) {
    return engine.computeAnalytics(range: range, grouping: grouping);
  }

  Map<String, int> currentMonthCategorySpend() {
    final now = DateTime.now();
    return engine.expenseByCategoryForMonth(now.year * 100 + now.month);
  }

  MonthSummary? currentMonthSummary() {
    final now = DateTime.now();
    return engine.monthSummaries[now.year * 100 + now.month];
  }

  Future<void> _persistChanges(List<LedgerEntry> changed) async {
    await repository.appendMutations(changed);
    final repo = repository;
    if (repo is FileLedgerRepository) {
      await repo.compactIfNeeded(engine.allEntries);
    }
  }

  void _refreshSlice() {
    _currentSlice = engine.queryWindow(
      windowDays: initialWindowDays,
      minEntries: minWindowEntries,
      extraLoadedCount: _extraLoadedCount,
      typeFilter: _typeFilter,
      categoryFilter: _categoryFilter,
      suspiciousOnly: _suspiciousOnly,
      dateRange: _dateRange,
      searchQuery: _searchQuery,
    );
  }
}
