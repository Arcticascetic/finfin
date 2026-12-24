import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/formatters/money_formatter.dart';
import '../../domain/models/ledger_summary.dart';
import '../controllers/ledger_controller.dart';
import '../controllers/settings_controller.dart';

enum _RangePreset {
  last7Days('Last 7 Days'),
  last30Days('Last 30 Days'),
  thisMonth('This Month'),
  lastMonth('Last Month'),
  last90Days('Last 90 Days'),
  pastYear('Past Year'),
  allTime('All Time'),
  custom('Custom');

  final String label;
  const _RangePreset(this.label);
}

class AnalyticsScreen extends StatefulWidget {
  final LedgerController ledgerController;
  final SettingsController settingsController;

  const AnalyticsScreen({
    super.key,
    required this.ledgerController,
    required this.settingsController,
  });

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  _RangePreset _preset = _RangePreset.last30Days;
  DateTimeRange? _customRange;
  AnalyticsGrouping _grouping = AnalyticsGrouping.day;

  DateTimeRange? _resolveRange() {
    final now = DateTime.now();
    switch (_preset) {
      case _RangePreset.last7Days:
        return DateTimeRange(
          start: now.subtract(const Duration(days: 7)),
          end: now,
        );
      case _RangePreset.last30Days:
        return DateTimeRange(
          start: now.subtract(const Duration(days: 30)),
          end: now,
        );
      case _RangePreset.thisMonth:
        return DateTimeRange(
          start: DateTime(now.year, now.month, 1),
          end: DateTime(now.year, now.month + 1, 0),
        );
      case _RangePreset.lastMonth:
        final firstCurrent = DateTime(now.year, now.month, 1);
        final lastPrev = firstCurrent.subtract(const Duration(days: 1));
        return DateTimeRange(
          start: DateTime(lastPrev.year, lastPrev.month, 1),
          end: lastPrev,
        );
      case _RangePreset.last90Days:
        return DateTimeRange(
          start: now.subtract(const Duration(days: 90)),
          end: now,
        );
      case _RangePreset.pastYear:
        return DateTimeRange(
          start: now.subtract(const Duration(days: 365)),
          end: now,
        );
      case _RangePreset.allTime:
        return null;
      case _RangePreset.custom:
        return _customRange;
    }
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now.add(const Duration(days: 30)),
      initialDateRange: _customRange ?? _resolveRange(),
    );
    if (picked != null) {
      setState(() {
        _customRange = picked;
        _preset = _RangePreset.custom;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settingsController.settings;
    final symbol = settings.currencySymbol;
    final range = _resolveRange();
    final snapshot = widget.ledgerController.computeAnalytics(
      range: range,
      grouping: _grouping,
    );
    final monthSpend = widget.ledgerController.currentMonthCategorySpend();
    final limits = settings.expenseCategoryLimitsCents;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              DropdownButton<_RangePreset>(
                value: _preset,
                onChanged: (val) {
                  if (val == null) return;
                  if (val == _RangePreset.custom) {
                    _pickCustomRange();
                  } else {
                    setState(() => _preset = val);
                  }
                },
                items: _RangePreset.values
                    .map(
                      (p) => DropdownMenuItem(value: p, child: Text(p.label)),
                    )
                    .toList(growable: false),
              ),
              OutlinedButton.icon(
                onPressed: _pickCustomRange,
                icon: const Icon(Icons.calendar_today, size: 16),
                label: Text(
                  range == null
                      ? 'All Time'
                      : '${DateFormat('MMM d').format(range.start)} - ${DateFormat('MMM d').format(range.end)}',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              _StatChip(
                label: 'Income',
                value: MoneyFormatter.formatCents(
                  snapshot.totalIncomeCents,
                  symbol,
                ),
                color: Colors.green.shade700,
              ),
              _StatChip(
                label: 'Expense',
                value: MoneyFormatter.formatCents(
                  snapshot.totalExpenseCents,
                  symbol,
                ),
                color: Colors.red.shade700,
              ),
              _StatChip(
                label: 'Net',
                value: MoneyFormatter.formatCents(
                  snapshot.netCents,
                  symbol,
                  plusOnPositive: true,
                ),
                color: snapshot.netCents >= 0
                    ? Colors.green.shade700
                    : Colors.red.shade700,
              ),
            ],
          ),

          if (limits.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              'Monthly Budget Limits',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            for (final entry in limits.entries)
              _BudgetLimitBar(
                category: entry.key,
                limitCents: entry.value,
                spentCents: monthSpend[entry.key] ?? 0,
                symbol: symbol,
              ),
          ],

          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Expenses by Category',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              DropdownButton<AnalyticsGrouping>(
                value: _grouping,
                onChanged: (val) {
                  if (val != null) setState(() => _grouping = val);
                },
                items: const [
                  DropdownMenuItem(
                    value: AnalyticsGrouping.day,
                    child: Text('Daily'),
                  ),
                  DropdownMenuItem(
                    value: AnalyticsGrouping.week,
                    child: Text('Weekly'),
                  ),
                  DropdownMenuItem(
                    value: AnalyticsGrouping.month,
                    child: Text('Monthly'),
                  ),
                  DropdownMenuItem(
                    value: AnalyticsGrouping.year,
                    child: Text('Yearly'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          _StackedCategoryChart(snapshot: snapshot, symbol: symbol),

          const SizedBox(height: 28),
          Text(
            'Wealth Over Time',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          _WealthLineChart(points: snapshot.wealthPoints, symbol: symbol),

          const SizedBox(height: 28),
          Text(
            'Total Income vs. Expense',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          _IncomeVsExpenseChart(
            incomeDollars: snapshot.totalIncomeCents / 100.0,
            expenseDollars: snapshot.totalExpenseCents / 100.0,
            symbol: symbol,
          ),
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Chip(
      label: Text(
        '$label: $value',
        style: TextStyle(fontWeight: FontWeight.bold, color: color),
      ),
    );
  }
}

class _BudgetLimitBar extends StatelessWidget {
  final String category;
  final int limitCents;
  final int spentCents;
  final String symbol;

  const _BudgetLimitBar({
    required this.category,
    required this.limitCents,
    required this.spentCents,
    required this.symbol,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = limitCents > 0 ? (spentCents / limitCents) : 0.0;
    final over = ratio > 1.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(category, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                '${MoneyFormatter.formatCents(spentCents, symbol)} / ${MoneyFormatter.formatCents(limitCents, symbol)}',
                style: TextStyle(
                  color: over ? Colors.red.shade700 : null,
                  fontWeight: over ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: ratio.clamp(0.0, 1.0),
            color: over ? Colors.red : (ratio > 0.8 ? Colors.orange : null),
          ),
        ],
      ),
    );
  }
}

class _StackedCategoryChart extends StatelessWidget {
  final AnalyticsSnapshot snapshot;
  final String symbol;

  const _StackedCategoryChart({required this.snapshot, required this.symbol});

  static const List<Color> _palette = <Color>[
    Colors.blue,
    Colors.red,
    Colors.green,
    Colors.orange,
    Colors.purple,
    Colors.teal,
    Colors.amber,
    Colors.indigo,
    Colors.pink,
    Colors.cyan,
  ];

  @override
  Widget build(BuildContext context) {
    final buckets = snapshot.expenseBuckets;
    if (buckets.isEmpty) {
      return const SizedBox(
        height: 220,
        child: Center(child: Text('No expenses in this period.')),
      );
    }

    // Cap visible bars to the latest 30 buckets so labels stay crisp.
    final visible = buckets.length > 30
        ? buckets.sublist(buckets.length - 30)
        : buckets;

    final Map<String, Color> catColors = <String, Color>{};
    for (final b in visible) {
      for (final c in b.expenseByCategoryCents.keys) {
        catColors.putIfAbsent(
          c,
          () => _palette[catColors.length % _palette.length],
        );
      }
    }

    double maxY = 0;
    final List<BarChartGroupData> groups = <BarChartGroupData>[];
    for (int i = 0; i < visible.length; i++) {
      final b = visible[i];
      double running = 0;
      final List<BarChartRodStackItem> stacks = <BarChartRodStackItem>[];
      for (final entry in b.expenseByCategoryCents.entries) {
        final dollars = entry.value / 100.0;
        if (dollars > 0) {
          stacks.add(
            BarChartRodStackItem(
              running,
              running + dollars,
              catColors[entry.key]!,
            ),
          );
          running += dollars;
        }
      }
      if (running > maxY) maxY = running;
      groups.add(
        BarChartGroupData(
          x: i,
          barRods: [
            BarChartRodData(
              toY: running,
              rodStackItems: stacks,
              width: 14,
              borderRadius: BorderRadius.circular(4),
              color: Colors.transparent,
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 4,
          children: catColors.entries
              .map(
                (e) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 10, height: 10, color: e.value),
                    const SizedBox(width: 4),
                    Text(e.key, style: const TextStyle(fontSize: 12)),
                  ],
                ),
              )
              .toList(growable: false),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 260,
          child: BarChart(
            BarChartData(
              maxY: maxY > 0 ? maxY * 1.15 : 100,
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                topTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 44,
                    getTitlesWidget: (v, meta) => SideTitleWidget(
                      meta: meta,
                      child: Text(
                        '$symbol${v.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    getTitlesWidget: (v, meta) {
                      final idx = v.toInt();
                      if (idx < 0 || idx >= visible.length) {
                        return const SizedBox.shrink();
                      }
                      final step = (visible.length / 6).ceil().clamp(1, 10);
                      if (idx % step != 0 && idx != visible.length - 1) {
                        return const SizedBox.shrink();
                      }
                      return SideTitleWidget(
                        meta: meta,
                        child: Text(
                          visible[idx].label,
                          style: const TextStyle(fontSize: 10),
                        ),
                      );
                    },
                  ),
                ),
              ),
              barGroups: groups,
            ),
          ),
        ),
      ],
    );
  }
}

class _WealthLineChart extends StatelessWidget {
  final List<WealthPoint> points;
  final String symbol;

  const _WealthLineChart({required this.points, required this.symbol});

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) {
      return const SizedBox(
        height: 220,
        child: Center(child: Text('No entries to plot.')),
      );
    }

    double minY = 0;
    double maxY = 0;
    final spots = <FlSpot>[];
    for (final p in points) {
      if (p.balanceDollars < minY) minY = p.balanceDollars;
      if (p.balanceDollars > maxY) maxY = p.balanceDollars;
      spots.add(FlSpot(p.xIndex, p.balanceDollars));
    }

    return SizedBox(
      height: 240,
      child: LineChart(
        LineChartData(
          minY: minY < 0 ? minY * 1.15 : 0,
          maxY: (maxY == 0 && minY == 0) ? 100 : maxY * 1.15,
          titlesData: FlTitlesData(
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            bottomTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 48,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(
                    '$symbol${v.toStringAsFixed(0)}',
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
              ),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: true,
              barWidth: 3,
              dotData: const FlDotData(show: false),
              color: Theme.of(context).colorScheme.primary,
              belowBarData: BarAreaData(
                show: true,
                color: Theme.of(context).colorScheme.primary.withAlpha(45),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IncomeVsExpenseChart extends StatelessWidget {
  final double incomeDollars;
  final double expenseDollars;
  final String symbol;

  const _IncomeVsExpenseChart({
    required this.incomeDollars,
    required this.expenseDollars,
    required this.symbol,
  });

  @override
  Widget build(BuildContext context) {
    final maxY = incomeDollars > expenseDollars ? incomeDollars : expenseDollars;
    return SizedBox(
      height: 220,
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceAround,
          minY: 0,
          maxY: maxY > 0 ? maxY * 1.15 : 100,
          titlesData: FlTitlesData(
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 46,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(
                    '$symbol${v.toStringAsFixed(0)}',
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (v, meta) {
                  if (v == 0) return const Text('Income');
                  if (v == 1) return const Text('Expense');
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
          barGroups: [
            BarChartGroupData(
              x: 0,
              barRods: [
                BarChartRodData(
                  toY: incomeDollars,
                  color: Colors.green.shade600,
                  width: 40,
                  borderRadius: BorderRadius.circular(6),
                ),
              ],
            ),
            BarChartGroupData(
              x: 1,
              barRods: [
                BarChartRodData(
                  toY: expenseDollars,
                  color: Colors.red.shade600,
                  width: 40,
                  borderRadius: BorderRadius.circular(6),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
