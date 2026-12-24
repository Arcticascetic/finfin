import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/formatters/money_formatter.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/ledger_entry.dart';
import 'swipe_amount_pad.dart';

class EntryEditorResult {
  final int amountCents;
  final TransactionType type;
  final String category;
  final String note;
  final int occurredAtMillis;
  final bool deleted;
  final bool markVerified;
  final bool usePeerConflictVersion;

  const EntryEditorResult({
    required this.amountCents,
    required this.type,
    required this.category,
    required this.note,
    required this.occurredAtMillis,
    this.deleted = false,
    this.markVerified = false,
    this.usePeerConflictVersion = false,
  });
}

class EntryEditorSheet extends StatefulWidget {
  final LedgerEntry? existing;
  final LedgerEntry? collidingPartner;
  final TransactionType initialType;
  final List<String> expenseCategories;
  final List<String> incomeCategories;
  final Map<String, int> expenseCategoryLimitsCents;
  final Map<String, int> currentMonthSpendCents;
  final String currencySymbol;
  final InputMethodPreference defaultInputMethod;

  const EntryEditorSheet({
    super.key,
    this.existing,
    this.collidingPartner,
    this.initialType = TransactionType.expense,
    required this.expenseCategories,
    required this.incomeCategories,
    required this.expenseCategoryLimitsCents,
    required this.currentMonthSpendCents,
    required this.currencySymbol,
    required this.defaultInputMethod,
  });

  static Future<EntryEditorResult?> show(
    BuildContext context, {
    LedgerEntry? existing,
    LedgerEntry? collidingPartner,
    TransactionType initialType = TransactionType.expense,
    required List<String> expenseCategories,
    required List<String> incomeCategories,
    required Map<String, int> expenseCategoryLimitsCents,
    required Map<String, int> currentMonthSpendCents,
    required String currencySymbol,
    required InputMethodPreference defaultInputMethod,
  }) {
    return showModalBottomSheet<EntryEditorResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => EntryEditorSheet(
        existing: existing,
        collidingPartner: collidingPartner,
        initialType: initialType,
        expenseCategories: expenseCategories,
        incomeCategories: incomeCategories,
        expenseCategoryLimitsCents: expenseCategoryLimitsCents,
        currentMonthSpendCents: currentMonthSpendCents,
        currencySymbol: currencySymbol,
        defaultInputMethod: defaultInputMethod,
      ),
    );
  }

  @override
  State<EntryEditorSheet> createState() => _EntryEditorSheetState();
}

class _EntryEditorSheetState extends State<EntryEditorSheet> {
  late TransactionType _type;
  late String _category;
  late int _amountCents;
  late InputMethodPreference _inputMode;
  late int _occurredAtMillis;
  late TextEditingController _amountController;
  late TextEditingController _noteController;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _type = e?.type ?? widget.initialType;
    _amountCents = e?.amountCents ?? 0;
    _inputMode = widget.defaultInputMethod;
    _occurredAtMillis =
        e?.occurredAtMillis ?? DateTime.now().toUtc().millisecondsSinceEpoch;

    final cats = _categoriesFor(_type);
    if (e != null && cats.contains(e.category)) {
      _category = e.category;
    } else if (e != null && e.category.isNotEmpty) {
      _category = e.category;
    } else {
      _category = cats.isNotEmpty ? cats.first : '';
    }

    _amountController = TextEditingController(
      text: _amountCents > 0 ? MoneyFormatter.formatPlainCents(_amountCents) : '',
    );
    _noteController = TextEditingController(text: e?.note ?? '');
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  List<String> _categoriesFor(TransactionType type) {
    final list = type == TransactionType.expense
        ? widget.expenseCategories
        : widget.incomeCategories;
    if (widget.existing != null &&
        widget.existing!.type == type &&
        widget.existing!.category.isNotEmpty &&
        !list.contains(widget.existing!.category)) {
      return <String>[...list, widget.existing!.category];
    }
    return list;
  }

  void _switchType(TransactionType nextType) {
    if (_type == nextType) return;
    setState(() {
      _type = nextType;
      final cats = _categoriesFor(nextType);
      if (!cats.contains(_category)) {
        _category = cats.isNotEmpty ? cats.first : '';
      }
    });
  }

