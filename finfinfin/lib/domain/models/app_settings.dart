import 'package:flutter/material.dart';

import '../../core/constants/default_categories.dart';

enum InputMethodPreference {
  swipe,
  keyboard;

  String get wireName => name;

  static InputMethodPreference fromWire(
    String? raw, {
    required InputMethodPreference fallback,
  }) {
    if (raw == 'keyboard') return InputMethodPreference.keyboard;
    if (raw == 'swipe' || raw == 'clickwheel') {
      return InputMethodPreference.swipe;
    }
    return fallback;
  }
}

class AppSettings {
  final ThemeMode themeMode;
  final String currencySymbol;
  final InputMethodPreference inputMethod;
  final String nodeId;
  final String nodeName;
  final String ledgerId;
  final String syncPassphrase;
  final bool autoSyncEnabled;
  final String? customDbPath;
  final List<String> expenseCategories;
  final List<String> incomeCategories;
  final Map<String, int> expenseCategoryLimitsCents;

  AppSettings({
    required this.themeMode,
    required this.currencySymbol,
    required this.inputMethod,
    required this.nodeId,
    required this.nodeName,
    required this.ledgerId,
    this.syncPassphrase = '',
    required this.autoSyncEnabled,
    this.customDbPath,
    required List<String> expenseCategories,
    required List<String> incomeCategories,
    required Map<String, int> expenseCategoryLimitsCents,
  })  : expenseCategories = List<String>.unmodifiable(expenseCategories),
        incomeCategories = List<String>.unmodifiable(incomeCategories),
        expenseCategoryLimitsCents =
            Map<String, int>.unmodifiable(expenseCategoryLimitsCents);

  factory AppSettings.defaults({
    required String nodeId,
    required String nodeName,
    required InputMethodPreference defaultInputMethod,
  }) {
    return AppSettings(
      themeMode: ThemeMode.light,
      currencySymbol: '\$',
      inputMethod: defaultInputMethod,
      nodeId: nodeId,
      nodeName: nodeName,
      ledgerId: 'default-household',
      syncPassphrase: '',
      autoSyncEnabled: true,
      customDbPath: null,
      expenseCategories: defaultExpenseCategories,
      incomeCategories: defaultIncomeCategories,
      expenseCategoryLimitsCents: const <String, int>{},
    );
  }

  AppSettings copyWith({
    ThemeMode? themeMode,
    String? currencySymbol,
    InputMethodPreference? inputMethod,
    String? nodeId,
    String? nodeName,
    String? ledgerId,
    String? syncPassphrase,
    bool? autoSyncEnabled,
    String? customDbPath,
    bool clearCustomDbPath = false,
    List<String>? expenseCategories,
    List<String>? incomeCategories,
    Map<String, int>? expenseCategoryLimitsCents,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      currencySymbol: currencySymbol ?? this.currencySymbol,
      inputMethod: inputMethod ?? this.inputMethod,
      nodeId: nodeId ?? this.nodeId,
      nodeName: nodeName ?? this.nodeName,
      ledgerId: ledgerId ?? this.ledgerId,
      syncPassphrase: syncPassphrase ?? this.syncPassphrase,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      customDbPath:
          clearCustomDbPath ? null : (customDbPath ?? this.customDbPath),
      expenseCategories: expenseCategories ?? this.expenseCategories,
      incomeCategories: incomeCategories ?? this.incomeCategories,
      expenseCategoryLimitsCents:
          expenseCategoryLimitsCents ?? this.expenseCategoryLimitsCents,
    );
  }
}
