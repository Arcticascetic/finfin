import 'dart:convert';
import 'dart:typed_data';

import 'package:finfinfin/core/formatters/money_formatter.dart';
import 'package:finfinfin/data/network/lan_sync_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LanSyncCrypto', () {
    test('signs and verifies UDP beacons and rejects tampering or wrong key', () {
      final keyA = LanSyncCrypto.deriveMasterKey('home-ledger', passphrase: 'secret');
      final keyWrong =
          LanSyncCrypto.deriveMasterKey('home-ledger', passphrase: 'other');

      final sig = LanSyncCrypto.signBeacon(
        masterKey: keyA,
        nodeId: 'node-1',
        ledgerId: 'home-ledger',
        tcpPort: 51234,
        entryCount: 42,
        stateDigest: 987654321,
      );

      expect(
        LanSyncCrypto.verifyBeacon(
          masterKey: keyA,
          nodeId: 'node-1',
          ledgerId: 'home-ledger',
          tcpPort: 51234,
          entryCount: 42,
          stateDigest: 987654321,
          signatureHex: sig,
        ),
        isTrue,
      );

      // Tampered entryCount
      expect(
        LanSyncCrypto.verifyBeacon(
          masterKey: keyA,
          nodeId: 'node-1',
          ledgerId: 'home-ledger',
          tcpPort: 51234,
          entryCount: 43,
          stateDigest: 987654321,
          signatureHex: sig,
        ),
        isFalse,
      );

      // Wrong passphrase key
      expect(
        LanSyncCrypto.verifyBeacon(
          masterKey: keyWrong,
          nodeId: 'node-1',
          ledgerId: 'home-ledger',
          tcpPort: 51234,
          entryCount: 42,
          stateDigest: 987654321,
          signatureHex: sig,
        ),
        isFalse,
      );
    });

    test('encrypts and authenticates payloads, rejecting wrong key and bit flips', () {
      final key = LanSyncCrypto.deriveMasterKey('home-ledger', passphrase: 'pw1');
      final wrongKey =
          LanSyncCrypto.deriveMasterKey('home-ledger', passphrase: 'pw2');
      final plaintext = Uint8List.fromList(
        utf8.encode('{"amountCents":4250,"category":"Food","note":"Coffee"}'),
      );

      final encrypted = LanSyncCrypto.encryptAndAuthenticate(plaintext, key);
      expect(encrypted, isNot(equals(plaintext)));

      final decrypted = LanSyncCrypto.decryptAndVerify(encrypted, key);
      expect(decrypted, equals(plaintext));

      expect(
        () => LanSyncCrypto.decryptAndVerify(encrypted, wrongKey),
        throwsFormatException,
      );

      final tampered = Uint8List.fromList(encrypted);
      tampered[tampered.length ~/ 2] ^= 0x01;
      expect(
        () => LanSyncCrypto.decryptAndVerify(tampered, key),
        throwsFormatException,
      );
    });

    test('encodes and decodes Share Codes cleanly', () {
      final code = LanSyncCrypto.encodeShareCode(
        ledgerId: 'family-2026',
        passphrase: 'sunflower-meadow',
      );
      expect(code, startsWith('FIN1:'));

      final decoded = LanSyncCrypto.decodeShareCode(code);
      expect(decoded, isNotNull);
      expect(decoded!.ledgerId, 'family-2026');
      expect(decoded.passphrase, 'sunflower-meadow');

      expect(LanSyncCrypto.decodeShareCode('not-a-code'), isNull);
    });
  });

  group('MoneyFormatter.parseUserAmountToCents (locale-safe)', () {
    test('parses US and European decimal formats accurately', () {
      expect(MoneyFormatter.parseUserAmountToCents('45.67'), 4567);
      expect(MoneyFormatter.parseUserAmountToCents('45,67'), 4567);
      expect(MoneyFormatter.parseUserAmountToCents('45,5'), 4550);
      expect(MoneyFormatter.parseUserAmountToCents('1,234.56'), 123456);
      expect(MoneyFormatter.parseUserAmountToCents('1.234,56'), 123456);
      expect(MoneyFormatter.parseUserAmountToCents('1,250'), 125000);
      expect(MoneyFormatter.parseUserAmountToCents(' 12.34 '), 1234);
      expect(MoneyFormatter.parseUserAmountToCents(''), isNull);
      expect(MoneyFormatter.parseUserAmountToCents('abc'), isNull);
      expect(MoneyFormatter.parseUserAmountToCents('-5.00'), isNull);
    });
  });
}