  Future<void> _pickDateTime() async {
    final current =
        DateTime.fromMillisecondsSinceEpoch(_occurredAtMillis, isUtc: true)
            .toLocal();
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (pickedDate == null || !mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (!mounted) return;
    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime?.hour ?? current.hour,
      pickedTime?.minute ?? current.minute,
      current.second,
      current.millisecond,
    );
    setState(() {
      _occurredAtMillis = combined.toUtc().millisecondsSinceEpoch;
    });
  }

  void _save() {
    if (_amountCents <= 0 || _category.isEmpty) return;
    Navigator.of(context).pop(
      EntryEditorResult(
        amountCents: _amountCents,
        type: _type,
        category: _category,
        note: _noteController.text.trim(),
        occurredAtMillis: _occurredAtMillis,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final categories = _categoriesFor(_type);
    final existing = widget.existing;
    final localDt =
        DateTime.fromMillisecondsSinceEpoch(_occurredAtMillis, isUtc: true)
            .toLocal();

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  existing == null ? 'New Entry' : 'Edit Entry',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              SegmentedButton<InputMethodPreference>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: InputMethodPreference.swipe,
                    icon: Icon(Icons.swipe_rounded, size: 18),
                    label: Text('Swipe'),
                  ),
                  ButtonSegment(
                    value: InputMethodPreference.keyboard,
                    icon: Icon(Icons.keyboard_rounded, size: 18),
                    label: Text('Keys'),
                  ),
                ],
                selected: <InputMethodPreference>{_inputMode},
                onSelectionChanged: (sel) {
                  setState(() {
                    _inputMode = sel.first;
                    if (_inputMode == InputMethodPreference.keyboard) {
                      _amountController.text = _amountCents > 0
                          ? MoneyFormatter.formatPlainCents(_amountCents)
                          : '';
                    }
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (existing != null && existing.isSuspicious) ...[
            _DiscrepancyCard(
              entry: existing,
              collidingPartner: widget.collidingPartner,
              currencySymbol: widget.currencySymbol,
              onMarkVerified: () {
                Navigator.of(context).pop(
                  EntryEditorResult(
                    amountCents: _amountCents,
                    type: _type,
                    category: _category,
                    note: _noteController.text.trim(),
                    occurredAtMillis: _occurredAtMillis,
                    markVerified: true,
                  ),
                );
              },
              onUsePeerVersion: existing.conflictSnapshot != null
                  ? () {
                      Navigator.of(context).pop(
                        EntryEditorResult(
                          amountCents: existing.conflictSnapshot!.amountCents,
                          type: existing.conflictSnapshot!.type,
                          category: existing.conflictSnapshot!.category,
                          note: existing.conflictSnapshot!.note,
                          occurredAtMillis:
                              existing.conflictSnapshot!.occurredAtMillis,
                          usePeerConflictVersion: true,
                        ),
                      );
                    }
                  : null,
            ),
            const SizedBox(height: 12),
          ],

          SegmentedButton<TransactionType>(
            segments: const [
              ButtonSegment(
                value: TransactionType.expense,
                icon: Icon(Icons.remove_circle_outline),
                label: Text('Expense'),
              ),
              ButtonSegment(
                value: TransactionType.income,
                icon: Icon(Icons.add_circle_outline),
                label: Text('Income'),
              ),
            ],
            selected: <TransactionType>{_type},
            onSelectionChanged: (sel) => _switchType(sel.first),
          ),
          const SizedBox(height: 14),

          if (_inputMode == InputMethodPreference.swipe)
            SwipeAmountPad(
              initialAmountCents: _amountCents,
              currencySymbol: widget.currencySymbol,
              onAmountChanged: (cents) {
                setState(() => _amountCents = cents);
              },
            )
          else
            TextField(
              key: const ValueKey('keyboard_amount_field'),
              controller: _amountController,
              autofocus: existing == null,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '${widget.currencySymbol} ',
                border: const OutlineInputBorder(),
              ),
              onChanged: (val) {
                final parsedCents = MoneyFormatter.parseUserAmountToCents(val);
                setState(() {
                  _amountCents =
                      (parsedCents != null && parsedCents > 0) ? parsedCents : 0;
                });
              },
              onSubmitted: (_) => _save(),
            ),
          const SizedBox(height: 14),

          Text(
            'Category',
            style: theme.textTheme.labelLarge?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          if (categories.isEmpty)
            Text(
              'No categories configured. Add categories in Settings.',
              style: TextStyle(color: cs.error),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: categories.map((cat) {
                final selected = cat == _category;
                final limit = _type == TransactionType.expense
                    ? widget.expenseCategoryLimitsCents[cat]
                    : null;
                final spent = widget.currentMonthSpendCents[cat] ?? 0;
                String label = cat;
                if (limit != null && limit > 0) {
                  final remaining = limit - spent;
                  label =
                      '$cat (${MoneyFormatter.formatCents(remaining, widget.currencySymbol)} left)';
                }
                return ChoiceChip(
                  label: Text(label),
                  selected: selected,
                  onSelected: (isSel) {
                    if (isSel) setState(() => _category = cat);
                  },
                );
              }).toList(growable: false),
            ),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('entry_note_field'),
                  controller: _noteController,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _pickDateTime,
                icon: const Icon(Icons.schedule, size: 18),
                label: Text(DateFormat('MMM d, HH:mm').format(localDt)),
              ),
            ],
          ),
          const SizedBox(height: 18),

          Row(
            children: [
              if (existing != null) ...[
                OutlinedButton.icon(
                  key: const ValueKey('entry_delete_btn'),
                  onPressed: () {
                    Navigator.of(context).pop(
                      EntryEditorResult(
                        amountCents: _amountCents,
                        type: _type,
                        category: _category,
                        note: _noteController.text.trim(),
                        occurredAtMillis: _occurredAtMillis,
                        deleted: true,
                      ),
                    );
                  },
                  icon: Icon(Icons.delete_outline, color: cs.error),
                  label: Text('Delete', style: TextStyle(color: cs.error)),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('entry_save_btn'),
                  onPressed:
                      (_amountCents > 0 && _category.isNotEmpty) ? _save : null,
                  icon: const Icon(Icons.check),
                  label: Text(existing == null ? 'Save Entry' : 'Save Changes'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DiscrepancyCard extends StatelessWidget {
  final LedgerEntry entry;
  final LedgerEntry? collidingPartner;
  final String currencySymbol;
  final VoidCallback onMarkVerified;
  final VoidCallback? onUsePeerVersion;

  const _DiscrepancyCard({
    required this.entry,
    this.collidingPartner,
    required this.currencySymbol,
    required this.onMarkVerified,
    this.onUsePeerVersion,
  });

  @override
  Widget build(BuildContext context) {
    final snap = entry.conflictSnapshot;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.withAlpha(38),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.shade800),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.amber.shade900),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Suspicious Discrepancy Detected',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Colors.amber.shade900,
                      ),
                ),
              ),
            ],
          ),
          if (entry.suspicionReason != null) ...[
            const SizedBox(height: 6),
            Text(entry.suspicionReason!),
          ],
          if (snap != null) ...[
            const SizedBox(height: 6),
            Text(
              'Peer "${snap.peerNodeName}" had: '
              '${MoneyFormatter.formatCents(snap.amountCents, currencySymbol)} '
              '(${snap.category}, ${snap.isDeleted ? "Deleted" : snap.type.wireName})',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (collidingPartner != null) ...[
            const SizedBox(height: 6),
            Text(
              'Colliding entry by ${collidingPartner!.authorName}: '
              '${MoneyFormatter.formatCents(collidingPartner!.amountCents, currencySymbol)} '
              '(${collidingPartner!.category}) at exact same millisecond.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('mark_verified_btn'),
                onPressed: onMarkVerified,
                icon: const Icon(Icons.verified_outlined, size: 18),
                label: const Text('Mark Verified'),
              ),
              if (onUsePeerVersion != null)
                OutlinedButton.icon(
                  key: const ValueKey('use_peer_version_btn'),
                  onPressed: onUsePeerVersion,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: const Text('Use Peer Version'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
