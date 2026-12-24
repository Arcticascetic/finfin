import 'package:flutter/material.dart';

import '../../core/formatters/money_formatter.dart';
import '../models/ledger_entry.dart';
import '../models/ledger_summary.dart';
import 'ledger_merge_engine.dart';

class MergeBatchResult {
  final List<LedgerEntry> changedEntries;
  final int newlyFlaggedSuspiciousCount;

  const MergeBatchResult({
    required this.changedEntries,
    required this.newlyFlaggedSuspiciousCount,
  });
}

/// High-performance in-memory ledger index and discrepancy engine.
///
/// Designed for sub-second operations over 100,000+ entries:
/// - O(1) lookup by ID ([_byId])
/// - O(1) millisecond-collision lookup ([_activeIdsByMillis])
/// - O(1) incremental [totalBalanceCents], [monthSummaries], [categoryCounts],
///   [suspiciousCount], and [stateDigest] (64-bit XOR of entry hashes)
/// - O(log N + K) chronological window slicing & date-range analytics
class LedgerEngine {
  final Map<String, LedgerEntry> _byId = <String, LedgerEntry>{};
  final List<LedgerEntry> _activeChronological = <LedgerEntry>[];
  // Stores String (1 entry at ms) or List<String> (2+ colliding entries at ms)
  // to avoid allocating 100,000 List objects in the common non-colliding case.
  final Map<int, Object> _activeIdsByMillis = <int, Object>{};
  final Map<int, MonthSummary> _monthSummaries = <int, MonthSummary>{};
  final Map<String, int> _categoryCounts = <String, int>{};

  int _totalBalanceCents = 0;
  int _suspiciousCount = 0;
  int _stateDigest = 0;
  int _localSeqCounter = 0;

  int get totalEntryCount => _byId.length;
  int get activeEntryCount => _activeChronological.length;
  int get totalBalanceCents => _totalBalanceCents;
  int get suspiciousCount => _suspiciousCount;
  int get stateDigest => _stateDigest;
  int get currentSeq => _localSeqCounter;

  Map<int, MonthSummary> get monthSummaries => Map.unmodifiable(_monthSummaries);
  List<LedgerEntry> get activeEntriesDesc =>
      List<LedgerEntry>.unmodifiable(_activeChronological);
  Iterable<LedgerEntry> get allEntries => _byId.values;

  LedgerEntry? getById(String id) => _byId[id];

  bool isCategoryInUse(String category, TransactionType type) {
    return (_categoryCounts[_catKey(category, type)] ?? 0) > 0;
  }

  static String _catKey(String category, TransactionType type) =>
      '${type.index}:$category';

  static int _compareDesc(LedgerEntry a, LedgerEntry b) {
    final cmp = b.occurredAtMillis.compareTo(a.occurredAtMillis);
    if (cmp != 0) return cmp;
    return a.id.compareTo(b.id);
  }

  /// Bulk loads a full list of entries (from disk snapshot or replace-import)
  /// in O(N log N) without per-item list-shift overhead.
  void loadAll(Iterable<LedgerEntry> entries) {
    _byId.clear();
    _activeChronological.clear();
    _activeIdsByMillis.clear();
    _monthSummaries.clear();
    _categoryCounts.clear();
    _totalBalanceCents = 0;
    _suspiciousCount = 0;
    _stateDigest = 0;
    _localSeqCounter = 0;

    final Set<int> collidingMillis = <int>{};

    for (final entry in entries) {
      entry.localSeq = ++_localSeqCounter;
      _byId[entry.id] = entry;
      _stateDigest ^= entry.versionHash;

      if (!entry.isDeleted) {
        if (entry.isSuspicious) _suspiciousCount++;
        _activeChronological.add(entry);
        _addActiveStats(entry);
        final existingIdOrList = _activeIdsByMillis[entry.occurredAtMillis];
        if (existingIdOrList == null) {
          _activeIdsByMillis[entry.occurredAtMillis] = entry.id;
        } else if (existingIdOrList is String) {
          _activeIdsByMillis[entry.occurredAtMillis] = <String>[
            existingIdOrList,
            entry.id,
          ];
          collidingMillis.add(entry.occurredAtMillis);
        } else {
          (existingIdOrList as List<String>).add(entry.id);
          collidingMillis.add(entry.occurredAtMillis);
        }
      }
    }

    _activeChronological.sort(_compareDesc);

    if (collidingMillis.isNotEmpty) {
      for (final ms in collidingMillis) {
        _reconcileTimestampCollision(ms, recordChanged: null);
      }
    }
  }

