import 'ledger_entry.dart';

class MonthSummary {
  final int monthKey; // yyyyMM
  final int incomeCents;
  final int expenseCents;
  final int count;

  const MonthSummary({
    required this.monthKey,
    required this.incomeCents,
    required this.expenseCents,
    required this.count,
  });

  int get netCents => incomeCents - expenseCents;

  MonthSummary add(LedgerEntry entry) {
    return MonthSummary(
      monthKey: monthKey,
      incomeCents: entry.type == TransactionType.income
          ? incomeCents + entry.amountCents
          : incomeCents,
      expenseCents: entry.type == TransactionType.expense
          ? expenseCents + entry.amountCents
          : expenseCents,
      count: count + 1,
    );
  }

  MonthSummary remove(LedgerEntry entry) {
    return MonthSummary(
      monthKey: monthKey,
      incomeCents: entry.type == TransactionType.income
          ? incomeCents - entry.amountCents
          : incomeCents,
      expenseCents: entry.type == TransactionType.expense
          ? expenseCents - entry.amountCents
          : expenseCents,
      count: count > 0 ? count - 1 : 0,
    );
  }
}

class WindowSlice {
  final List<LedgerEntry> entries;
  final bool hasMore;
  final int totalMatchingCount;
  final int totalActiveCount;

  const WindowSlice({
    required this.entries,
    required this.hasMore,
    required this.totalMatchingCount,
    required this.totalActiveCount,
  });
}

enum AnalyticsGrouping { day, week, month, year }

class TimeCategoryBucket {
  final int bucketKey;
  final String label;
  final Map<String, int> expenseByCategoryCents;
  final int totalExpenseCents;

  const TimeCategoryBucket({
    required this.bucketKey,
    required this.label,
    required this.expenseByCategoryCents,
    required this.totalExpenseCents,
  });
}

class WealthPoint {
  final double xIndex;
  final int timestampMillis;
  final double balanceDollars;

  const WealthPoint({
    required this.xIndex,
    required this.timestampMillis,
    required this.balanceDollars,
  });
}

class AnalyticsSnapshot {
  final int entryCount;
  final int totalIncomeCents;
  final int totalExpenseCents;
  final Map<String, int> expenseByCategoryCents;
  final List<TimeCategoryBucket> expenseBuckets;
  final List<WealthPoint> wealthPoints;

  const AnalyticsSnapshot({
    required this.entryCount,
    required this.totalIncomeCents,
    required this.totalExpenseCents,
    required this.expenseByCategoryCents,
    required this.expenseBuckets,
    required this.wealthPoints,
  });

  int get netCents => totalIncomeCents - totalExpenseCents;
}
