import '../models/ledger_entry.dart';

enum ClockRelation {
  equal,
  localDominates,
  remoteDominates,
  concurrent,
}

class MergeEntryOutcome {
  final LedgerEntry winner;
  final bool changed;
  final bool detectedConflict;

  const MergeEntryOutcome({
    required this.winner,
    required this.changed,
    required this.detectedConflict,
  });
}

/// Pure, deterministic causal merge engine using per-entry version vectors.
///
/// Properties guaranteed across all peers:
/// - Commutative: merging (A, B) produces the exact same replicated fields as (B, A)
/// - Associative & Idempotent: repeated merges of the same state are no-ops
/// - Sequential edits propagate cleanly without false conflicts
/// - Concurrent conflicting edits converge deterministically and flag
///   `isSuspicious = true` while preserving the competing values in [ConflictSnapshot]
abstract final class LedgerMergeEngine {
  static ClockRelation compareClocks(Map<String, int> a, Map<String, int> b) {
    bool aGreater = false;
    bool bGreater = false;

    for (final entry in a.entries) {
      final av = entry.value;
      final bv = b[entry.key] ?? 0;
      if (av > bv) aGreater = true;
      if (bv > av) bGreater = true;
      if (aGreater && bGreater) return ClockRelation.concurrent;
    }

    for (final entry in b.entries) {
      if (a.containsKey(entry.key)) continue;
      if (entry.value > 0) bGreater = true;
      if (aGreater && bGreater) return ClockRelation.concurrent;
    }

    if (!aGreater && !bGreater) return ClockRelation.equal;
    if (aGreater) return ClockRelation.localDominates;
    return ClockRelation.remoteDominates;
  }

  static Map<String, int> mergeClocks(Map<String, int> a, Map<String, int> b) {
    final result = <String, int>{...a};
    for (final entry in b.entries) {
      final existing = result[entry.key] ?? 0;
      if (entry.value > existing) {
        result[entry.key] = entry.value;
      }
    }
    return result;
  }

  static Map<String, int> incrementClock(
    Map<String, int> current,
    String nodeId,
  ) {
    final next = <String, int>{...current};
    next[nodeId] = (next[nodeId] ?? 0) + 1;
    return next;
  }

  /// Merges [remote] into [local] for two entries sharing the same [LedgerEntry.id].
  static MergeEntryOutcome mergeSameId(LedgerEntry local, LedgerEntry remote) {
    final relation = compareClocks(local.clock, remote.clock);

    if (relation == ClockRelation.equal) {
      if (local.versionHash == remote.versionHash) {
        return MergeEntryOutcome(
          winner: local,
          changed: false,
          detectedConflict: false,
        );
      }
      // Equal clocks with different content (e.g. independent import with same ID)
      // must be treated as a concurrent conflict so both peers converge identically.
      return _resolveConcurrent(local, remote);
    }

    if (relation == ClockRelation.localDominates) {
      return MergeEntryOutcome(
        winner: local,
        changed: false,
        detectedConflict: false,
      );
    }

    if (relation == ClockRelation.remoteDominates) {
      return MergeEntryOutcome(
        winner: remote,
        changed: true,
        detectedConflict: false,
      );
    }

    return _resolveConcurrent(local, remote);
  }

  static MergeEntryOutcome _resolveConcurrent(
    LedgerEntry local,
    LedgerEntry remote,
  ) {
    final mergedClock = mergeClocks(local.clock, remote.clock);

    if (local.hasSameSemanticContent(remote)) {
      final ordered = _pickOrder(local, remote);
      final winner = ordered.first;
      final merged = winner.copyWith(
        clock: mergedClock,
        isSuspicious: local.isSuspicious || remote.isSuspicious,
        isSuspicionAcknowledged:
            local.isSuspicionAcknowledged && remote.isSuspicionAcknowledged,
      );
      return MergeEntryOutcome(
        winner: merged,
        changed: merged.versionHash != local.versionHash,
        detectedConflict: false,
      );
    }

    // Divergent concurrent edits -> deterministic winner + ConflictSnapshot + suspicious flag.
    final ordered = _pickConflictWinner(local, remote);
    final winner = ordered.first;
    final loser = ordered.last;

    final reason = (local.isDeleted != remote.isDeleted)
        ? 'Concurrent edit vs. delete discrepancy between ${winner.authorName} and ${loser.authorName}'
        : 'Concurrent edit discrepancy between ${winner.authorName} and ${loser.authorName}';

    final merged = winner.copyWith(
      clock: mergedClock,
      isSuspicious: true,
      isSuspicionAcknowledged: false,
      suspicionReason: reason,
      conflictSnapshot: ConflictSnapshot(
        peerNodeId: loser.authorId,
        peerNodeName: loser.authorName,
        amountCents: loser.amountCents,
        type: loser.type,
        category: loser.category,
        note: loser.note,
        occurredAtMillis: loser.occurredAtMillis,
        isDeleted: loser.isDeleted,
        recordedAtMillis: loser.updatedAtMillis,
      ),
    );

    return MergeEntryOutcome(
      winner: merged,
      changed: merged.versionHash != local.versionHash,
      detectedConflict: true,
    );
  }

  static List<LedgerEntry> _pickConflictWinner(LedgerEntry a, LedgerEntry b) {
    // Preserve an active edit over a concurrent deletion so user data isn't silently lost.
    if (a.isDeleted != b.isDeleted) {
      return a.isDeleted ? <LedgerEntry>[b, a] : <LedgerEntry>[a, b];
    }
    return _pickOrder(a, b);
  }

  /// Total order tie-breaker so merge(a, b) == merge(b, a) on every device.
  static List<LedgerEntry> _pickOrder(LedgerEntry a, LedgerEntry b) {
    if (a.updatedAtMillis != b.updatedAtMillis) {
      return a.updatedAtMillis > b.updatedAtMillis
          ? <LedgerEntry>[a, b]
          : <LedgerEntry>[b, a];
    }
    final authorCmp = a.authorId.compareTo(b.authorId);
    if (authorCmp != 0) {
      return authorCmp > 0 ? <LedgerEntry>[a, b] : <LedgerEntry>[b, a];
    }
    if (a.amountCents != b.amountCents) {
      return a.amountCents > b.amountCents
          ? <LedgerEntry>[a, b]
          : <LedgerEntry>[b, a];
    }
    final catCmp = a.category.compareTo(b.category);
    if (catCmp != 0) {
      return catCmp > 0 ? <LedgerEntry>[a, b] : <LedgerEntry>[b, a];
    }
    final noteCmp = a.note.compareTo(b.note);
    if (noteCmp != 0) {
      return noteCmp > 0 ? <LedgerEntry>[a, b] : <LedgerEntry>[b, a];
    }
    return a.type.index >= b.type.index
        ? <LedgerEntry>[a, b]
        : <LedgerEntry>[b, a];
  }
}
