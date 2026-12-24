class SyncPeer {
  final String nodeId;
  final String nodeName;
  final String ledgerId;
  final String address;
  final int tcpPort;
  final int lastSeenMillis;
  final int entryCount;
  final int stateDigest;
  final bool isSyncing;
  final int? lastSyncedAtMillis;
  final String? lastSyncError;

  const SyncPeer({
    required this.nodeId,
    required this.nodeName,
    required this.ledgerId,
    required this.address,
    required this.tcpPort,
    required this.lastSeenMillis,
    required this.entryCount,
    required this.stateDigest,
    this.isSyncing = false,
    this.lastSyncedAtMillis,
    this.lastSyncError,
  });

  String get endpoint => '$address:$tcpPort';

  SyncPeer copyWith({
    String? nodeName,
    String? ledgerId,
    String? address,
    int? tcpPort,
    int? lastSeenMillis,
    int? entryCount,
    int? stateDigest,
    bool? isSyncing,
    int? lastSyncedAtMillis,
    String? lastSyncError,
    bool clearLastSyncError = false,
  }) {
    return SyncPeer(
      nodeId: nodeId,
      nodeName: nodeName ?? this.nodeName,
      ledgerId: ledgerId ?? this.ledgerId,
      address: address ?? this.address,
      tcpPort: tcpPort ?? this.tcpPort,
      lastSeenMillis: lastSeenMillis ?? this.lastSeenMillis,
      entryCount: entryCount ?? this.entryCount,
      stateDigest: stateDigest ?? this.stateDigest,
      isSyncing: isSyncing ?? this.isSyncing,
      lastSyncedAtMillis: lastSyncedAtMillis ?? this.lastSyncedAtMillis,
      lastSyncError: clearLastSyncError
          ? null
          : (lastSyncError ?? this.lastSyncError),
    );
  }
}
