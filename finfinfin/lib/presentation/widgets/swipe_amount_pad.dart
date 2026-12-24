import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/formatters/money_formatter.dart';

/// Rapid mobile-first swipe gesture pad for entering monetary amounts.
///
/// Gestures:
/// - Vertical drag up/down on the pad spins the selected digit (`0-9`).
/// - Horizontal swipe left/right shifts the active digit place (`100s` <-> `10s`
///   <-> `1s` <-> `10c` <-> `1c`), automatically extending leftward past `100s`
///   when swiping right at the leading digit.
/// - Tapping any digit column directly focuses that digit.
class SwipeAmountPad extends StatefulWidget {
  final int initialAmountCents;
  final String currencySymbol;
  final ValueChanged<int> onAmountChanged;

  const SwipeAmountPad({
    super.key,
    required this.initialAmountCents,
    required this.currencySymbol,
    required this.onAmountChanged,
  });

  @override
  State<SwipeAmountPad> createState() => _SwipeAmountPadState();
}

class _SwipeAmountPadState extends State<SwipeAmountPad> {
  static const double _verticalStepPx = 24.0;
  static const double _horizontalStepPx = 64.0;

  late List<int> _digits; // last 2 items are always cents (10c, 1c)
  late int _activeIndex;
  double _verticalAccum = 0.0;
  double _horizontalAccum = 0.0;
  bool _horizontalMovedThisDrag = false;

  @override
  void initState() {
    super.initState();
    _initFromCents(widget.initialAmountCents);
  }

  void _initFromCents(int cents) {
    final safe = cents < 0 ? 0 : cents;
    final raw = safe.toString().padLeft(5, '0');
    _digits = raw.codeUnits.map((c) => c - 48).toList();
    // Default focus on 1s dollar place (len - 3) for rapid entry
    _activeIndex = _digits.length - 3;
  }

  int get _currentCents {
    int total = 0;
    for (final d in _digits) {
      total = total * 10 + d;
    }
    return total;
  }

  void _emit() {
    widget.onAmountChanged(_currentCents);
  }

  void _stepActiveDigit(int delta) {
    setState(() {
      _digits[_activeIndex] = (_digits[_activeIndex] + delta + 10) % 10;
    });
    HapticFeedback.selectionClick();
    _emit();
  }

  void _moveLeft() {
    setState(() {
      if (_activeIndex > 0) {
        _activeIndex--;
      } else if (_digits.length < 9) {
        _digits.insert(0, 0);
        // Active index stays 0 on the newly prepended place
      }
    });
    HapticFeedback.lightImpact();
  }

  void _moveRight() {
    setState(() {
      if (_activeIndex < _digits.length - 1) {
        _activeIndex++;
      }
    });
    HapticFeedback.lightImpact();
  }

  void _clear() {
    setState(() {
      _digits = <int>[0, 0, 0, 0, 0];
      _activeIndex = 2;
    });
    HapticFeedback.mediumImpact();
    _emit();
  }

  void _backspaceDigit() {
    setState(() {
      _digits[_activeIndex] = 0;
      if (_activeIndex > 0) {
        _activeIndex--;
      }
      while (_digits.length > 5 && _digits.first == 0 && _activeIndex > 0) {
        _digits.removeAt(0);
        _activeIndex--;
      }
    });
    HapticFeedback.selectionClick();
    _emit();
  }

  String _placeLabel(int idx) {
    final int distFromEnd = _digits.length - 1 - idx;
    switch (distFromEnd) {
      case 0:
        return '1¢';
      case 1:
        return '10¢';
      case 2:
        return '1s';
      case 3:
        return '10s';
      case 4:
        return '100s';
      case 5:
        return '1k';
      case 6:
        return '10k';
      case 7:
        return '100k';
      default:
        return '1M+';
    }
  }