  /// Inserts or updates a single local entry and returns all entries mutated
  /// (including any peer collision entry whose suspicious flag updated).
  List<LedgerEntry> upsertLocalEntry(LedgerEntry rawEntry) {
    final existing = _byId[rawEntry.id];
    final seq = ++_localSeqCounter;
    final entry = rawEntry.copyWith(localSeq: seq);
    final List<LedgerEntry> changed = <LedgerEntry>[entry];

    final Set<int> touchedTimestamps = <int>{entry.occurredAtMillis};
    if (existing != null) {
      touchedTimestamps.add(existing.occurredAtMillis);
    }

    _putIndexed(
      existing: existing,
      next: entry,
      maintainChronoList: true,
    );

    final Set<LedgerEntry> extraChanged = <LedgerEntry>{};
    for (final ms in touchedTimestamps) {
      _reconcileTimestampCollision(ms, recordChanged: extraChanged);
    }

    for (final e in extraChanged) {
      if (e.id != entry.id) {
        changed.add(e);
      } else {
        changed[0] = e;
      }
    }
    return changed;
  }

  /// Merges a batch of entries from a remote peer or file import.
  /// Handles both same-ID causal/conflicting updates and millisecond collisions
  /// across distinct IDs in < 1 second even for 100,000 entries.
  MergeBatchResult mergeEntries(Iterable<LedgerEntry> incoming) {
    final Map<String, LedgerEntry> changedById = <String, LedgerEntry>{};
    final Set<int> touchedTimestamps = <int>{};
    int newlyFlaggedSuspicious = 0;

    // Count items first? We can collect updates and switch between incremental
    // binary-search maintenance (<= 32 changes) and single bulk sort (> 32).
    final List<_PendingReplace> pending = <_PendingReplace>[];

    for (final remote in incoming) {
      final local = _byId[remote.id];
      if (local == null) {
        remote.localSeq = ++_localSeqCounter;
        pending.add(_PendingReplace(existing: null, next: remote));
        changedById[remote.id] = remote;
        if (!remote.isDeleted) {
          touchedTimestamps.add(remote.occurredAtMillis);
        }
        if (remote.isSuspicious) {
          newlyFlaggedSuspicious++;
        }
      } else {
        final outcome = LedgerMergeEngine.mergeSameId(local, remote);
        if (outcome.changed) {
          final updated = outcome.winner;
          updated.localSeq = ++_localSeqCounter;
          pending.add(_PendingReplace(existing: local, next: updated));
          changedById[updated.id] = updated;
          touchedTimestamps.add(local.occurredAtMillis);
          touchedTimestamps.add(updated.occurredAtMillis);
          if (outcome.detectedConflict && !local.isSuspicious) {
            newlyFlaggedSuspicious++;
          }
        }
      }
    }

    if (pending.isEmpty) {
      return const MergeBatchResult(
        changedEntries: <LedgerEntry>[],
        newlyFlaggedSuspiciousCount: 0,
      );
    }

    final bool bulkRebuild = pending.length > 32;
    for (final p in pending) {
      _putIndexed(
        existing: p.existing,
        next: p.next,
        maintainChronoList: !bulkRebuild,
      );
    }

    if (bulkRebuild) {
      _rebuildChronologicalList();
    }

    final Set<LedgerEntry> collisionChanged = <LedgerEntry>{};
    for (final ms in touchedTimestamps) {
      final flagged = _reconcileTimestampCollision(
        ms,
        recordChanged: collisionChanged,
      );
      newlyFlaggedSuspicious += flagged;
    }

    for (final e in collisionChanged) {
      changedById[e.id] = e;
    }

    return MergeBatchResult(
      changedEntries: changedById.values.toList(growable: false),
      newlyFlaggedSuspiciousCount: newlyFlaggedSuspicious,
    );
  }

