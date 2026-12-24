import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/formatters/money_formatter.dart';
import '../../domain/models/ledger_entry.dart';

class LedgerEntryTile extends StatelessWidget {
  final LedgerEntry entry;
  final String currencySymbol;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  static final DateFormat _timeFmt = DateFormat('HH:mm');
  static final DateFormat _msTimeFmt = DateFormat('HH:mm:ss.SSS');

  const LedgerEntryTile({
    super.key,
    required this.entry,
    required this.currencySymbol,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bool isIncome = entry.type == TransactionType.income;
    final Color accentColor =
        isIncome ? Colors.green.shade700 : Colors.red.shade700;

    final localDt = entry.occurredAtLocal;
    final String timeLabel = entry.isSuspicious
        ? _msTimeFmt.format(localDt)
        : _timeFmt.format(localDt);

    final String subtitleText = entry.note.isNotEmpty
        ? '${entry.note} • ${entry.authorName} • $timeLabel'
        : '${entry.authorName} • $timeLabel';

    return Dismissible(
      key: ValueKey('dismiss_${entry.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        padding: const EdgeInsets.only(right: 20),
        alignment: Alignment.centerRight,
        decoration: BoxDecoration(
          color: cs.error,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(Icons.delete_outline, color: cs.onError),
      ),
      onDismissed: (_) => onDelete(),
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        elevation: 0,
        color: entry.isSuspicious
            ? Colors.amber.withAlpha(32)
            : cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: entry.isSuspicious
                ? Colors.amber.shade700
                : cs.outlineVariant.withAlpha(110),
            width: entry.isSuspicious ? 1.4 : 0.8,
          ),
        ),
        child: ListTile(
          key: ValueKey('entry_tile_${entry.id}'),
          onTap: onTap,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: CircleAvatar(
            backgroundColor: entry.isSuspicious
                ? Colors.amber.withAlpha(55)
                : accentColor.withAlpha(28),
            child: Icon(
              entry.isSuspicious
                  ? Icons.warning_amber_rounded
                  : (isIncome ? Icons.south_west_rounded : Icons.north_east_rounded),
              color: entry.isSuspicious ? Colors.amber.shade800 : accentColor,
            ),
          ),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  entry.category,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (entry.isSuspicious) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade700,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'SUSPICIOUS',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                subtitleText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              if (entry.isSuspicious && entry.suspicionReason != null)
                Text(
                  entry.suspicionReason!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Colors.amber.shade900,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          trailing: Text(
            MoneyFormatter.formatCents(
              entry.signedCents,
              currencySymbol,
              plusOnPositive: true,
            ),
            style: theme.textTheme.titleMedium?.copyWith(
              color: accentColor,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}
