import 'dart:convert';
import 'dart:isolate';

import '../../core/formatters/money_formatter.dart';
import '../../domain/models/ledger_entry.dart';

class ImportParseResult {
  final List<LedgerEntry> entries;
  final int skippedCount;
  final List<String> discoveredExpenseCategories;
  final List<String> discoveredIncomeCategories;

  const ImportParseResult({
    required this.entries,
    required this.skippedCount,
    required this.discoveredExpenseCategories,
    required this.discoveredIncomeCategories,
  });
}

/// Parses JSON imports (both legacy string-list/map arrays and v2 ledger
/// bundles) off the UI isolate when payloads are large, and exports JSON/CSV.
abstract final class LedgerImportExport {
  static Future<ImportParseResult> parseJsonImportAsync(
    String rawJson, {
    required String fallbackAuthorId,
    required String fallbackAuthorName,
  }) async {
    if (rawJson.length > 8192) {
      return Isolate.run(
        () => parseJsonImportSync(
          rawJson,
          fallbackAuthorId: fallbackAuthorId,
          fallbackAuthorName: fallbackAuthorName,
        ),
      );
    }
    return parseJsonImportSync(
      rawJson,
      fallbackAuthorId: fallbackAuthorId,
      fallbackAuthorName: fallbackAuthorName,
    );
  }

  static ImportParseResult parseJsonImportSync(
    String rawJson, {
    required String fallbackAuthorId,
    required String fallbackAuthorName,
  }) {
    final decoded = jsonDecode(rawJson);

    final List<dynamic> rawEntries;
    if (decoded is List<dynamic>) {
      rawEntries = decoded;
    } else if (decoded is Map<String, dynamic> && decoded['entries'] is List) {
      rawEntries = decoded['entries'] as List<dynamic>;
    } else {
      throw const FormatException(
        'Expected a JSON array or a finfinfin_ledger_v2 object with "entries".',
      );
    }

    final List<LedgerEntry> entries = <LedgerEntry>[];
    final Set<String> expCats = <String>{};
    final Set<String> incCats = <String>{};
    int skipped = 0;

    for (final item in rawEntries) {
      try {
        final Map<String, dynamic> map;
        if (item is String) {
          map = jsonDecode(item) as Map<String, dynamic>;
        } else if (item is Map) {
          map = Map<String, dynamic>.from(item);
        } else {
          skipped++;
          continue;
        }

        final entry = LedgerEntry.fromJson(
          map,
          fallbackAuthorId: fallbackAuthorId,
          fallbackAuthorName: fallbackAuthorName,
        );
        entries.add(entry);
        if (!entry.isDeleted) {
          if (entry.type == TransactionType.expense) {
            expCats.add(entry.category);
          } else {
            incCats.add(entry.category);
          }
        }
      } catch (_) {
        skipped++;
      }
    }

    return ImportParseResult(
      entries: entries,
      skippedCount: skipped,
      discoveredExpenseCategories: expCats.toList(growable: false),
      discoveredIncomeCategories: incCats.toList(growable: false),
    );
  }

  static String exportLedgerToJson(
    Iterable<LedgerEntry> entries, {
    required String ledgerId,
    required List<String> expenseCategories,
    required List<String> incomeCategories,
  }) {
    return jsonEncode(<String, dynamic>{
      'format': 'finfinfin_ledger_v2',
      'ledgerId': ledgerId,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'expenseCategories': expenseCategories,
      'incomeCategories': incomeCategories,
      'entries': entries.map((e) => e.toJson()).toList(growable: false),
    });
  }

  static String exportLedgerToCsv(Iterable<LedgerEntry> activeEntries) {
    final StringBuffer sb = StringBuffer();
    sb.writeln(
      'Date,Amount,Type,Category,Note,Author,Suspicious,SuspicionReason,ID',
    );
    for (final e in activeEntries) {
      if (e.isDeleted) continue;
      sb.write(e.occurredAtLocal.toIso8601String());
      sb.write(',');
      sb.write(MoneyFormatter.formatPlainCents(e.amountCents));
      sb.write(',');
      sb.write(_csvEscape(e.type.wireName));
      sb.write(',');
      sb.write(_csvEscape(e.category));
      sb.write(',');
      sb.write(_csvEscape(e.note));
      sb.write(',');
      sb.write(_csvEscape(e.authorName));
      sb.write(',');
      sb.write(e.isSuspicious ? 'true' : 'false');
      sb.write(',');
      sb.write(_csvEscape(e.suspicionReason ?? ''));
      sb.write(',');
      sb.write(_csvEscape(e.id));
      sb.writeln();
    }
    return sb.toString();
  }

  static String _csvEscape(String value) {
    if (value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}