  /// Returns entries whose [LedgerEntry.localSeq] is strictly greater than [sinceSeq],
  /// ordered ascending by [localSeq].
  List<LedgerEntry> entriesSinceSeq(int sinceSeq, {int? limit}) {
    final List<LedgerEntry> delta = <LedgerEntry>[];
    for (final e in _byId.values) {
      if (e.localSeq > sinceSeq) {
        delta.add(e);
      }
    }
    delta.sort((a, b) => a.localSeq.compareTo(b.localSeq));
    if (limit != null && delta.length > limit) {
      return delta.sublist(0, limit);
    }
    return delta;
  }

  /// Clears suspicious flags on [entryId] (and optionally its colliding partner
  /// if [acknowledgePartner] is true) and increments the local version vector
  /// so the resolution propagates cleanly to all peers.
  List<LedgerEntry> acknowledgeSuspicion(
    String entryId, {
    required String localNodeId,
    required String localNodeName,
    bool acknowledgePartner = false,
  }) {
    final target = _byId[entryId];
    if (target == null) return const <LedgerEntry>[];

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final List<LedgerEntry> updated = <LedgerEntry>[];

    LedgerEntry clearOne(LedgerEntry e) {
      return e.copyWith(
        isSuspicious: false,
        isSuspicionAcknowledged: true,
        clearSuspicionReason: true,
        clearCollidingEntryId: true,
        clearConflictSnapshot: true,
        updatedAtMillis: now,
        authorId: localNodeId,
        authorName: localNodeName,
        clock: LedgerMergeEngine.incrementClock(e.clock, localNodeId),
        localSeq: ++_localSeqCounter,
      );
    }

    final clearedTarget = clearOne(target);
    _putIndexed(
      existing: target,
      next: clearedTarget,
      maintainChronoList: true,
    );
    updated.add(clearedTarget);

    if (acknowledgePartner && target.collidingEntryId != null) {
      final partner = _byId[target.collidingEntryId!];
      if (partner != null && !partner.isDeleted) {
        final clearedPartner = clearOne(partner);
        _putIndexed(
          existing: partner,
          next: clearedPartner,
          maintainChronoList: true,
        );
        updated.add(clearedPartner);
      }
    }

    return updated;
  }

  /// Queries a fast windowed slice of active entries for the lazy GUI viewer.
  ///
  /// When no explicit [dateRange] or [searchQuery] or [categoryFilter] is active,
  /// only the most recent [windowDays] (at least [minEntries] items, expanded by
  /// [extraLoadedCount] as the user scrolls) are materialized.
  WindowSlice queryWindow({
    int windowDays = 7,
    int minEntries = 30,
    int extraLoadedCount = 0,
    TransactionType? typeFilter,
    String? categoryFilter,
    bool suspiciousOnly = false,
    DateTimeRange? dateRange,
    String searchQuery = '',
  }) {
    final int totalActive = _activeChronological.length;
    if (totalActive == 0) {
      return const WindowSlice(
        entries: <LedgerEntry>[],
        hasMore: false,
        totalMatchingCount: 0,
        totalActiveCount: 0,
      );
    }

    int startIdx = 0;
    int endIdx = totalActive;

    if (dateRange != null) {
      final int startMs = DateTime(
        dateRange.start.year,
        dateRange.start.month,
        dateRange.start.day,
      ).toUtc().millisecondsSinceEpoch;
      final int endMs = DateTime(
        dateRange.end.year,
        dateRange.end.month,
        dateRange.end.day,
        23,
        59,
        59,
        999,
      ).toUtc().millisecondsSinceEpoch;
      startIdx = _firstIndexAtOrBelow(endMs);
      endIdx = _firstIndexBelow(startMs);
    }

    final bool hasAttributeFilter = typeFilter != null ||
        (categoryFilter != null && categoryFilter.isNotEmpty) ||
        suspiciousOnly ||
        searchQuery.trim().isNotEmpty;

    final String q = searchQuery.trim().toLowerCase();

    if (!hasAttributeFilter && dateRange == null) {
      // Default fast recent window: last `windowDays` behind latest entry,
      // at least `minEntries`, plus `extraLoadedCount` from infinite scroll.
      final int latestMs = _activeChronological.first.occurredAtMillis;
      final int cutoffMs = latestMs - windowDays * Duration.millisecondsPerDay;
      final int daysCutoffIdx = _firstIndexBelow(cutoffMs);
      int targetCount = daysCutoffIdx < minEntries ? minEntries : daysCutoffIdx;
      targetCount += extraLoadedCount;
      if (targetCount > totalActive) targetCount = totalActive;

      return WindowSlice(
        entries: _activeChronological.sublist(0, targetCount),
        hasMore: targetCount < totalActive,
        totalMatchingCount: totalActive,
        totalActiveCount: totalActive,
      );
    }

    // Filtered path: stream from [startIdx, endIdx) with lazy cap when no
    // dateRange/search requires full count, or bounded scan for responsiveness.
    final int targetLimit = dateRange != null
        ? (minEntries + extraLoadedCount + 200)
        : (minEntries + extraLoadedCount);

    final List<LedgerEntry> matched = <LedgerEntry>[];
    int totalMatched = 0;

    for (int i = startIdx; i < endIdx; i++) {
      final e = _activeChronological[i];
      if (typeFilter != null && e.type != typeFilter) continue;
      if (categoryFilter != null &&
          categoryFilter.isNotEmpty &&
          e.category != categoryFilter) {
        continue;
      }
      if (suspiciousOnly && !e.isSuspicious) continue;
      if (q.isNotEmpty) {
        final catMatch = e.category.toLowerCase().contains(q);
        final noteMatch = e.note.toLowerCase().contains(q);
        final authorMatch = e.authorName.toLowerCase().contains(q);
        if (!catMatch && !noteMatch && !authorMatch) continue;
      }
      totalMatched++;
      if (matched.length < targetLimit) {
        matched.add(e);
      }
    }

    return WindowSlice(
      entries: matched,
      hasMore: matched.length < totalMatched,
      totalMatchingCount: totalMatched,
      totalActiveCount: totalActive,
    );
  }

