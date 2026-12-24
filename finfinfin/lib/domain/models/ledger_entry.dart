import '../../core/formatters/money_formatter.dart';

enum TransactionType {
  expense,
  income;

  String get wireName => name;

  static TransactionType fromWire(String? value) {
    return value == 'income' ? TransactionType.income : TransactionType.expense;
  }
}

/// Preserves the losing peer's competing values when a concurrent edit
/// conflict occurs on the same entry ID, so the user can review and reconcile
/// discrepancies without losing either user's data.
class ConflictSnapshot {
  final String peerNodeId;
  final String peerNodeName;
  final int amountCents;
  final TransactionType type;
  final String category;
  final String note;
  final int occurredAtMillis;
  final bool isDeleted;
  final int recordedAtMillis;

  const ConflictSnapshot({
    required this.peerNodeId,
    required this.peerNodeName,
    required this.amountCents,
    required this.type,
    required this.category,
    required this.note,
    required this.occurredAtMillis,
    required this.isDeleted,
    required this.recordedAtMillis,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'peerNodeId': peerNodeId,
        'peerNodeName': peerNodeName,
        'amountCents': amountCents,
        'type': type.wireName,
        'category': category,
        'note': note,
        'occurredAtMillis': occurredAtMillis,
        'isDeleted': isDeleted,
        'recordedAtMillis': recordedAtMillis,
      };

  factory ConflictSnapshot.fromJson(Map<String, dynamic> json) {
    return ConflictSnapshot(
      peerNodeId: (json['peerNodeId'] as String?) ?? '',
      peerNodeName: (json['peerNodeName'] as String?) ?? 'Peer',
      amountCents: (json['amountCents'] as num).toInt(),
      type: TransactionType.fromWire(json['type'] as String?),
      category: (json['category'] as String?) ?? 'Other Expense',
      note: (json['note'] as String?) ?? '',
      occurredAtMillis: (json['occurredAtMillis'] as num).toInt(),
      isDeleted: (json['isDeleted'] as bool?) ?? false,
      recordedAtMillis: (json['recordedAtMillis'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ConflictSnapshot &&
        other.peerNodeId == peerNodeId &&
        other.peerNodeName == peerNodeName &&
        other.amountCents == amountCents &&
        other.type == type &&
        other.category == category &&
        other.note == note &&
        other.occurredAtMillis == occurredAtMillis &&
        other.isDeleted == isDeleted &&
        other.recordedAtMillis == recordedAtMillis;
  }

  @override
  int get hashCode => Object.hash(
        peerNodeId,
        peerNodeName,
        amountCents,
        type,
        category,
        note,
        occurredAtMillis,
        isDeleted,
        recordedAtMillis,
      );
}

/// Immutable financial ledger entry with causal version vector ([clock]),
/// tombstone deletion ([isDeleted]), and discrepancy flags ([isSuspicious]).
class LedgerEntry {
  final String id;
  final int amountCents;
  final TransactionType type;
  final String category;
  final String note;
  final int occurredAtMillis;
  final int updatedAtMillis;
  final String authorId;
  final String authorName;
  final bool isDeleted;
  final bool isSuspicious;
  final bool isSuspicionAcknowledged;
  final String? suspicionReason;
  final String? collidingEntryId;
  final ConflictSnapshot? conflictSnapshot;
  final Map<String, int> clock;

  /// Local monotonic change sequence assigned by `LedgerEngine` for fast
  /// incremental delta sync. Not part of the semantic content or [versionHash].
  int localSeq;

  int? _cachedVersionHash;
  int? _cachedDayKey;
  int? _cachedMonthKey;

  LedgerEntry({
    required this.id,
    required this.amountCents,
    required this.type,
    required this.category,
    this.note = '',
    required this.occurredAtMillis,
    required this.updatedAtMillis,
    required this.authorId,
    required this.authorName,
    this.isDeleted = false,
    this.isSuspicious = false,
    this.isSuspicionAcknowledged = false,
    this.suspicionReason,
    this.collidingEntryId,
    this.conflictSnapshot,
    required this.clock,
    this.localSeq = 0,
  });

  int get signedCents => type == TransactionType.income ? amountCents : -amountCents;

  int get dayKey => _cachedDayKey ??= MoneyFormatter.dayKeyFromMillis(occurredAtMillis);

  int get monthKey =>
      _cachedMonthKey ??= MoneyFormatter.monthKeyFromMillis(occurredAtMillis);

  DateTime get occurredAtLocal =>
      DateTime.fromMillisecondsSinceEpoch(occurredAtMillis, isUtc: true).toLocal();

  /// Deterministic 64-bit FNV-1a hash over all replicated fields.
  /// Used by `LedgerEngine.stateDigest` for O(1) peer synchronization checks.
  int get versionHash => _cachedVersionHash ??= _computeVersionHash();

  int _computeVersionHash() {
    const int fnvOffset = -3750763034362895579; // 0xcbf29ce484222325 signed
    const int fnvPrime = 1099511628211;
    int h = fnvOffset;

    int mixInt(int acc, int value) {
      acc ^= value;
      return acc * fnvPrime;
    }

    int mixStr(int acc, String? value) {
      if (value == null) return mixInt(acc, 0x9e3779b9);
      acc = mixInt(acc, value.length);
      final int len = value.length;
      for (int i = 0; i < len; i++) {
        acc = mixInt(acc, value.codeUnitAt(i));
      }
      return acc;
    }

    h = mixStr(h, id);
    h = mixInt(h, amountCents);
    h = mixInt(h, type.index);
    h = mixStr(h, category);
    h = mixStr(h, note);
    h = mixInt(h, occurredAtMillis);
    h = mixInt(h, updatedAtMillis);
    h = mixStr(h, authorId);
    h = mixStr(h, authorName);
    h = mixInt(h, isDeleted ? 1 : 0);
    h = mixInt(h, isSuspicious ? 1 : 0);
    h = mixInt(h, isSuspicionAcknowledged ? 1 : 0);
    h = mixStr(h, suspicionReason);
    h = mixStr(h, collidingEntryId);
    if (conflictSnapshot != null) {
      final c = conflictSnapshot!;
      h = mixStr(h, c.peerNodeId);
      h = mixStr(h, c.peerNodeName);
      h = mixInt(h, c.amountCents);
      h = mixInt(h, c.type.index);
      h = mixStr(h, c.category);
      h = mixStr(h, c.note);
      h = mixInt(h, c.occurredAtMillis);
      h = mixInt(h, c.isDeleted ? 1 : 0);
      h = mixInt(h, c.recordedAtMillis);
    } else {
      h = mixInt(h, 0);
    }

    if (clock.length == 1) {
      final single = clock.entries.first;
      h = mixStr(h, single.key);
      h = mixInt(h, single.value);
    } else if (clock.length > 1) {
      final keys = clock.keys.toList()..sort();
      for (final k in keys) {
        h = mixStr(h, k);
        h = mixInt(h, clock[k] ?? 0);
      }
    }
    return h;
  }

  /// Checks whether the user-editable semantic fields match [other].
  bool hasSameSemanticContent(LedgerEntry other) {
    return amountCents == other.amountCents &&
        type == other.type &&
        category == other.category &&
        note == other.note &&
        occurredAtMillis == other.occurredAtMillis &&
        isDeleted == other.isDeleted;
  }

  LedgerEntry copyWith({
    String? id,
    int? amountCents,
    TransactionType? type,
    String? category,
    String? note,
    int? occurredAtMillis,
    int? updatedAtMillis,
    String? authorId,
    String? authorName,
    bool? isDeleted,
    bool? isSuspicious,
    bool? isSuspicionAcknowledged,
    String? suspicionReason,
    bool clearSuspicionReason = false,
    String? collidingEntryId,
    bool clearCollidingEntryId = false,
    ConflictSnapshot? conflictSnapshot,
    bool clearConflictSnapshot = false,
    Map<String, int>? clock,
    int? localSeq,
  }) {
    return LedgerEntry(
      id: id ?? this.id,
      amountCents: amountCents ?? this.amountCents,
      type: type ?? this.type,
      category: category ?? this.category,
      note: note ?? this.note,
      occurredAtMillis: occurredAtMillis ?? this.occurredAtMillis,
      updatedAtMillis: updatedAtMillis ?? this.updatedAtMillis,
      authorId: authorId ?? this.authorId,
      authorName: authorName ?? this.authorName,
      isDeleted: isDeleted ?? this.isDeleted,
      isSuspicious: isSuspicious ?? this.isSuspicious,
      isSuspicionAcknowledged:
          isSuspicionAcknowledged ?? this.isSuspicionAcknowledged,
      suspicionReason: clearSuspicionReason
          ? null
          : (suspicionReason ?? this.suspicionReason),
      collidingEntryId: clearCollidingEntryId
          ? null
          : (collidingEntryId ?? this.collidingEntryId),
      conflictSnapshot: clearConflictSnapshot
          ? null
          : (conflictSnapshot ?? this.conflictSnapshot),
      clock: clock ?? this.clock,
      localSeq: localSeq ?? this.localSeq,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'amountCents': amountCents,
        'type': type.wireName,
        'category': category,
        'note': note,
        'occurredAtMillis': occurredAtMillis,
        'updatedAtMillis': updatedAtMillis,
        'authorId': authorId,
        'authorName': authorName,
        'isDeleted': isDeleted,
        'isSuspicious': isSuspicious,
        'isSuspicionAcknowledged': isSuspicionAcknowledged,
        if (suspicionReason != null) 'suspicionReason': suspicionReason,
        if (collidingEntryId != null) 'collidingEntryId': collidingEntryId,
        if (conflictSnapshot != null)
          'conflictSnapshot': conflictSnapshot!.toJson(),
        'clock': clock,
      };

  /// Parses either a full v2 [LedgerEntry] JSON object or a legacy finfinfin
  /// transaction object (`{id?, amount, type, category, date}`).
  factory LedgerEntry.fromJson(
    Map<String, dynamic> json, {
    String fallbackAuthorId = 'imported',
    String fallbackAuthorName = 'Imported',
  }) {
    // Full v2 format
    if (json.containsKey('amountCents') && json.containsKey('occurredAtMillis')) {
      final rawClock = json['clock'];
      final Map<String, int> parsedClock = <String, int>{};
      if (rawClock is Map) {
        for (final e in rawClock.entries) {
          parsedClock[e.key.toString()] = (e.value as num).toInt();
        }
      }
      final rawConflict = json['conflictSnapshot'];
      return LedgerEntry(
        id: (json['id'] as String?) ?? FastUuidGenerator.nextV4(),
        amountCents: (json['amountCents'] as num).toInt(),
        type: TransactionType.fromWire(json['type'] as String?),
        category: (json['category'] as String?) ?? 'Other Expense',
        note: (json['note'] as String?) ?? '',
        occurredAtMillis: (json['occurredAtMillis'] as num).toInt(),
        updatedAtMillis: (json['updatedAtMillis'] as num?)?.toInt() ??
            (json['occurredAtMillis'] as num).toInt(),
        authorId: (json['authorId'] as String?) ?? fallbackAuthorId,
        authorName: (json['authorName'] as String?) ?? fallbackAuthorName,
        isDeleted: (json['isDeleted'] as bool?) ?? false,
        isSuspicious: (json['isSuspicious'] as bool?) ?? false,
        isSuspicionAcknowledged:
            (json['isSuspicionAcknowledged'] as bool?) ?? false,
        suspicionReason: json['suspicionReason'] as String?,
        collidingEntryId: json['collidingEntryId'] as String?,
        conflictSnapshot: rawConflict is Map
            ? ConflictSnapshot.fromJson(Map<String, dynamic>.from(rawConflict))
            : null,
        clock: parsedClock.isEmpty ? {fallbackAuthorId: 1} : parsedClock,
      );
    }

    // Legacy finfinfin JSON format: {id?, amount, type, category, date}
    final rawAmount = json['amount'];
    final rawType = json['type'];
    final rawCategory = json['category'];
    final rawDate = json['date'];
    if (rawAmount == null ||
        rawType == null ||
        rawCategory == null ||
        rawDate == null) {
      throw const FormatException('Missing required field in transaction JSON');
    }
    final parsedDate = DateTime.parse(rawDate as String).toUtc();
    final millis = parsedDate.millisecondsSinceEpoch;
    final id = (json['id'] as String?) ?? FastUuidGenerator.nextV4();
    return LedgerEntry(
      id: id,
      amountCents: MoneyFormatter.dollarsToCents((rawAmount as num).toDouble()),
      type: TransactionType.fromWire(rawType as String),
      category: rawCategory as String,
      note: (json['note'] as String?) ?? '',
      occurredAtMillis: millis,
      updatedAtMillis: millis,
      authorId: fallbackAuthorId,
      authorName: fallbackAuthorName,
      clock: <String, int>{fallbackAuthorId: 1},
    );
  }
}
