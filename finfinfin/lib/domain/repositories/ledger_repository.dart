import '../models/ledger_entry.dart';

/// Persistence contract for ledger entries.
abstract interface class LedgerRepository {
  /// Loads all persisted entries (including tombstones).
  Future<List<LedgerEntry>> loadAll();

  /// Persists one or more newly created/updated/merged entries incrementally.
  Future<void> appendMutations(List<LedgerEntry> entries);

  /// Atomically replaces the entire persisted ledger (e.g. import/compaction/reset).
  Future<void> replaceAll(Iterable<LedgerEntry> allEntries);

  /// Waits for all queued writes to flush to storage (used on app pause/detach).
  Future<void> flush();

  /// Current storage directory path, or null for in-memory test repositories.
  String? get storageDirectoryPath;

  /// Migrates storage to [newDirectoryPath] and writes [allEntries] there.
  Future<void> moveStorageDirectory(
    String newDirectoryPath,
    Iterable<LedgerEntry> allEntries,
  );
}
