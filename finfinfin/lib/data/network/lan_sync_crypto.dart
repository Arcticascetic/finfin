import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Zero-friction authenticated encryption for FinFinFin LAN synchronization.
///
/// Keys are derived automatically from `(ledgerId, syncPassphrase)` so devices
/// in the same household group sync seamlessly out of the box while rejecting
/// unauthorized or tampered traffic on untrusted Wi-Fi networks.
abstract final class LanSyncCrypto {
  static final List<int> _magic = ascii.encode('FINENC1'); // 7 bytes
  static const int _nonceLength = 16;
  static const int _macLength = 32;
  static final Random _secureRandom = _createSecureRandom();

  static Random _createSecureRandom() {
    try {
      return Random.secure();
    } catch (_) {
      return Random(DateTime.now().microsecondsSinceEpoch);
    }
  }

  /// Derives a 32-byte master key from [ledgerId] and optional [passphrase].
  static Uint8List deriveMasterKey(
    String ledgerId, {
    String passphrase = '',
  }) {
    final material = utf8.encode('finfinfin-v1|$ledgerId|$passphrase');
    final digest = sha256.convert(material);
    return Uint8List.fromList(digest.bytes);
  }

  static Uint8List _subkey(Uint8List masterKey, String label) {
    final hmac = Hmac(sha256, masterKey);
    return Uint8List.fromList(hmac.convert(utf8.encode(label)).bytes);
  }

  /// Computes an HMAC-SHA256 hex signature over canonical UDP beacon fields.
  static String signBeacon({
    required Uint8List masterKey,
    required String nodeId,
    required String ledgerId,
    required int tcpPort,
    required int entryCount,
    required int stateDigest,
  }) {
    final macKey = _subkey(masterKey, 'finfinfin-beacon-mac');
    final canonical = '$nodeId|$ledgerId|$tcpPort|$entryCount|$stateDigest';
    return Hmac(sha256, macKey).convert(utf8.encode(canonical)).toString();
  }

  /// Constant-time verification of a UDP beacon HMAC signature.
  static bool verifyBeacon({
    required Uint8List masterKey,
    required String nodeId,
    required String ledgerId,
    required int tcpPort,
    required int entryCount,
    required int stateDigest,
    required String? signatureHex,
  }) {
    if (signatureHex == null || signatureHex.isEmpty) return false;
    final expected = signBeacon(
      masterKey: masterKey,
      nodeId: nodeId,
      ledgerId: ledgerId,
      tcpPort: tcpPort,
      entryCount: entryCount,
      stateDigest: stateDigest,
    );
    return _constantTimeEquals(
      utf8.encode(expected),
      utf8.encode(signatureHex),
    );
  }

  /// Encrypts [plaintext] using Encrypt-then-MAC:
  /// `[7B "FINENC1"][16B random nonce][ciphertext][32B HMAC-SHA256]`.
  /// Stream keystream uses HMAC-SHA256 in counter mode (`CTR`).
  static Uint8List encryptAndAuthenticate(
    Uint8List plaintext,
    Uint8List masterKey,
  ) {
    final encKey = _subkey(masterKey, 'finfinfin-sync-enc');
    final macKey = _subkey(masterKey, 'finfinfin-sync-mac');

    final nonce = Uint8List(_nonceLength);
    for (int i = 0; i < _nonceLength; i++) {
      nonce[i] = _secureRandom.nextInt(256);
    }

    final ciphertext = _xorKeystream(plaintext, encKey, nonce);

    final int bodyLen = _magic.length + _nonceLength + ciphertext.length;
    final Uint8List out = Uint8List(bodyLen + _macLength);
    out.setRange(0, _magic.length, _magic);
    out.setRange(_magic.length, _magic.length + _nonceLength, nonce);
    out.setRange(_magic.length + _nonceLength, bodyLen, ciphertext);

    final tag = Hmac(sha256, macKey)
        .convert(Uint8List.sublistView(out, 0, bodyLen))
        .bytes;
    out.setRange(bodyLen, bodyLen + _macLength, tag);
    return out;
  }

