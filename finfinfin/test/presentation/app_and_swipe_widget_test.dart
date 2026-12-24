import 'dart:io';

import 'package:finfinfin/app.dart';
import 'package:finfinfin/data/network/lan_sync_service.dart';
import 'package:finfinfin/domain/models/app_settings.dart';
import 'package:finfinfin/domain/models/ledger_entry.dart';
import 'package:finfinfin/domain/repositories/ledger_repository.dart';
import 'package:finfinfin/domain/repositories/settings_repository.dart';
import 'package:finfinfin/domain/services/ledger_engine.dart';
import 'package:finfinfin/presentation/controllers/ledger_controller.dart';
import 'package:finfinfin/presentation/controllers/settings_controller.dart';
import 'package:finfinfin/presentation/controllers/sync_controller.dart';
import 'package:finfinfin/presentation/widgets/swipe_amount_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryLedgerRepository implements LedgerRepository {
  List<LedgerEntry> stored;

  _InMemoryLedgerRepository([List<LedgerEntry>? initial])
      : stored = List<LedgerEntry>.from(initial ?? const <LedgerEntry>[]);

  @override
  String? get storageDirectoryPath => null;

  @override
  Future<void> appendMutations(List<LedgerEntry> entries) async {
    final map = {for (final e in stored) e.id: e};
    for (final e in entries) {
      map[e.id] = e;
    }
    stored = map.values.toList();
  }

  @override
  Future<List<LedgerEntry>> loadAll() async => List<LedgerEntry>.from(stored);

  @override
  Future<void> moveStorageDirectory(
    String newDirectoryPath,
    Iterable<LedgerEntry> allEntries,
  ) async {}

  @override
  Future<void> replaceAll(Iterable<LedgerEntry> allEntries) async {
    stored = allEntries.toList();
  }

  @override
  Future<void> flush() async {}
}

class _InMemorySettingsRepository implements SettingsRepository {
  AppSettings stored;

  _InMemorySettingsRepository(this.stored);

  @override
  Future<AppSettings> load() async => stored;

  @override
  Future<void> save(AppSettings settings) async {
    stored = settings;
  }
}

