import 'dart:io';

import 'package:finfinfin/data/storage/file_ledger_repository.dart';
import 'package:finfinfin/domain/models/ledger_entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FileLedgerRepository snapshot + WAL persistence', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('finfinfin_repo_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('persists snapshot, replays WAL appends, compacts, and moves directory', () async {
      final repo1 = FileLedgerRepository(initialDirectoryPath: tempDir.path);
      final e1 = LedgerEntry(
        id: 'entry-1',
        amountCents: 1599,
        type: TransactionType.expense,
        category: 'Food',
        note: 'Lunch',
        occurredAtMillis: 1700000000000,
        updatedAtMillis: 1700000000000,
        authorId: 'nodeA',
        authorName: 'Alice',
        clock: const {'nodeA': 1},
      );
      final e2 = LedgerEntry(
        id: 'entry-2',
        amountCents: 250000,
        type: TransactionType.income,
        category: 'Salary',
        occurredAtMillis: 1700000010000,
        updatedAtMillis: 1700000010000,
        authorId: 'nodeA',
        authorName: 'Alice',
        clock: const {'nodeA': 1},
      );

      await repo1.replaceAll([e1]);
      await repo1.appendMutations([e2]);

      // Edit e1 via WAL
      final e1Edited = e1.copyWith(
        amountCents: 1799,
        clock: const {'nodeA': 2},
      );
      await repo1.appendMutations([e1Edited]);

      final repo2 = FileLedgerRepository(initialDirectoryPath: tempDir.path);
      final loaded = await repo2.loadAll();
      final byId = {for (final e in loaded) e.id: e};

      expect(byId.length, 2);
      expect(byId['entry-1']!.amountCents, 1799);
      expect(byId['entry-2']!.amountCents, 250000);

      // Move storage directory
      final movedDir = Directory.systemTemp.createTempSync('finfinfin_moved_');
      try {
        await repo2.moveStorageDirectory(movedDir.path, loaded);
        final repo3 = FileLedgerRepository(initialDirectoryPath: movedDir.path);
        final reloaded = await repo3.loadAll();
        expect(reloaded.length, 2);
      } finally {
        if (movedDir.existsSync()) movedDir.deleteSync(recursive: true);
      }
    });
  });
}