  /// Computes chart/analytics aggregates over [range] using binary search for
  /// O(log N + K) slicing and downsamples wealth points to <= 240 points.
  AnalyticsSnapshot computeAnalytics({
    DateTimeRange? range,
    AnalyticsGrouping grouping = AnalyticsGrouping.day,
    int maxWealthPoints = 240,
  }) {
    if (_activeChronological.isEmpty) {
      return const AnalyticsSnapshot(
        entryCount: 0,
        totalIncomeCents: 0,
        totalExpenseCents: 0,
        expenseByCategoryCents: <String, int>{},
        expenseBuckets: <TimeCategoryBucket>[],
        wealthPoints: <WealthPoint>[],
      );
    }

    int startIdx = 0;
    int endIdx = _activeChronological.length;

    if (range != null) {
      final int startMs = DateTime(
        range.start.year,
        range.start.month,
        range.start.day,
      ).toUtc().millisecondsSinceEpoch;
      final int endMs = DateTime(
        range.end.year,
        range.end.month,
        range.end.day,
        23,
        59,
        59,
        999,
      ).toUtc().millisecondsSinceEpoch;
      startIdx = _firstIndexAtOrBelow(endMs);
      endIdx = _firstIndexBelow(startMs);
    }

    final int count = endIdx - startIdx;
    if (count <= 0) {
      return const AnalyticsSnapshot(
        entryCount: 0,
        totalIncomeCents: 0,
        totalExpenseCents: 0,
        expenseByCategoryCents: <String, int>{},
        expenseBuckets: <TimeCategoryBucket>[],
        wealthPoints: <WealthPoint>[],
      );
    }

    int totalIncomeCents = 0;
    int totalExpenseCents = 0;
    final Map<String, int> expenseByCategory = <String, int>{};
    final Map<int, Map<String, int>> bucketMap = <int, Map<String, int>>{};
    final Map<int, int> bucketTotals = <int, int>{};

    // Walk chronologically (oldest -> newest) so cumulative wealth is accurate.
    final int sampleStride =
        count <= maxWealthPoints ? 1 : (count / maxWealthPoints).ceil();
    final List<WealthPoint> wealthPoints = <WealthPoint>[
      WealthPoint(
        xIndex: 0,
        timestampMillis: _activeChronological[endIdx - 1].occurredAtMillis,
        balanceDollars: 0,
      ),
    ];
    int runningBalanceCents = 0;
    int processed = 0;

    for (int i = endIdx - 1; i >= startIdx; i--) {
      final e = _activeChronological[i];
      processed++;

      if (e.type == TransactionType.income) {
        totalIncomeCents += e.amountCents;
        runningBalanceCents += e.amountCents;
      } else {
        totalExpenseCents += e.amountCents;
        runningBalanceCents -= e.amountCents;
        expenseByCategory[e.category] =
            (expenseByCategory[e.category] ?? 0) + e.amountCents;

        final int bKey = _bucketKeyFor(e.occurredAtMillis, grouping);
        final catMap = bucketMap.putIfAbsent(bKey, () => <String, int>{});
        catMap[e.category] = (catMap[e.category] ?? 0) + e.amountCents;
        bucketTotals[bKey] = (bucketTotals[bKey] ?? 0) + e.amountCents;
      }

      if (processed % sampleStride == 0 || i == startIdx) {
        wealthPoints.add(
          WealthPoint(
            xIndex: wealthPoints.length.toDouble(),
            timestampMillis: e.occurredAtMillis,
            balanceDollars: runningBalanceCents / 100.0,
          ),
        );
      }
    }

    final sortedKeys = bucketMap.keys.toList()..sort();
    final List<TimeCategoryBucket> buckets = sortedKeys
        .map(
          (k) => TimeCategoryBucket(
            bucketKey: k,
            label: _bucketLabelFor(k, grouping),
            expenseByCategoryCents: bucketMap[k]!,
            totalExpenseCents: bucketTotals[k] ?? 0,
          ),
        )
        .toList(growable: false);

    return AnalyticsSnapshot(
      entryCount: count,
      totalIncomeCents: totalIncomeCents,
      totalExpenseCents: totalExpenseCents,
      expenseByCategoryCents: expenseByCategory,
      expenseBuckets: buckets,
      wealthPoints: wealthPoints,
    );
  }