  /// Verifies the HMAC tag in constant time and decrypts [envelope].
  /// Throws [FormatException] if the envelope is malformed, tampered, or
  /// encrypted under a different ledger/passphrase key.
  static Uint8List decryptAndVerify(
    Uint8List envelope,
    Uint8List masterKey,
  ) {
    final int minLen = _magic.length + _nonceLength + _macLength;
    if (envelope.length < minLen) {
      throw const FormatException('Encrypted sync frame too short.');
    }
    for (int i = 0; i < _magic.length; i++) {
      if (envelope[i] != _magic[i]) {
        throw const FormatException('Invalid encrypted sync frame magic.');
      }
    }

    final int bodyLen = envelope.length - _macLength;
    final macKey = _subkey(masterKey, 'finfinfin-sync-mac');
    final expectedTag = Hmac(sha256, macKey)
        .convert(Uint8List.sublistView(envelope, 0, bodyLen))
        .bytes;
    final actualTag = Uint8List.sublistView(envelope, bodyLen, envelope.length);
    if (!_constantTimeEquals(expectedTag, actualTag)) {
      throw const FormatException(
        'Sync authentication failed (wrong passphrase or tampered payload).',
      );
    }

    final encKey = _subkey(masterKey, 'finfinfin-sync-enc');
    final nonce = Uint8List.sublistView(
      envelope,
      _magic.length,
      _magic.length + _nonceLength,
    );
    final ciphertext = Uint8List.sublistView(
      envelope,
      _magic.length + _nonceLength,
      bodyLen,
    );
    return _xorKeystream(ciphertext, encKey, nonce);
  }

  /// Generates a single-paste Share Code encoding `(ledgerId, syncPassphrase)`.
  static String encodeShareCode({
    required String ledgerId,
    required String passphrase,
  }) {
    final json = jsonEncode(<String, String>{
      'l': ledgerId,
      'p': passphrase,
    });
    return 'FIN1:${base64UrlEncode(utf8.encode(json))}';
  }

  /// Decodes a Share Code created by [encodeShareCode].
  /// Returns `null` if the string is invalid.
  static ({String ledgerId, String passphrase})? decodeShareCode(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('FIN1:')) return null;
    try {
      final decoded = utf8.decode(base64Url.decode(trimmed.substring(5)));
      final map = jsonDecode(decoded);
      if (map is! Map) return null;
      final ledgerId = (map['l'] as String?)?.trim() ?? '';
      final passphrase = (map['p'] as String?) ?? '';
      if (ledgerId.isEmpty) return null;
      return (ledgerId: ledgerId, passphrase: passphrase);
    } catch (_) {
      return null;
    }
  }

  static Uint8List _xorKeystream(
    Uint8List input,
    Uint8List encKey,
    Uint8List nonce,
  ) {
    final out = Uint8List(input.length);
    final hmac = Hmac(sha256, encKey);
    final blockInput = Uint8List(nonce.length + 4);
    blockInput.setRange(0, nonce.length, nonce);

    int offset = 0;
    int counter = 0;
    while (offset < input.length) {
      blockInput[nonce.length] = (counter >> 24) & 0xFF;
      blockInput[nonce.length + 1] = (counter >> 16) & 0xFF;
      blockInput[nonce.length + 2] = (counter >> 8) & 0xFF;
      blockInput[nonce.length + 3] = counter & 0xFF;
      final keystream = hmac.convert(blockInput).bytes;
      final int remaining = input.length - offset;
      final int chunk = remaining < 32 ? remaining : 32;
      for (int i = 0; i < chunk; i++) {
        out[offset + i] = input[offset + i] ^ keystream[i];
      }
      offset += chunk;
      counter++;
    }
    return out;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
