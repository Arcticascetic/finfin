import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/ledger_entry.dart';

/// High-speed binary codec for snapshots (`ledger_snapshot.bin`) and
/// write-ahead log records (`ledger_wal.bin`).
///
/// Snapshot layout (little-endian):
/// - 4B magic `FIN3` (`0x334E4946` LE)
/// - 2B version (`1`)
/// - 4B entryCount
/// - 4B stringTableCount
/// - String table: [uint16 byteLen, utf8 bytes...] repeated `stringTableCount` times
/// - Entries: fixed-width numeric fields + string table indices + variable optional fields
abstract final class BinaryLedgerCodec {
  static const int snapshotMagic = 0x334E4946; // 'FIN3' LE
  static const int snapshotVersion = 1;
  static const int walRecordMagic = 0x314C4157; // 'WAL1' LE

  static const int _flagIncome = 1 << 0;
  static const int _flagDeleted = 1 << 1;
  static const int _flagSuspicious = 1 << 2;
  static const int _flagAcknowledged = 1 << 3;
  static const int _flagHasNote = 1 << 4;
  static const int _flagHasSuspicionReason = 1 << 5;
  static const int _flagHasCollidingId = 1 << 6;
  static const int _flagHasConflict = 1 << 7;

  static Uint8List encodeSnapshot(Iterable<LedgerEntry> entries) {
    final List<LedgerEntry> list =
        entries is List<LedgerEntry> ? entries : entries.toList(growable: false);

    final Map<String, int> stringIndices = <String, int>{};
    final List<String> stringTable = <String>[];

    int intern(String value) {
      final existing = stringIndices[value];
      if (existing != null) return existing;
      final idx = stringTable.length;
      stringIndices[value] = idx;
      stringTable.add(value);
      return idx;
    }

    // Pre-intern repeated strings before allocating the entry buffer.
    for (final e in list) {
      intern(e.category);
      intern(e.authorId);
      intern(e.authorName);
      for (final nodeId in e.clock.keys) {
        intern(nodeId);
      }
      if (e.conflictSnapshot != null) {
        final c = e.conflictSnapshot!;
        intern(c.peerNodeId);
        intern(c.peerNodeName);
        intern(c.category);
      }
    }

    final BytesBuilder builder = BytesBuilder(copy: false);
    final ByteData header = ByteData(14);
    header.setUint32(0, snapshotMagic, Endian.little);
    header.setUint16(4, snapshotVersion, Endian.little);
    header.setUint32(6, list.length, Endian.little);
    header.setUint32(10, stringTable.length, Endian.little);
    builder.add(header.buffer.asUint8List());

    final ByteData len2 = ByteData(2);
    for (final s in stringTable) {
      final encoded = utf8.encode(s);
      len2.setUint16(0, encoded.length, Endian.little);
      builder.add(Uint8List.fromList(<int>[len2.getUint8(0), len2.getUint8(1)]));
      builder.add(encoded);
    }

    final ByteData fixed = ByteData(33);
    final ByteData clockPair = ByteData(8);

    for (final e in list) {
      int flags = 0;
      if (e.type == TransactionType.income) flags |= _flagIncome;
      if (e.isDeleted) flags |= _flagDeleted;
      if (e.isSuspicious) flags |= _flagSuspicious;
      if (e.isSuspicionAcknowledged) flags |= _flagAcknowledged;
      if (e.note.isNotEmpty) flags |= _flagHasNote;
      if (e.suspicionReason != null) flags |= _flagHasSuspicionReason;
      if (e.collidingEntryId != null) flags |= _flagHasCollidingId;
      if (e.conflictSnapshot != null) flags |= _flagHasConflict;

      fixed.setInt64(0, e.amountCents, Endian.little);
      fixed.setInt64(8, e.occurredAtMillis, Endian.little);
      fixed.setInt64(16, e.updatedAtMillis, Endian.little);
      fixed.setUint8(24, flags);
      fixed.setUint16(25, stringIndices[e.category]!, Endian.little);
      fixed.setUint16(27, stringIndices[e.authorId]!, Endian.little);
      fixed.setUint16(29, stringIndices[e.authorName]!, Endian.little);
      fixed.setUint16(31, e.clock.length, Endian.little);
      builder.add(Uint8List.fromList(fixed.buffer.asUint8List()));

      _writeString(builder, e.id);

      for (final ce in e.clock.entries) {
        clockPair.setUint32(0, stringIndices[ce.key]!, Endian.little);
        clockPair.setUint32(4, ce.value, Endian.little);
        builder.add(Uint8List.fromList(clockPair.buffer.asUint8List()));
      }

      if (e.note.isNotEmpty) {
        _writeString(builder, e.note);
      }
      if (e.suspicionReason != null) {
        _writeString(builder, e.suspicionReason!);
      }
      if (e.collidingEntryId != null) {
        _writeString(builder, e.collidingEntryId!);
      }
      if (e.conflictSnapshot != null) {
        final c = e.conflictSnapshot!;
        final ByteData cf = ByteData(24);
        cf.setInt64(0, c.amountCents, Endian.little);
        cf.setInt64(8, c.occurredAtMillis, Endian.little);
        cf.setUint16(16, stringIndices[c.peerNodeId]!, Endian.little);
        cf.setUint16(18, stringIndices[c.peerNodeName]!, Endian.little);
        cf.setUint16(20, stringIndices[c.category]!, Endian.little);
        cf.setUint8(
          22,
          (c.type == TransactionType.income ? 1 : 0) | (c.isDeleted ? 2 : 0),
        );
        builder.add(Uint8List.fromList(cf.buffer.asUint8List()));
        final ByteData rec = ByteData(8);
        rec.setInt64(0, c.recordedAtMillis, Endian.little);
        builder.add(Uint8List.fromList(rec.buffer.asUint8List()));
        _writeString(builder, c.note);
      }
    }

    return builder.takeBytes();
  }

