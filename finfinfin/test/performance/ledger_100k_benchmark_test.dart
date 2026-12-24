import 'dart:convert';
import 'dart:math';

import 'package:finfinfin/core/constants/default_categories.dart';
import 'package:finfinfin/core/formatters/money_formatter.dart';
import 'package:finfinfin/data/storage/binary_ledger_codec.dart';
import 'package:finfinfin/data/transfer/ledger_import_export.dart';
import 'package:finfinfin/domain/models/ledger_entry.dart';
import 'package:finfinfin/domain/models/ledger_summary.dart';
import 'package:finfinfin/domain/services/ledger_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

List<LedgerEntry> _generateEntries(int count, {int seed = 42}) {
  final rng = Random(seed);
  final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
  const int fiveYearsMinutes = 5 * 365 * 24 * 60;

  return List<LedgerEntry>.generate(count, (i) {
    final isExpense = rng.nextDouble() < 0.78;
    final category = isExpense
        ? defaultExpenseCategories[i % defaultExpenseCategories.length]
        : defaultIncomeCategories[i % defaultIncomeCategories.length];
    final amountCents = isExpense
        ? 100 + rng.nextInt(45000)
        : 5000 + rng.nextInt(400000);
    // Spread across 5 years, keeping unique millisecond offsets via `i`
    final offsetMs = rng.nextInt(fiveYearsMinutes) * 60000;
    final occurredMs = nowMs - offsetMs - (i % 997);

    return LedgerEntry(
      id: FastUuidGenerator.nextV4(),
      amountCents: amountCents,
      type: isExpense ? TransactionType.expense : TransactionType.income,
      category: category,
      occurredAtMillis: occurredMs,
      updatedAtMillis: occurredMs,
      authorId: 'bench-node',
      authorName: 'Bench',
      clock: const {'bench-node': 1},
    );
  }, growable: false);
}

