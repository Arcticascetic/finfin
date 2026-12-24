import 'dart:io';

import 'package:finfinfin/data/network/lan_sync_service.dart';
import 'package:finfinfin/domain/models/app_settings.dart';
import 'package:finfinfin/domain/models/ledger_entry.dart';
import 'package:finfinfin/domain/services/ledger_engine.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for sync condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

void main() {
  group('LanSyncService automatic shared-network sync', () {
    test('discovers peers, syncs edits automatically, and flags discrepancies', () async {
      final engineA = LedgerEngine();
      final engineB = LedgerEngine();

      final settingsA = AppSettings.defaults(
        nodeId: 'node-a',
        nodeName: 'AlicePhone',
        defaultInputMethod: InputMethodPreference.swipe,
      );
      final settingsB = AppSettings.defaults(
        nodeId: 'node-b',
        nodeName: 'BobLaptop',
        defaultInputMethod: InputMethodPreference.keyboard,
      );

      final serviceA = LanSyncService(
        engine: engineA,
        settingsProvider: () => settingsA,
        onPersistRemoteChanges: (_) async {},
        bindAddress: InternetAddress.loopbackIPv4,
        udpPort: 0,
        beaconInterval: const Duration(milliseconds: 200),
      );
      final serviceB = LanSyncService(
        engine: engineB,
        settingsProvider: () => settingsB,
        onPersistRemoteChanges: (_) async {},
        bindAddress: InternetAddress.loopbackIPv4,
        udpPort: 0,
        beaconInterval: const Duration(milliseconds: 200),
      );

      await serviceA.start();
      await serviceB.start();

      try {
        serviceA.addExplicitUdpPeer(
          InternetAddress.loopbackIPv4,
          serviceB.boundUdpPort!,
        );
        serviceB.addExplicitUdpPeer(
          InternetAddress.loopbackIPv4,
          serviceA.boundUdpPort!,
        );

        // 1. Peer A adds an expense; Peer B discovers & syncs automatically
        final e1 = LedgerEntry(
          id: 'shared-1',
          amountCents: 3250,
          type: TransactionType.expense,
          category: 'Food',
          note: 'Groceries',
          occurredAtMillis: 1700001000100,
          updatedAtMillis: 1700001000100,
          authorId: 'node-a',
          authorName: 'AlicePhone',
          clock: const {'node-a': 1},
        );
        engineA.upsertLocalEntry(e1);
        serviceA.broadcastBeacon();

        await _waitUntil(
          () => engineB.activeEntryCount == 1 && engineA.stateDigest == engineB.stateDigest,
        );
        expect(engineB.getById('shared-1')!.amountCents, 3250);

        // 2. Peer B edits the shared expense; Peer A automatically receives the edit
        final e1FromB = engineB.getById('shared-1')!.copyWith(
          amountCents: 3499,
          note: 'Groceries + milk',
          updatedAtMillis: 1700001005000,
          authorId: 'node-b',
          authorName: 'BobLaptop',
          clock: const {'node-a': 1, 'node-b': 1},
        );
        engineB.upsertLocalEntry(e1FromB);
        serviceB.broadcastBeacon();

        await _waitUntil(
          () => engineA.getById('shared-1')?.amountCents == 3499 &&
              engineA.stateDigest == engineB.stateDigest,
        );
        expect(engineA.getById('shared-1')!.isSuspicious, isFalse);

        // 3. Simulate offline independent entries quoted at the exact same millisecond
        const int collisionMs = 1700002222333;
        engineA.upsertLocalEntry(
          LedgerEntry(
            id: 'offline-a',
            amountCents: 1500,
            type: TransactionType.expense,
            category: 'Transport',
            occurredAtMillis: collisionMs,
            updatedAtMillis: collisionMs,
            authorId: 'node-a',
            authorName: 'AlicePhone',
            clock: const {'node-a': 1},
          ),
        );
        engineB.upsertLocalEntry(
          LedgerEntry(
            id: 'offline-b',
            amountCents: 1500,
            type: TransactionType.expense,
            category: 'Transport',
            occurredAtMillis: collisionMs,
            updatedAtMillis: collisionMs,
            authorId: 'node-b',
            authorName: 'BobLaptop',
            clock: const {'node-b': 1},
          ),
        );

        serviceA.broadcastBeacon();
        serviceB.broadcastBeacon();

        await _waitUntil(
          () => engineA.activeEntryCount == 3 &&
              engineB.activeEntryCount == 3 &&
              engineA.stateDigest == engineB.stateDigest,
        );

        expect(engineA.suspiciousCount, 2);
        expect(engineB.suspiciousCount, 2);
        expect(engineA.getById('offline-a')!.isSuspicious, isTrue);
        expect(engineB.getById('offline-b')!.isSuspicious, isTrue);
      } finally {
        await serviceA.stop();
        await serviceB.stop();
      }
    });

    test('rejects peers with mismatched sync passphrase', () async {
      final engineA = LedgerEngine();
      final engineB = LedgerEngine();

      final settingsA = AppSettings.defaults(
        nodeId: 'node-a',
        nodeName: 'AlicePhone',
        defaultInputMethod: InputMethodPreference.swipe,
      ).copyWith(syncPassphrase: 'alpha-secret');
      final settingsB = AppSettings.defaults(
        nodeId: 'node-b',
        nodeName: 'BobLaptop',
        defaultInputMethod: InputMethodPreference.keyboard,
      ).copyWith(syncPassphrase: 'wrong-secret');

      final serviceA = LanSyncService(
        engine: engineA,
        settingsProvider: () => settingsA,
        onPersistRemoteChanges: (_) async {},
        bindAddress: InternetAddress.loopbackIPv4,
        udpPort: 0,
        beaconInterval: const Duration(milliseconds: 200),
      );
      final serviceB = LanSyncService(
        engine: engineB,
        settingsProvider: () => settingsB,
        onPersistRemoteChanges: (_) async {},
        bindAddress: InternetAddress.loopbackIPv4,
        udpPort: 0,
        beaconInterval: const Duration(milliseconds: 200),
      );

      await serviceA.start();
      await serviceB.start();
      try {
        serviceA.addExplicitUdpPeer(
          InternetAddress.loopbackIPv4,
          serviceB.boundUdpPort!,
        );
        serviceB.addExplicitUdpPeer(
          InternetAddress.loopbackIPv4,
          serviceA.boundUdpPort!,
        );

        engineA.upsertLocalEntry(
          LedgerEntry(
            id: 'secret-1',
            amountCents: 9999,
            type: TransactionType.expense,
            category: 'Food',
            occurredAtMillis: 1700003000000,
            updatedAtMillis: 1700003000000,
            authorId: 'node-a',
            authorName: 'AlicePhone',
            clock: const {'node-a': 1},
          ),
        );
        serviceA.broadcastBeacon();
        await Future<void>.delayed(const Duration(milliseconds: 350));
        expect(engineB.activeEntryCount, 0);

        // Even direct manual HTTP sync fails authentication under wrong passphrase
        await serviceB.connectAndSyncManual(
          InternetAddress.loopbackIPv4.address,
          serviceA.httpPort!,
        );
        expect(engineB.activeEntryCount, 0);
      } finally {
        await serviceA.stop();
        await serviceB.stop();
      }
    });
  });
}
