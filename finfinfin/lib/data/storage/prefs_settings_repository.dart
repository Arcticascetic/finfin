import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/default_categories.dart';
import '../../core/formatters/money_formatter.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/repositories/settings_repository.dart';

class PrefsSettingsRepository implements SettingsRepository {
  static const String _kThemeDark = 'v2_isDarkMode';
  static const String _kThemeSystem = 'v2_isSystemTheme';
  static const String _kCurrency = 'v2_currencySymbol';
  static const String _kInputMethod = 'v2_inputMethod';
  static const String _kNodeId = 'v2_nodeId';
  static const String _kNodeName = 'v2_nodeName';
  static const String _kLedgerId = 'v2_ledgerId';
  static const String _kSyncPassphrase = 'v2_syncPassphrase';
  static const String _kAutoSync = 'v2_autoSyncEnabled';
  static const String _kDbPath = 'v2_dbPath';
  static const String _kExpenseCategories = 'v2_expenseCategories';
  static const String _kIncomeCategories = 'v2_incomeCategories';
  static const String _kExpenseLimits = 'v2_expenseCategoryLimitsCents';

  static InputMethodPreference defaultInputMethodForPlatform() {
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      return InputMethodPreference.swipe;
    }
    return InputMethodPreference.keyboard;
  }

  static String _defaultNodeNameForPlatform() {
    if (kIsWeb) return 'Web-Device';
    final host = Platform.localHostname.trim();
    if (host.isNotEmpty) return host;
    return Platform.operatingSystem;
  }

  @override
  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();

    // Support smooth migration from legacy finfinfin SharedPreferences keys
    final bool isDark =
        prefs.getBool(_kThemeDark) ?? prefs.getBool('isDarkMode') ?? false;
    final bool isSystem = prefs.getBool(_kThemeSystem) ?? false;
    final ThemeMode themeMode = isSystem
        ? ThemeMode.system
        : (isDark ? ThemeMode.dark : ThemeMode.light);

    final String currency =
        prefs.getString(_kCurrency) ?? prefs.getString('currencySymbol') ?? '\$';

    final String? rawInput =
        prefs.getString(_kInputMethod) ?? prefs.getString('inputMethod');
    final InputMethodPreference inputMethod = InputMethodPreference.fromWire(
      rawInput,
      fallback: defaultInputMethodForPlatform(),
    );

    String? nodeId = prefs.getString(_kNodeId);
    if (nodeId == null || nodeId.isEmpty) {
      nodeId = FastUuidGenerator.nextV4();
      await prefs.setString(_kNodeId, nodeId);
    }

    String? nodeName = prefs.getString(_kNodeName);
    if (nodeName == null || nodeName.isEmpty) {
      nodeName = _defaultNodeNameForPlatform();
      await prefs.setString(_kNodeName, nodeName);
    }

    final String ledgerId = prefs.getString(_kLedgerId) ?? 'default-household';
    final String syncPassphrase = prefs.getString(_kSyncPassphrase) ?? '';
    final bool autoSync = prefs.getBool(_kAutoSync) ?? true;
    final String? dbPath =
        prefs.getString(_kDbPath) ?? prefs.getString('db_path');

    final List<String> expenseCats = prefs.getStringList(_kExpenseCategories) ??
        prefs.getStringList('expenseCategories') ??
        defaultExpenseCategories;
    final List<String> incomeCats = prefs.getStringList(_kIncomeCategories) ??
        prefs.getStringList('incomeCategories') ??
        defaultIncomeCategories;

    final Map<String, int> limitsCents = <String, int>{};
    final List<String>? v2Limits = prefs.getStringList(_kExpenseLimits);
    if (v2Limits != null) {
      for (final item in v2Limits) {
        final idx = item.lastIndexOf(':');
        if (idx > 0) {
          final name = item.substring(0, idx);
          final val = int.tryParse(item.substring(idx + 1));
          if (val != null && val > 0) limitsCents[name] = val;
        }
      }
    } else {
      final List<String>? legacyLimits =
          prefs.getStringList('expenseCategoryLimits');
      if (legacyLimits != null) {
        for (final item in legacyLimits) {
          final idx = item.lastIndexOf(':');
          if (idx > 0) {
            final name = item.substring(0, idx);
            final dollars = double.tryParse(item.substring(idx + 1));
            if (dollars != null && dollars > 0) {
              limitsCents[name] = MoneyFormatter.dollarsToCents(dollars);
            }
          }
        }
      }
    }

    return AppSettings(
      themeMode: themeMode,
      currencySymbol: currency,
      inputMethod: inputMethod,
      nodeId: nodeId,
      nodeName: nodeName,
      ledgerId: ledgerId,
      syncPassphrase: syncPassphrase,
      autoSyncEnabled: autoSync,
      customDbPath: dbPath,
      expenseCategories: expenseCats,
      incomeCategories: incomeCats,
      expenseCategoryLimitsCents: limitsCents,
    );
  }

  @override
  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kThemeDark, settings.themeMode == ThemeMode.dark);
    await prefs.setBool(_kThemeSystem, settings.themeMode == ThemeMode.system);
    await prefs.setString(_kCurrency, settings.currencySymbol);
    await prefs.setString(_kInputMethod, settings.inputMethod.wireName);
    await prefs.setString(_kNodeId, settings.nodeId);
    await prefs.setString(_kNodeName, settings.nodeName);
    await prefs.setString(_kLedgerId, settings.ledgerId);
    await prefs.setString(_kSyncPassphrase, settings.syncPassphrase);
    await prefs.setBool(_kAutoSync, settings.autoSyncEnabled);
    if (settings.customDbPath != null && settings.customDbPath!.isNotEmpty) {
      await prefs.setString(_kDbPath, settings.customDbPath!);
    } else {
      await prefs.remove(_kDbPath);
    }
    await prefs.setStringList(_kExpenseCategories, settings.expenseCategories);
    await prefs.setStringList(_kIncomeCategories, settings.incomeCategories);
    final limitStrings = settings.expenseCategoryLimitsCents.entries
        .map((e) => '${e.key}:${e.value}')
        .toList(growable: false);
    await prefs.setStringList(_kExpenseLimits, limitStrings);
  }
}
