# FinFinFin

Multi-platform Flutter budgeting & shared-ledger application for **iOS, Android, Windows, and Linux**, redesigned with clean separation of concerns, sub-second 100,000-entry performance, swipe-gesture entry, and automatic peer-to-peer LAN synchronization.

> The previous prototype codebase is preserved in [`legacy_archive/`](legacy_archive/).

## Architecture

- **`lib/core/`**: Currency/integer-cent formatting, integer `yyyyMMdd`/`yyyyMM` date keys, fast UUID v4 generation, and default categories.
- **`lib/domain/`**:
  - `LedgerEntry` (immutable, integer cents, UTC millisecond timestamp, causal `clock` version vector, soft-delete tombstones, `isSuspicious` flags, `ConflictSnapshot`, deterministic 64-bit `versionHash`).
  - `LedgerMergeEngine` (commutative/associative causal merge: clean sequential updates, deterministic concurrent-conflict resolution with `ConflictSnapshot` preservation and `isSuspicious = true`).
  - `LedgerEngine` (O(1) ID & millisecond-timestamp collision index, incremental `MonthSummary`/balance/category-usage/`stateDigest`, binary-search windowed queries & downsampled analytics).
- **`lib/data/`**:
  - `BinaryLedgerCodec` + `FileLedgerRepository`: string-interned `FIN3` binary snapshots paired with an append-only checksummed WAL (`ledger_wal.bin`) and automatic compaction.
  - `PrefsSettingsRepository`: persists theme, currency, input mode, device identity, ledger group ID, categories, and monthly limits (migrating legacy keys seamlessly).
  - `LedgerImportExport`: isolate-offloaded JSON import (supports legacy `transactions_sp_list.json`, map arrays, and v2 bundles) in Merge or Replace mode, plus JSON/CSV export.
  - `LanSyncService`: UDP discovery beacons (`45845`) + gzip-compressed HTTP incremental delta sync (`GET /api/v1/hello`, `POST /api/v1/sync`) for automatic shared-network syncing, plus manual `IP:Port` peer connection.
- **`lib/presentation/`**:
  - `SwipeAmountPad`: vertical drag to spin digits (`0–9`), horizontal swipe to move across digit places (`100s` -> `10s` -> `1s` -> `10c` -> `1c`, dynamically extending to `1k+`), default on iOS/Android.
  - `LedgerFeedScreen`: lazy windowed `CustomScrollView` + `SliverList.builder` loading only the recent 7 days (minimum 30 entries) initially and paging older history on scroll, plus suspicious-entry review banner & undoable swipe-to-delete.
  - `AnalyticsScreen`: stacked category bar charts, downsampled cumulative wealth line chart, income vs. expense bar chart, and monthly category spending limit bars.
  - `SyncScreen` & `SettingsScreen`: device/ledger-group management, live peer status, manual `IP:Port` sync, discrepancy resolution, categories & limits, JSON/CSV import/export, DB path migration, and reset.

## Running Tests & Benchmarks

```sh
flutter analyze
flutter test --reporter expanded
```