  /// Returns spending cents per category for the given [monthKey] (`yyyyMM`).
  Map<String, int> expenseByCategoryForMonth(int monthKey) {
    final int year = monthKey ~/ 100;
    final int month = monthKey % 100;
    final int startMs = DateTime(year, month, 1).toUtc().millisecondsSinceEpoch;
    final int endMs = DateTime(year, month + 1, 0, 23, 59, 59, 999)
        .toUtc()
        .millisecondsSinceEpoch;
    final int startIdx = _firstIndexAtOrBelow(endMs);
    final int endIdx = _firstIndexBelow(startMs);
    final Map<String, int> totals = <String, int>{};
    for (int i = startIdx; i < endIdx; i++) {
      final e = _activeChronological[i];
      if (e.type == TransactionType.expense) {
        totals[e.category] = (totals[e.category] ?? 0) + e.amountCents;
      }
    }
    return totals;
  }

  // --- Internal index maintenance ---

  void _putIndexed({
    required LedgerEntry? existing,
    required LedgerEntry next,
    required bool maintainChronoList,
  }) {
    if (existing != null) {
      _stateDigest ^= existing.versionHash;
      if (!existing.isDeleted) {
        if (existing.isSuspicious) _suspiciousCount--;
        _removeActiveStats(existing);
        _removeMillisIndex(existing);
        if (maintainChronoList) {
          _removeFromChrono(existing);
        }
      }
    }

    _byId[next.id] = next;
    _stateDigest ^= next.versionHash;
    if (!next.isDeleted) {
      if (next.isSuspicious) _suspiciousCount++;
      _addActiveStats(next);
      _addMillisIndex(next);
      if (maintainChronoList) {
        _insertIntoChrono(next);
      }
    }
  }

  void _addActiveStats(LedgerEntry e) {
    _totalBalanceCents += e.signedCents;
    final mKey = e.monthKey;
    final current = _monthSummaries[mKey] ??
        MonthSummary(
          monthKey: mKey,
          incomeCents: 0,
          expenseCents: 0,
          count: 0,
        );
    _monthSummaries[mKey] = current.add(e);
    final cKey = _catKey(e.category, e.type);
    _categoryCounts[cKey] = (_categoryCounts[cKey] ?? 0) + 1;
  }

  void _removeActiveStats(LedgerEntry e) {
    _totalBalanceCents -= e.signedCents;
    final mKey = e.monthKey;
    final current = _monthSummaries[mKey];
    if (current != null) {
      final updated = current.remove(e);
      if (updated.count == 0) {
        _monthSummaries.remove(mKey);
      } else {
        _monthSummaries[mKey] = updated;
      }
    }
    final cKey = _catKey(e.category, e.type);
    final count = _categoryCounts[cKey] ?? 0;
    if (count <= 1) {
      _categoryCounts.remove(cKey);
    } else {
      _categoryCounts[cKey] = count - 1;
    }
  }

