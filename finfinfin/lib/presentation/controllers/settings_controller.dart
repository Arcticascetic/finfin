import 'package:flutter/material.dart';

import '../../domain/models/app_settings.dart';
import '../../domain/models/ledger_entry.dart';
import '../../domain/repositories/settings_repository.dart';
import '../../domain/services/ledger_engine.dart';

class SettingsController extends ChangeNotifier {
  final SettingsRepository _repository;
  final LedgerEngine _engine;

  AppSettings _settings;

  SettingsController({
    required SettingsRepository repository,
    required LedgerEngine engine,
    required AppSettings initialSettings,
  })  : _repository = repository,
        _engine = engine,
        _settings = initialSettings;

  AppSettings get settings => _settings;

  Future<void> reload() async {
    _settings = await _repository.load();
    notifyListeners();
  }

  Future<void> updateThemeMode(ThemeMode mode) async {
    _settings = _settings.copyWith(themeMode: mode);
    notifyListeners();
    await _repository.save(_settings);
  }

  Future<void> updateCurrency(String symbol) async {
    _settings = _settings.copyWith(currencySymbol: symbol);
    notifyListeners();
    await _repository.save(_settings);
  }

  Future<void> updateInputMethod(InputMethodPreference method) async {
    _settings = _settings.copyWith(inputMethod: method);
    notifyListeners();
    await _repository.save(_settings);
  }

  Future<void> updateNodeIdentity({
    required String nodeName,
    required String ledgerId,
    String? syncPassphrase,
  }) async {
    final trimmedName = nodeName.trim();
    final trimmedLedger = ledgerId.trim();
    if (trimmedName.isEmpty || trimmedLedger.isEmpty) return;
    _settings = _settings.copyWith(
      nodeName: trimmedName,
      ledgerId: trimmedLedger,
      syncPassphrase: syncPassphrase ?? _settings.syncPassphrase,
    );
    notifyListeners();
    await _repository.save(_settings);
  }

  Future<void> updateAutoSync(bool enabled) async {
    _settings = _settings.copyWith(autoSyncEnabled: enabled);
    notifyListeners();
    await _repository.save(_settings);
  }

  Future<void> updateCustomDbPath(String? path) async {
    _settings = path == null
        ? _settings.copyWith(clearCustomDbPath: true)
        : _settings.copyWith(customDbPath: path);
    notifyListeners();
    await _repository.save(_settings);
  }

  Future<bool> addCategory(TransactionType type, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    if (type == TransactionType.expense) {
      if (_settings.expenseCategories.contains(trimmed)) return false;
      _settings = _settings.copyWith(
        expenseCategories: <String>[..._settings.expenseCategories, trimmed],
      );
    } else {
      if (_settings.incomeCategories.contains(trimmed)) return false;
      _settings = _settings.copyWith(
        incomeCategories: <String>[..._settings.incomeCategories, trimmed],
      );
    }
    notifyListeners();
    await _repository.save(_settings);
    return true;
  }

  /// Removes a category only if no active entries reference it (O(1) check).
  Future<bool> removeCategory(TransactionType type, String name) async {
    if (_engine.isCategoryInUse(name, type)) {
      return false;
    }
    if (type == TransactionType.expense) {
      final next = _settings.expenseCategories
          .where((c) => c != name)
          .toList(growable: false);
      final nextLimits = Map<String, int>.from(_settings.expenseCategoryLimitsCents)
        ..remove(name);
      _settings = _settings.copyWith(
        expenseCategories: next,
        expenseCategoryLimitsCents: nextLimits,
      );
    } else {
      final next = _settings.incomeCategories
          .where((c) => c != name)
          .toList(growable: false);
      _settings = _settings.copyWith(incomeCategories: next);
    }
    notifyListeners();
    await _repository.save(_settings);
    return true;
  }

  Future<void> setExpenseCategoryLimit(String category, int? limitCents) async {
    final nextLimits = Map<String, int>.from(_settings.expenseCategoryLimitsCents);
    if (limitCents == null || limitCents <= 0) {
      nextLimits.remove(category);
    } else {
      nextLimits[category] = limitCents;
    }
    _settings = _settings.copyWith(expenseCategoryLimitsCents: nextLimits);
    notifyListeners();
    await _repository.save(_settings);
  }

  /// Merges additive categories & category limits received from imports or LAN peers.
  Future<void> mergeCategories({
    List<String> expenseCategories = const <String>[],
    List<String> incomeCategories = const <String>[],
    Map<String, int> expenseLimitsCents = const <String, int>{},
  }) async {
    bool changed = false;

    final expList = List<String>.from(_settings.expenseCategories);
    for (final cat in expenseCategories) {
      if (cat.isNotEmpty && !expList.contains(cat)) {
        expList.add(cat);
        changed = true;
      }
    }

    final incList = List<String>.from(_settings.incomeCategories);
    for (final cat in incomeCategories) {
      if (cat.isNotEmpty && !incList.contains(cat)) {
        incList.add(cat);
        changed = true;
      }
    }

    final limits = Map<String, int>.from(_settings.expenseCategoryLimitsCents);
    for (final e in expenseLimitsCents.entries) {
      if (!limits.containsKey(e.key) && e.value > 0) {
        limits[e.key] = e.value;
        changed = true;
      }
    }

    if (changed) {
      _settings = _settings.copyWith(
        expenseCategories: expList,
        incomeCategories: incList,
        expenseCategoryLimitsCents: limits,
      );
      notifyListeners();
      await _repository.save(_settings);
    }
  }
}
