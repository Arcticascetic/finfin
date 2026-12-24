import 'package:finfinfin/domain/models/ledger_entry.dart';
import 'package:finfinfin/domain/services/ledger_engine.dart';
import 'package:finfinfin/domain/services/ledger_merge_engine.dart';
import 'package:flutter_test/flutter_test.dart';

LedgerEntry _makeEntry({
  required String id,
  required int amountCents,
  TransactionType type = TransactionType.expense,
  String category = 'Food',
  String note = '',
  required int occurredAtMillis,
  int? updatedAtMillis,
  String authorId = 'nodeA',
  String authorName = 'Phone A',
  bool isDeleted = false,
  required Map<String, int> clock,
}) {
  return LedgerEntry(
    id: id,
    amountCents: amountCents,
    type: type,
    category: category,
    note: note,
    occurredAtMillis: occurredAtMillis,
    updatedAtMillis: updatedAtMillis ?? occurredAtMillis,
    authorId: authorId,
    authorName: authorName,
    isDeleted: isDeleted,
    clock: clock,
  );
}

void main() {
  group('LedgerMergeEngine & LedgerEngine discrepancy detection', () {
    test('causal sequential edit propagates cleanly without suspicion', () {
      final base = _makeEntry(
        id: 'e1',
        amountCents: 1250,
        occurredAtMillis: 1700000000100,
        authorId: 'nodeA',
        authorName: 'Alice',
        clock: {'nodeA': 1},
      );

      final editedByB = base.copyWith(
        amountCents: 1475,
        note: 'Added tip',
        updatedAtMillis: 1700000005000,
        authorId: 'nodeB',
        authorName: 'Bob',
        clock: {'nodeA': 1, 'nodeB': 1},
      );

      final engineA = LedgerEngine()..loadAll([base]);
      final result = engineA.mergeEntries([editedByB]);

      expect(result.changedEntries.length, 1);
      final merged = engineA.getById('e1')!;
      expect(merged.amountCents, 1475);
      expect(merged.note, 'Added tip');
      expect(merged.isSuspicious, isFalse);
      expect(merged.conflictSnapshot, isNull);
    });

    test('concurrent conflicting edits converge deterministically and flag suspicious', () {
      final base = _makeEntry(
        id: 'e1',
        amountCents: 2000,
        occurredAtMillis: 1700000000100,
        authorId: 'nodeA',
        authorName: 'Alice',
        clock: {'nodeA': 1},
      );

      final editA = base.copyWith(
        amountCents: 2200,
        updatedAtMillis: 1700000010000,
        authorId: 'nodeA',
        authorName: 'Alice',
        clock: {'nodeA': 2},
      );

      final editB = base.copyWith(
        amountCents: 2500,
        category: 'Entertainment',
        updatedAtMillis: 1700000012000,
        authorId: 'nodeB',
        authorName: 'Bob',
        clock: {'nodeA': 1, 'nodeB': 1},
      );

      final engineA = LedgerEngine()..loadAll([editA]);
      final engineB = LedgerEngine()..loadAll([editB]);

      engineA.mergeEntries([editB]);
      engineB.mergeEntries([editA]);

      final mergedA = engineA.getById('e1')!;
      final mergedB = engineB.getById('e1')!;

      expect(engineA.stateDigest, engineB.stateDigest);
      expect(mergedA.versionHash, mergedB.versionHash);
      expect(mergedA.isSuspicious, isTrue);
      expect(mergedA.amountCents, 2500);
      expect(mergedA.conflictSnapshot, isNotNull);
      expect(mergedA.conflictSnapshot!.amountCents, 2200);
      expect(mergedA.clock, {'nodeA': 2, 'nodeB': 1});

      // Resolving suspicion on A propagates cleanly to B.
      final resolved = engineA.acknowledgeSuspicion(
        'e1',
        localNodeId: 'nodeA',
        localNodeName: 'Alice',
      );
      expect(resolved, hasLength(1));
      engineB.mergeEntries(resolved);
      expect(engineB.getById('e1')!.isSuspicious, isFalse);
      expect(engineA.stateDigest, engineB.stateDigest);
    });

    test('concurrent edit vs delete preserves edited entry and flags suspicious', () {
      final base = _makeEntry(
        id: 'e1',
        amountCents: 5000,
        occurredAtMillis: 1700000000200,
        clock: {'nodeA': 1},
      );

      final edited = base.copyWith(
        amountCents: 5100,
        updatedAtMillis: 1700000001000,
        authorId: 'nodeA',
        authorName: 'Alice',
        clock: {'nodeA': 2},
      );

      final deleted = base.copyWith(
        isDeleted: true,
        updatedAtMillis: 1700000099000,
        authorId: 'nodeB',
        authorName: 'Bob',
        clock: {'nodeA': 1, 'nodeB': 1},
      );

      final outcome = LedgerMergeEngine.mergeSameId(deleted, edited);
      expect(outcome.winner.isDeleted, isFalse);
      expect(outcome.winner.amountCents, 5100);
      expect(outcome.winner.isSuspicious, isTrue);
      expect(outcome.winner.conflictSnapshot!.isDeleted, isTrue);
    });

    test('distinct entries at identical millisecond are both kept and marked suspicious', () {
      const int exactMs = 1700000123456;
      final eA = _makeEntry(
        id: 'id-a',
        amountCents: 1850,
        category: 'Food',
        occurredAtMillis: exactMs,
        authorId: 'nodeA',
        authorName: 'Alice',
        clock: {'nodeA': 1},
      );
      final eB = _makeEntry(
        id: 'id-b',
        amountCents: 1850,
        category: 'Food',
        occurredAtMillis: exactMs,
        authorId: 'nodeB',
        authorName: 'Bob',
        clock: {'nodeB': 1},
      );

      final engineA = LedgerEngine()..loadAll([eA]);
      final engineB = LedgerEngine()..loadAll([eB]);

      engineA.mergeEntries([eB]);
      engineB.mergeEntries([eA]);

      expect(engineA.activeEntryCount, 2);
      expect(engineB.activeEntryCount, 2);
      expect(engineA.suspiciousCount, 2);
      expect(engineA.stateDigest, engineB.stateDigest);

      final aOnA = engineA.getById('id-a')!;
      final bOnA = engineA.getById('id-b')!;
      expect(aOnA.isSuspicious, isTrue);
      expect(bOnA.isSuspicious, isTrue);
      expect(aOnA.collidingEntryId, 'id-b');
      expect(bOnA.collidingEntryId, 'id-a');
      expect(aOnA.suspicionReason, contains('identical millisecond'));

      // Acknowledging the collision pair on A propagates to B.
      final acked = engineA.acknowledgeSuspicion(
        'id-a',
        localNodeId: 'nodeA',
        localNodeName: 'Alice',
        acknowledgePartner: true,
      );
      engineB.mergeEntries(acked);
      expect(engineA.suspiciousCount, 0);
      expect(engineB.suspiciousCount, 0);
      expect(engineA.stateDigest, engineB.stateDigest);
    });

    test('deleting one colliding entry automatically clears suspicion on survivor', () {
      const int exactMs = 1700000999111;
      final e1 = _makeEntry(
        id: 'id-1',
        amountCents: 999,
        occurredAtMillis: exactMs,
        clock: {'nodeA': 1},
      );
      final e2 = _makeEntry(
        id: 'id-2',
        amountCents: 999,
        occurredAtMillis: exactMs,
        authorId: 'nodeB',
        authorName: 'Bob',
        clock: {'nodeB': 1},
      );

      final engine = LedgerEngine()..loadAll([e1, e2]);
      expect(engine.suspiciousCount, 2);

      engine.upsertLocalEntry(
        engine.getById('id-2')!.copyWith(
          isDeleted: true,
          clock: {'nodeB': 1, 'nodeA': 1},
        ),
      );

      expect(engine.activeEntryCount, 1);
      expect(engine.suspiciousCount, 0);
      expect(engine.getById('id-1')!.isSuspicious, isFalse);
    });
  });
}