  static List<LedgerEntry> decodeSnapshot(Uint8List bytes) {
    if (bytes.length < 14) {
      throw const FormatException('Snapshot truncated');
    }
    final ByteData bd = ByteData.sublistView(bytes);
    final int magic = bd.getUint32(0, Endian.little);
    if (magic != snapshotMagic) {
      throw FormatException('Invalid snapshot magic: 0x${magic.toRadixString(16)}');
    }
    final int version = bd.getUint16(4, Endian.little);
    if (version != snapshotVersion) {
      throw FormatException('Unsupported snapshot version: $version');
    }
    final int entryCount = bd.getUint32(6, Endian.little);
    final int stringTableCount = bd.getUint32(10, Endian.little);

    int offset = 14;
    final List<String> stringTable = List<String>.filled(stringTableCount, '');
    for (int i = 0; i < stringTableCount; i++) {
      final int len = bd.getUint16(offset, Endian.little);
      offset += 2;
      stringTable[i] = _readUtf8OrAscii(bytes, offset, len);
      offset += len;
    }

    final List<LedgerEntry> result = <LedgerEntry>[];
    for (int i = 0; i < entryCount; i++) {
      final int amountCents = bd.getInt64(offset, Endian.little);
      final int occurredAtMillis = bd.getInt64(offset + 8, Endian.little);
      final int updatedAtMillis = bd.getInt64(offset + 16, Endian.little);
      final int flags = bd.getUint8(offset + 24);
      final int categoryIdx = bd.getUint16(offset + 25, Endian.little);
      final int authorIdIdx = bd.getUint16(offset + 27, Endian.little);
      final int authorNameIdx = bd.getUint16(offset + 29, Endian.little);
      final int clockLen = bd.getUint16(offset + 31, Endian.little);
      offset += 33;

      final int idLen = bd.getUint16(offset, Endian.little);
      offset += 2;
      final String id = _readUtf8OrAscii(bytes, offset, idLen);
      offset += idLen;

      final Map<String, int> clock = <String, int>{};
      for (int c = 0; c < clockLen; c++) {
        final int nodeIdx = bd.getUint32(offset, Endian.little);
        final int counter = bd.getUint32(offset + 4, Endian.little);
        offset += 8;
        clock[stringTable[nodeIdx]] = counter;
      }

      String note = '';
      if ((flags & _flagHasNote) != 0) {
        final int len = bd.getUint16(offset, Endian.little);
        offset += 2;
        note = _readUtf8OrAscii(bytes, offset, len);
        offset += len;
      }

      String? suspicionReason;
      if ((flags & _flagHasSuspicionReason) != 0) {
        final int len = bd.getUint16(offset, Endian.little);
        offset += 2;
        suspicionReason = _readUtf8OrAscii(bytes, offset, len);
        offset += len;
      }

      String? collidingEntryId;
      if ((flags & _flagHasCollidingId) != 0) {
        final int len = bd.getUint16(offset, Endian.little);
        offset += 2;
        collidingEntryId = _readUtf8OrAscii(bytes, offset, len);
        offset += len;
      }

      ConflictSnapshot? conflict;
      if ((flags & _flagHasConflict) != 0) {
        final int cAmount = bd.getInt64(offset, Endian.little);
        final int cOccurred = bd.getInt64(offset + 8, Endian.little);
        final int peerIdIdx = bd.getUint16(offset + 16, Endian.little);
        final int peerNameIdx = bd.getUint16(offset + 18, Endian.little);
        final int cCatIdx = bd.getUint16(offset + 20, Endian.little);
        final int cFlags = bd.getUint8(offset + 22);
        offset += 24;
        final int cRecorded = bd.getInt64(offset, Endian.little);
        offset += 8;
        final int noteLen = bd.getUint16(offset, Endian.little);
        offset += 2;
        final String cNote = _readUtf8OrAscii(bytes, offset, noteLen);
        offset += noteLen;
        conflict = ConflictSnapshot(
          peerNodeId: stringTable[peerIdIdx],
          peerNodeName: stringTable[peerNameIdx],
          amountCents: cAmount,
          type: (cFlags & 1) != 0
              ? TransactionType.income
              : TransactionType.expense,
          category: stringTable[cCatIdx],
          note: cNote,
          occurredAtMillis: cOccurred,
          isDeleted: (cFlags & 2) != 0,
          recordedAtMillis: cRecorded,
        );
      }

      result.add(
        LedgerEntry(
          id: id,
          amountCents: amountCents,
          type: (flags & _flagIncome) != 0
              ? TransactionType.income
              : TransactionType.expense,
          category: stringTable[categoryIdx],
          note: note,
          occurredAtMillis: occurredAtMillis,
          updatedAtMillis: updatedAtMillis,
          authorId: stringTable[authorIdIdx],
          authorName: stringTable[authorNameIdx],
          isDeleted: (flags & _flagDeleted) != 0,
          isSuspicious: (flags & _flagSuspicious) != 0,
          isSuspicionAcknowledged: (flags & _flagAcknowledged) != 0,
          suspicionReason: suspicionReason,
          collidingEntryId: collidingEntryId,
          conflictSnapshot: conflict,
          clock: clock,
        ),
      );
    }

    return result;
  }