  void _addMillisIndex(LedgerEntry e) {
    final existing = _activeIdsByMillis[e.occurredAtMillis];
    if (existing == null) {
      _activeIdsByMillis[e.occurredAtMillis] = e.id;
    } else if (existing is String) {
      _activeIdsByMillis[e.occurredAtMillis] = <String>[existing, e.id];
    } else {
      (existing as List<String>).add(e.id);
    }
  }

  void _removeMillisIndex(LedgerEntry e) {
    final existing = _activeIdsByMillis[e.occurredAtMillis];
    if (existing == null) return;
    if (existing is String) {
      if (existing == e.id) {
        _activeIdsByMillis.remove(e.occurredAtMillis);
      }
    } else {
      final list = existing as List<String>;
      list.remove(e.id);
      if (list.isEmpty) {
        _activeIdsByMillis.remove(e.occurredAtMillis);
      } else if (list.length == 1) {
        _activeIdsByMillis[e.occurredAtMillis] = list.first;
      }
    }
  }

  void _replaceCollisionEntryInPlace(LedgerEntry existing, LedgerEntry next) {
    _stateDigest ^= existing.versionHash;
    _stateDigest ^= next.versionHash;
    if (existing.isSuspicious) _suspiciousCount--;
    if (next.isSuspicious) _suspiciousCount++;
    _byId[next.id] = next;

    int low = 0;
    int high = _activeChronological.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      final cmp = _compareDesc(_activeChronological[mid], existing);
      if (cmp < 0) {
        low = mid + 1;
      } else if (cmp > 0) {
        high = mid;
      } else {
        _activeChronological[mid] = next;
        return;
      }
    }
  }

  void _rebuildChronologicalList() {
    _activeChronological.clear();
    for (final e in _byId.values) {
      if (!e.isDeleted) {
        _activeChronological.add(e);
      }
    }
    _activeChronological.sort(_compareDesc);
  }

  void _insertIntoChrono(LedgerEntry e) {
    int low = 0;
    int high = _activeChronological.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_compareDesc(_activeChronological[mid], e) < 0) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    _activeChronological.insert(low, e);
  }

  void _removeFromChrono(LedgerEntry e) {
    int low = 0;
    int high = _activeChronological.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      final cmp = _compareDesc(_activeChronological[mid], e);
      if (cmp < 0) {
        low = mid + 1;
      } else if (cmp > 0) {
        high = mid;
      } else {
        _activeChronological.removeAt(mid);
        return;
      }
    }
    // Fallback if occurredAtMillis changed unexpectedly
    _activeChronological.removeWhere((item) => item.id == e.id);
  }

  /// First index in descending [_activeChronological] with `occurredAtMillis <= targetMs`.
  int _firstIndexAtOrBelow(int targetMs) {
    int low = 0;
    int high = _activeChronological.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_activeChronological[mid].occurredAtMillis > targetMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  /// First index in descending [_activeChronological] with `occurredAtMillis < targetMs`.
  int _firstIndexBelow(int targetMs) {
    int low = 0;
    int high = _activeChronological.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_activeChronological[mid].occurredAtMillis >= targetMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  /// Checks active entries sharing [occurredAtMillis].
  ///
  /// - If 2+ active entries share the exact millisecond, every unacknowledged
  ///   entry at that millisecond is marked `isSuspicious = true` with a
  ///   deterministic partner ID (`collidingEntryId`) and clear [suspicionReason].
  /// - If <= 1 active entry remains at that millisecond (e.g., duplicate deleted),
  ///   any collision-only suspicion is automatically cleared.
  int _reconcileTimestampCollision(
    int occurredAtMillis, {
    Set<LedgerEntry>? recordChanged,
  }) {
    final holder = _activeIdsByMillis[occurredAtMillis];
    if (holder == null) return 0;

    if (holder is String) {
      final single = _byId[holder];
      if (single != null &&
          single.isSuspicious &&
          single.collidingEntryId != null &&
          single.conflictSnapshot == null) {
        final cleared = single.copyWith(
          isSuspicious: false,
          clearSuspicionReason: true,
          clearCollidingEntryId: true,
          localSeq: ++_localSeqCounter,
        );
        _replaceCollisionEntryInPlace(single, cleared);
        recordChanged?.add(cleared);
      }
      return 0;
    }

    final ids = holder as List<String>;
    if (ids.isEmpty) return 0;
    if (ids.length == 1) {
      final single = _byId[ids.first];
      if (single != null &&
          single.isSuspicious &&
          single.collidingEntryId != null &&
          single.conflictSnapshot == null) {
        final cleared = single.copyWith(
          isSuspicious: false,
          clearSuspicionReason: true,
          clearCollidingEntryId: true,
          localSeq: ++_localSeqCounter,
        );
        _replaceCollisionEntryInPlace(single, cleared);
        recordChanged?.add(cleared);
      }
      return 0;
    }

    // Multiple active entries at the exact same millisecond!
    final sortedIds = List<String>.from(ids)..sort();
    int newlyFlagged = 0;

    for (final id in sortedIds) {
      final entry = _byId[id];
      if (entry == null || entry.isDeleted || entry.isSuspicionAcknowledged) {
        continue;
      }
      final partnerId = sortedIds.firstWhere((other) => other != id);
      final partner = _byId[partnerId];
      if (partner == null) continue;

      final bool sameAmountAndType =
          entry.amountCents == partner.amountCents && entry.type == partner.type;
      final String reason = sameAmountAndType
          ? 'Duplicate ${entry.type.wireName} (${MoneyFormatter.formatPlainCents(entry.amountCents)}) quoted at identical millisecond'
          : 'Discrepancy: multiple entries recorded at identical millisecond';

      // Preserve existing ConflictSnapshot reason if already in concurrent conflict.
      if (entry.conflictSnapshot != null) {
        if (entry.collidingEntryId != partnerId) {
          final updated = entry.copyWith(
            isSuspicious: true,
            collidingEntryId: partnerId,
            localSeq: ++_localSeqCounter,
          );
          _replaceCollisionEntryInPlace(entry, updated);
          recordChanged?.add(updated);
        }
        continue;
      }

      if (!entry.isSuspicious ||
          entry.collidingEntryId != partnerId ||
          entry.suspicionReason != reason) {
        final wasSuspicious = entry.isSuspicious;
        final updated = entry.copyWith(
          isSuspicious: true,
          collidingEntryId: partnerId,
          suspicionReason: reason,
          localSeq: ++_localSeqCounter,
        );
        _replaceCollisionEntryInPlace(entry, updated);
        recordChanged?.add(updated);
        if (!wasSuspicious) newlyFlagged++;
      }
    }

    return newlyFlagged;
  }

  static final int _localTzOffsetMs =
      DateTime.now().timeZoneOffset.inMilliseconds;

  static int _bucketKeyFor(int utcMillis, AnalyticsGrouping grouping) {
    switch (grouping) {
      case AnalyticsGrouping.year:
        return MoneyFormatter.dayKeyFromMillis(utcMillis) ~/ 10000;
      case AnalyticsGrouping.month:
        final int ym = MoneyFormatter.monthKeyFromMillis(utcMillis);
        return (ym ~/ 100) * 12 + ((ym % 100) - 1);
      case AnalyticsGrouping.week:
        final int localDay =
            (utcMillis + _localTzOffsetMs) ~/ Duration.millisecondsPerDay;
        // 1970-01-01 was a Thursday (weekday index 3 if Monday=0).
        final int weekdayFromMon = (localDay + 3) % 7;
        return localDay - weekdayFromMon;
      case AnalyticsGrouping.day:
        return (utcMillis + _localTzOffsetMs) ~/ Duration.millisecondsPerDay;
    }
  }

  static String _bucketLabelFor(int key, AnalyticsGrouping grouping) {
    switch (grouping) {
      case AnalyticsGrouping.year:
        return '$key';
      case AnalyticsGrouping.month:
        final year = key ~/ 12;
        final month = (key % 12) + 1;
        return '$year-${month.toString().padLeft(2, '0')}';
      case AnalyticsGrouping.week:
      case AnalyticsGrouping.day:
        final dt = DateTime.fromMillisecondsSinceEpoch(
          key * Duration.millisecondsPerDay,
          isUtc: true,
        );
        return '${dt.month}/${dt.day}';
    }
  }
}

class _PendingReplace {
  final LedgerEntry? existing;
  final LedgerEntry next;

  _PendingReplace({required this.existing, required this.next});
}