  int _previewCentsForDelta(int delta) {
    final int current = _digits[_activeIndex];
    final int nextDigit = (current + delta + 10) % 10;
    int total = 0;
    for (int i = 0; i < _digits.length; i++) {
      total = total * 10 + (i == _activeIndex ? nextDigit : _digits[i]);
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final int cents = _currentCents;
    final int decimalBoundary = _digits.length - 2;
    final String formattedCurrent =
        MoneyFormatter.formatCents(cents, widget.currencySymbol);
    final String formattedIncreased = MoneyFormatter.formatCents(
      _previewCentsForDelta(1),
      widget.currencySymbol,
    );
    final String formattedDecreased = MoneyFormatter.formatCents(
      _previewCentsForDelta(-1),
      widget.currencySymbol,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          formattedCurrent,
          key: const ValueKey('swipe_pad_amount'),
          semanticsLabel: 'Current amount $formattedCurrent',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: cs.primary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Swipe up/down to change digit • Swipe left/right to switch place',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Semantics(
          label: 'Amount swipe gesture pad, ${_placeLabel(_activeIndex)} place selected',
          value: formattedCurrent,
          increasedValue: formattedIncreased,
          decreasedValue: formattedDecreased,
          onIncrease: () => _stepActiveDigit(1),
          onDecrease: () => _stepActiveDigit(-1),
          child: GestureDetector(
          key: const ValueKey('swipe_pad_surface'),
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) => _verticalAccum = 0.0,
          onVerticalDragUpdate: (details) {
            _verticalAccum += details.delta.dy;
            while (_verticalAccum <= -_verticalStepPx) {
              _verticalAccum += _verticalStepPx;
              _stepActiveDigit(1);
            }
            while (_verticalAccum >= _verticalStepPx) {
              _verticalAccum -= _verticalStepPx;
              _stepActiveDigit(-1);
            }
          },
          onHorizontalDragStart: (_) {
            _horizontalAccum = 0.0;
            _horizontalMovedThisDrag = false;
          },
          onHorizontalDragUpdate: (details) {
            _horizontalAccum += details.delta.dx;
            while (_horizontalAccum <= -_horizontalStepPx) {
              _horizontalAccum += _horizontalStepPx;
              _horizontalMovedThisDrag = true;
              _moveRight();
            }
            while (_horizontalAccum >= _horizontalStepPx) {
              _horizontalAccum -= _horizontalStepPx;
              _horizontalMovedThisDrag = true;
              _moveLeft();
            }
          },
          onHorizontalDragEnd: (details) {
            if (_horizontalMovedThisDrag) return;
            final vx = details.velocity.pixelsPerSecond.dx;
            if (vx < -140) {
              _moveRight();
            } else if (vx > 140) {
              _moveLeft();
            }
          },
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withAlpha(140),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: const ValueKey('swipe_inc_btn'),
                  onPressed: () => _stepActiveDigit(1),
                  icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 30),
                  tooltip: 'Increment digit',
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (int i = 0; i < _digits.length; i++) ...[
                        if (i == decimalBoundary)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              '.',
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        _DigitTile(
                          key: ValueKey('swipe_digit_$i'),
                          digit: _digits[i],
                          label: _placeLabel(i),
                          selected: i == _activeIndex,
                          onTap: () => setState(() => _activeIndex = i),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('swipe_dec_btn'),
                  onPressed: () => _stepActiveDigit(-1),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                  tooltip: 'Decrement digit',
                ),
              ],
            ),
          ),
        ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton.icon(
              key: const ValueKey('swipe_backspace_btn'),
              onPressed: _backspaceDigit,
              icon: const Icon(Icons.backspace_outlined, size: 18),
              label: const Text('Zero & Back'),
            ),
            const SizedBox(width: 12),
            TextButton.icon(
              key: const ValueKey('swipe_clear_btn'),
              onPressed: _clear,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Clear'),
            ),
          ],
        ),
      ],
    );
  }
}

class _DigitTile extends StatelessWidget {
  final int digit;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DigitTile({
    super.key,
    required this.digit,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label place, value $digit',
      child: GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : cs.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? cs.primary : cs.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              duration: const Duration(milliseconds: 140),
              scale: selected ? 1.12 : 1.0,
              child: Text(
                digit.toString(),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: selected ? cs.onPrimaryContainer : cs.onSurface,
                    ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: selected ? cs.primary : cs.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
