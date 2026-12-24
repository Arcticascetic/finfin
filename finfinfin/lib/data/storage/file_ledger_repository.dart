import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/ledger_entry.dart';
import '../../domain/repositories/ledger_repository.dart';
import '../../domain/services/ledger_merge_engine.dart';
import 'binary_ledger_codec.dart';

/// Persistent [LedgerRepository] backed by a compact binary snapshot
/// (`ledger_snapshot.bin`) plus an append-only binary WAL (`ledger_wal.bin`).
class FileLedgerRepository implements LedgerRepository {
  static const String snapshotFileName = 'ledger_snapshot.bin';
  static const String walFileName = 'ledger_wal.bin';
  static const int compactionWalThreshold = 2000;

  String? _directoryPath;
  int _walRecordCount = 0;
  Future<void> _writeChain = Future<void>.value();

  FileLedgerRepository({String? initialDirectoryPath})
      : _directoryPath = initialDirectoryPath;

  @override
  String? get storageDirectoryPath => _directoryPath;

  Future<String> _ensureDirectory() async {
    if (_directoryPath != null && _directoryPath!.isNotEmpty) {
      final dir = Directory(_directoryPath!);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir.path;
    }
    final supportDir = await getApplicationSupportDirectory();
    final ledgerDir = Directory(p.join(supportDir.path, 'finfinfin_ledger'));
    if (!await ledgerDir.exists()) {
      await ledgerDir.create(recursive: true);
    }
    _directoryPath = ledgerDir.path;
    return ledgerDir.path;
  }

  @override
  Future<List<LedgerEntry>> loadAll() async {
    final dirPath = await _ensureDirectory();
    final snapshotFile = File(p.join(dirPath, snapshotFileName));
    final walFile = File(p.join(dirPath, walFileName));

    final Map<String, LedgerEntry> byId = <String, LedgerEntry>{};

    if (await snapshotFile.exists()) {
      final bytes = await snapshotFile.readAsBytes();
      if (bytes.isNotEmpty) {
        final decoded = BinaryLedgerCodec.decodeSnapshot(bytes);
        for (final entry in decoded) {
          byId[entry.id] = entry;
        }
      }
    }

    _walRecordCount = 0;
    if (await walFile.exists()) {
      final walBytes = await walFile.readAsBytes();
      if (walBytes.isNotEmpty) {
        final walEntries = BinaryLedgerCodec.decodeWalStream(walBytes);
        _walRecordCount = walEntries.length;
        for (final entry in walEntries) {
          final existing = byId[entry.id];
          if (existing == null) {
            byId[entry.id] = entry;
          } else {
            byId[entry.id] = LedgerMergeEngine.mergeSameId(existing, entry).winner;
          }
        }
      }
    }

    return byId.values.toList(growable: false);
  }

  @override
  Future<void> appendMutations(List<LedgerEntry> entries) {
    if (entries.isEmpty) return Future<void>.value();
    _writeChain = _writeChain.then((_) async {
      final dirPath = await _ensureDirectory();
      final walFile = File(p.join(dirPath, walFileName));
      final bytes = BinaryLedgerCodec.encodeWalEntries(entries);
      await walFile.writeAsBytes(bytes, mode: FileMode.append, flush: false);
      _walRecordCount += entries.length;
    });
    return _writeChain;
  }

  /// Compacts snapshot and truncates WAL if WAL has grown past [compactionWalThreshold].
  Future<bool> compactIfNeeded(Iterable<LedgerEntry> allEntries) async {
    if (_walRecordCount < compactionWalThreshold) return false;
    await replaceAll(allEntries);
    return true;
  }

  @override
  Future<void> replaceAll(Iterable<LedgerEntry> allEntries) {
    _writeChain = _writeChain.then((_) async {
      final dirPath = await _ensureDirectory();
      await _writeAtomicSnapshot(dirPath, allEntries);
      _walRecordCount = 0;
    });
    return _writeChain;
  }

  @override
  Future<void> moveStorageDirectory(
    String newDirectoryPath,
    Iterable<LedgerEntry> allEntries,
  ) {
    _writeChain = _writeChain.then((_) async {
      final newDir = Directory(newDirectoryPath);
      if (!await newDir.exists()) {
        await newDir.create(recursive: true);
      }
      await _writeAtomicSnapshot(newDir.path, allEntries);
      _directoryPath = newDir.path;
      _walRecordCount = 0;
    });
    return _writeChain;
  }

  @override
  Future<void> flush() => _writeChain;

  Future<void> _writeAtomicSnapshot(
    String dirPath,
    Iterable<LedgerEntry> entries,
  ) async {
    final Uint8List snapshotBytes = BinaryLedgerCodec.encodeSnapshot(entries);
    final tmpFile = File(p.join(dirPath, '$snapshotFileName.tmp'));
    final targetFile = File(p.join(dirPath, snapshotFileName));
    final walFile = File(p.join(dirPath, walFileName));

    await tmpFile.writeAsBytes(snapshotBytes, flush: true);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tmpFile.rename(targetFile.path);
    if (await walFile.exists()) {
      await walFile.writeAsBytes(const <int>[], flush: true);
    }
  }
}