void main() {
  group('SwipeAmountPad & FinFinApp UI tests', () {
    testWidgets('SwipeAmountPad responds to vertical drag and horizontal swipe', (
      WidgetTester tester,
    ) async {
      int latestCents = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SwipeAmountPad(
                initialAmountCents: 0,
                currencySymbol: '\$',
                onAmountChanged: (c) => latestCents = c,
              ),
            ),
          ),
        ),
      );

      final pad = find.byKey(const ValueKey('swipe_pad_surface'));
      expect(pad, findsOneWidget);

      // Default active digit is 1s ($1.00 per upward step of 24px).
      // Account for kTouchSlop (~18px): drag up by 96px -> ~78px -> 3 steps -> $3.00 (300 cents).
      await tester.drag(pad, const Offset(0, -96));
      await tester.pumpAndSettle();
      expect(latestCents, 300);

      // Swipe left (dx = -100) to move to 10c place, then drag up by 68px (~50px after slop -> 2 steps) -> $3.20.
      await tester.drag(pad, const Offset(-100, 0));
      await tester.pumpAndSettle();
      await tester.drag(pad, const Offset(0, -68));
      await tester.pumpAndSettle();
      expect(latestCents, 320);
      expect(find.text('\$3.20'), findsOneWidget);
    });

    testWidgets(
      'lazy-loads recent window first, expands on scroll, and resolves suspicious entries',
      (WidgetTester tester) async {
        final now = DateTime.now().toUtc();
        final List<LedgerEntry> initialEntries = List<LedgerEntry>.generate(
          500,
          (i) {
            final dt = now.subtract(Duration(hours: i * 3));
            final ms = dt.millisecondsSinceEpoch;
            return LedgerEntry(
              id: 'item-$i',
              amountCents: 1000 + i,
              type: TransactionType.expense,
              category: 'Food',
              note: 'Entry #$i',
              occurredAtMillis: ms,
              updatedAtMillis: ms,
              authorId: 'node-test',
              authorName: 'Tester',
              // Flag the newest item as suspicious to test the review flow
              isSuspicious: i == 0,
              suspicionReason: i == 0
                  ? 'Duplicate expense quoted at identical millisecond'
                  : null,
              clock: const {'node-test': 1},
            );
          },
        );

        final engine = LedgerEngine();
        final settingsRepo = _InMemorySettingsRepository(
          AppSettings.defaults(
            nodeId: 'node-test',
            nodeName: 'Tester',
            defaultInputMethod: InputMethodPreference.keyboard,
          ),
        );
        final ledgerRepo = _InMemoryLedgerRepository(initialEntries);
        final settingsController = SettingsController(
          repository: settingsRepo,
          engine: engine,
          initialSettings: settingsRepo.stored,
        );
        final ledgerController = LedgerController(
          engine: engine,
          repository: ledgerRepo,
          settingsController: settingsController,
          initialWindowDays: 7,
          minWindowEntries: 30,
        );
        final syncService = LanSyncService(
          engine: engine,
          settingsProvider: () => settingsController.settings,
          onPersistRemoteChanges: (_) async {},
          bindAddress: InternetAddress.loopbackIPv4,
          udpPort: 0,
        );
        final syncController = SyncController(
          engine: engine,
          repository: ledgerRepo,
          settingsController: settingsController,
          ledgerController: ledgerController,
          serviceOverride: syncService,
        );

        await ledgerController.initialize();

        await tester.pumpWidget(
          FinFinApp(
            ledgerController: ledgerController,
            settingsController: settingsController,
            syncController: syncController,
          ),
        );
        await tester.pumpAndSettle();

        // Only the last 7 days (~57 entries) should be materialized initially, NOT all 500.
        final initialLoaded = ledgerController.currentSlice.entries.length;
        expect(initialLoaded, greaterThanOrEqualTo(30));
        expect(initialLoaded, lessThan(100));
        expect(find.byKey(const ValueKey('entry_tile_item-499')), findsNothing);

        // Suspicious banner should be visible because item-0 is suspicious
        expect(find.byKey(const ValueKey('suspicious_banner')), findsOneWidget);

        // Scroll down until lazy loading expands the loaded window
        for (int attempt = 0;
            attempt < 8 &&
                ledgerController.currentSlice.entries.length == initialLoaded;
            attempt++) {
          await tester.drag(
            find.byKey(const ValueKey('ledger_scroll_view')),
            const Offset(0, -1000),
          );
          await tester.pumpAndSettle();
        }

        expect(
          ledgerController.currentSlice.entries.length,
          greaterThan(initialLoaded),
        );

        // Scroll back to top and tap item-0 to mark verified
        for (int attempt = 0;
            attempt < 8 &&
                find.byKey(const ValueKey('entry_tile_item-0')).evaluate().isEmpty;
            attempt++) {
          await tester.drag(
            find.byKey(const ValueKey('ledger_scroll_view')),
            const Offset(0, 1000),
          );
          await tester.pumpAndSettle();
        }

        await tester.ensureVisible(find.byKey(const ValueKey('entry_tile_item-0')));
        await tester.tap(find.byKey(const ValueKey('entry_tile_item-0')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('mark_verified_btn')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('mark_verified_btn')));
        await tester.pumpAndSettle();

        expect(ledgerController.suspiciousCount, 0);
        expect(find.byKey(const ValueKey('suspicious_banner')), findsNothing);

        // Add a new expense via UI
        await tester.tap(find.byKey(const ValueKey('add_expense_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('keyboard_amount_field')),
          '45.67',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const ValueKey('entry_save_btn')));
        await tester.tap(find.byKey(const ValueKey('entry_save_btn')));
        await tester.pumpAndSettle();

        expect(ledgerController.activeEntryCount, 501);
        await syncService.stop();
      },
    );
  });
}