  /// Encodes one or more WAL frames for sub-millisecond incremental append.
  static Uint8List encodeWalEntries(Iterable<LedgerEntry> entries) {
    final BytesBuilder out = BytesBuilder(copy: false);
    final ByteData frameHeader = ByteData(12);
    for (final entry in entries) {
      final payload = utf8.encode(jsonEncode(entry.toJson()));
      final checksum = _fnv32(payload);
      frameHeader.setUint32(0, walRecordMagic, Endian.little);
      frameHeader.setUint32(4, payload.length, Endian.little);
      frameHeader.setUint32(8, checksum, Endian.little);
      out.add(Uint8List.fromList(frameHeader.buffer.asUint8List()));
      out.add(payload);
    }
    return out.takeBytes();
  }

  /// Decodes valid WAL frames sequentially, safely ignoring any incomplete or
  /// corrupted tail frame left by an unexpected process termination.
  static List<LedgerEntry> decodeWalStream(Uint8List bytes) {
    final List<LedgerEntry> entries = <LedgerEntry>[];
    final ByteData bd = ByteData.sublistView(bytes);
    int offset = 0;

    while (offset + 12 <= bytes.length) {
      final int magic = bd.getUint32(offset, Endian.little);
      if (magic != walRecordMagic) break;
      final int payloadLen = bd.getUint32(offset + 4, Endian.little);
      final int expectedChecksum = bd.getUint32(offset + 8, Endian.little);
      offset += 12;

      if (payloadLen <= 0 || offset + payloadLen > bytes.length) {
        break;
      }

      final slice = Uint8List.sublistView(bytes, offset, offset + payloadLen);
      offset += payloadLen;

      if (_fnv32(slice) != expectedChecksum) {
        break;
      }

      try {
        final map = jsonDecode(utf8.decode(slice)) as Map<String, dynamic>;
        entries.add(LedgerEntry.fromJson(map));
      } catch (_) {
        break;
      }
    }

    return entries;
  }

  static void _writeString(BytesBuilder builder, String s) {
    final bool isAscii = _isAscii(s);
    final List<int> bytes = isAscii ? s.codeUnits : utf8.encode(s);
    final int len = bytes.length;
    builder.addByte(len & 0xFF);
    builder.addByte((len >> 8) & 0xFF);
    builder.add(bytes);
  }

  static bool _isAscii(String s) {
    for (int i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) > 0x7F) return false;
    }
    return true;
  }

  static String _readUtf8OrAscii(Uint8List bytes, int offset, int len) {
    if (len == 0) return '';
    for (int i = 0; i < len; i++) {
      if (bytes[offset + i] > 0x7F) {
        return utf8.decode(Uint8List.sublistView(bytes, offset, offset + len));
      }
    }
    return String.fromCharCodes(bytes, offset, offset + len);
  }

  static int _fnv32(List<int> bytes) {
    int h = 0x811c9dc5;
    for (int i = 0; i < bytes.length; i++) {
      h ^= bytes[i];
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h;
  }
}