void main() {
  group('100,000-entry sub-second performance benchmarks', () {
    late List<LedgerEntry> dataset;

    setUpAll(() {
      dataset = _generateEntries(100000);
    });

    test('loads and indexes 100,000 entries in < 1000 ms', () {
      final engine = LedgerEngine();
      final sw = Stopwatch()..start();
      engine.loadAll(dataset);
      sw.stop();

      // ignore: avoid_print
      print('LedgerEngine.loadAll(100k): ${sw.elapsedMilliseconds} ms');
      expect(engine.activeEntryCount, 100000);
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });

    test('binary snapshot encode + decode round-trips 100,000 entries in < 1000 ms', () {
      final swEncode = Stopwatch()..start();
      final bytes = BinaryLedgerCodec.encodeSnapshot(dataset);
      swEncode.stop();

      final swDecode = Stopwatch()..start();
      final decoded = BinaryLedgerCodec.decodeSnapshot(bytes);
      swDecode.stop();

      // ignore: avoid_print
      print(
        'BinaryLedgerCodec(100k): encode=${swEncode.elapsedMilliseconds} ms, '
        'decode=${swDecode.elapsedMilliseconds} ms, size=${(bytes.length / (1024 * 1024)).toStringAsFixed(2)} MB',
      );
      expect(decoded.length, 100000);
      expect(decoded.first.id, dataset.first.id);
      expect(decoded.last.amountCents, dataset.last.amountCents);
      expect(swEncode.elapsedMilliseconds + swDecode.elapsedMilliseconds, lessThan(1000));
    });

    test('merges 100,000 entries with concurrent edits & ms collisions in < 1000 ms', () {
      final engine = LedgerEngine()..loadAll(dataset);

      // Build a 100k remote payload containing 95k unchanged, 2.5k causal edits,
      // 1k concurrent conflicts, and 1.5k brand-new entries.
      final remote = List<LedgerEntry>.from(dataset);
      for (int i = 0; i < 2500; i++) {
        remote[i] = remote[i].copyWith(
          amountCents: remote[i].amountCents + 100,
          clock: {'bench-node': 1, 'peer-b': 1},
        );
      }
      for (int i = 2500; i < 3500; i++) {
        remote[i] = remote[i].copyWith(
          amountCents: remote[i].amountCents + 250,
          updatedAtMillis: remote[i].updatedAtMillis + 5000,
          authorId: 'peer-b',
          authorName: 'Peer B',
          clock: {'peer-b': 2},
        );
      }
      for (int i = 0; i < 1500; i++) {
        remote[98500 + i] = LedgerEntry(
          id: FastUuidGenerator.nextV4(),
          amountCents: 1500,
          type: TransactionType.expense,
          category: 'Food',
          occurredAtMillis: dataset[i].occurredAtMillis, // intentional ms collision
          updatedAtMillis: dataset[i].occurredAtMillis,
          authorId: 'peer-b',
          authorName: 'Peer B',
          clock: const {'peer-b': 1},
        );
      }

      final sw = Stopwatch()..start();
      final result = engine.mergeEntries(remote);
      sw.stop();

      // ignore: avoid_print
      print(
        'LedgerEngine.mergeEntries(100k): ${sw.elapsedMilliseconds} ms, '
        'changed=${result.changedEntries.length}, suspicious=${engine.suspiciousCount}',
      );
      expect(sw.elapsedMilliseconds, lessThan(1000));
      expect(engine.suspiciousCount, greaterThanOrEqualTo(1000));
    });

    test('windowed recent query and analytics over 100,000 entries run in < 1000 ms', () {
      final engine = LedgerEngine()..loadAll(dataset);

      final swWindow = Stopwatch()..start();
      final slice = engine.queryWindow(windowDays: 7, minEntries: 30);
      swWindow.stop();

      final now = DateTime.now();
      final swAnalytics = Stopwatch()..start();
      final allTime = engine.computeAnalytics(
        grouping: AnalyticsGrouping.month,
      );
      final thirtyDays = engine.computeAnalytics(
        range: DateTimeRange(
          start: now.subtract(const Duration(days: 30)),
          end: now,
        ),
        grouping: AnalyticsGrouping.day,
      );
      swAnalytics.stop();

      // ignore: avoid_print
      print(
        'Window query(100k): ${swWindow.elapsedMicroseconds} us (${slice.entries.length} shown); '
        'Analytics(AllTime+30d): ${swAnalytics.elapsedMilliseconds} ms',
      );
      expect(slice.entries.length, lessThan(2000));
      expect(slice.hasMore, isTrue);
      expect(allTime.entryCount, 100000);
      expect(allTime.wealthPoints.length, lessThanOrEqualTo(242));
      expect(thirtyDays.entryCount, greaterThan(0));
      expect(swWindow.elapsedMilliseconds, lessThan(50));
      expect(swAnalytics.elapsedMilliseconds, lessThan(1000));
    });

    test('parses legacy transactions_sp_list.json format', () {
      final legacyPayload = jsonEncode([
        jsonEncode({
          'amount': 42.50,
          'type': 'expense',
          'category': 'Food',
          'date': '2025-07-29T08:45:00.000039Z',
        }),
        jsonEncode({
          'amount': 1873.32,
          'type': 'income',
          'category': 'Salary',
          'date': '2025-07-30T10:00:00Z',
        }),
      ]);

      final parsed = LedgerImportExport.parseJsonImportSync(
        legacyPayload,
        fallbackAuthorId: 'local',
        fallbackAuthorName: 'Local',
      );

      expect(parsed.skippedCount, 0);
      expect(parsed.entries.length, 2);
      expect(parsed.entries[0].amountCents, 4250);
      expect(parsed.entries[0].type, TransactionType.expense);
      expect(parsed.entries[1].amountCents, 187332);
      expect(parsed.entries[1].type, TransactionType.income);
    });
  });
}
