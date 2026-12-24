import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/models/app_settings.dart';
import '../../domain/models/ledger_entry.dart';
import '../../domain/models/sync_peer.dart';
import '../../domain/services/ledger_engine.dart';
import 'lan_sync_crypto.dart';
import 'platform_network_bridge.dart';

class RemoteCategoryUpdate {
  final List<String> expenseCategories;
  final List<String> incomeCategories;
  final Map<String, int> expenseCategoryLimitsCents;

  const RemoteCategoryUpdate({
    required this.expenseCategories,
    required this.incomeCategories,
    required this.expenseCategoryLimitsCents,
  });
}

class _PeerWatermark {
  int lastSentLocalSeq = 0;
  int lastKnownRemoteSeq = 0;
}

/// Decentralized local-network (LAN) synchronization service.
///
/// Combines:
/// 1. UDP discovery beacons (`RawDatagramSocket`) advertising node identity,
///    shared `ledgerId`, HTTP sync port, and O(1) `stateDigest`.
/// 2. Gzip-compressed HTTP delta sync (`HttpServer` + `HttpClient`) that
///    exchanges only entries changed since the last per-peer watermark.
class LanSyncService {
  static const int defaultUdpPort = 45845;
  static const String multicastAddress = '239.255.45.84';
  static const String encHeaderName = 'x-finfinfin-enc';
  static const String encHeaderValue = 'v1';

  final LedgerEngine engine;
  final AppSettings Function() settingsProvider;
  final Future<void> Function(List<LedgerEntry> changedEntries) onPersistRemoteChanges;
  final Future<void> Function(RemoteCategoryUpdate update)? onMergeRemoteCategories;
  final void Function(String message)? onLog;
  final void Function()? onPeersOrSyncChanged;
  final bool enableNativeBridge;

  final InternetAddress bindAddress;
  final int udpPort;
  final Duration beaconInterval;
  final List<InternetAddress> _extraBroadcastTargets = <InternetAddress>[];
  final List<({InternetAddress address, int port})> explicitUdpPeers =
      <({InternetAddress address, int port})>[];

  HttpServer? _httpServer;
  RawDatagramSocket? _udpSocket;
  Timer? _beaconTimer;
  HttpClient? _httpClient;
  PlatformNetworkBridge? _nativeBridge;

  HttpClient get _client => _httpClient ??= (HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..findProxy = ((_) => 'DIRECT'));

  final Map<String, SyncPeer> _peers = <String, SyncPeer>{};
  final Map<String, _PeerWatermark> _watermarks = <String, _PeerWatermark>{};
  final Set<String> _inFlightPeerIds = <String>{};
  final Map<String, int> _lastAutoSyncAttemptMs = <String, int>{};

  bool _running = false;

  LanSyncService({
    required this.engine,
    required this.settingsProvider,
    required this.onPersistRemoteChanges,
    this.onMergeRemoteCategories,
    this.onLog,
    this.onPeersOrSyncChanged,
    InternetAddress? bindAddress,
    this.udpPort = defaultUdpPort,
    this.beaconInterval = const Duration(seconds: 3),
    this.enableNativeBridge = true,
  }) : bindAddress = bindAddress ?? InternetAddress.anyIPv4;

  bool get isRunning => _running;
  int? get httpPort => _httpServer?.port;
  int? get boundUdpPort => _udpSocket?.port;

  List<SyncPeer> get peers {
    final list = _peers.values.toList(growable: false);
    list.sort((a, b) => b.lastSeenMillis.compareTo(a.lastSeenMillis));
    return list;
  }

  void addExplicitUdpPeer(InternetAddress address, int port) {
    final exists = explicitUdpPeers.any(
      (p) => p.address.address == address.address && p.port == port,
    );
    if (!exists) {
      explicitUdpPeers.add((address: address, port: port));
    }
  }

  Future<void> start() async {
    if (_running) return;
    _running = true;

    _httpServer = await HttpServer.bind(bindAddress, 0);
    _httpServer!.listen(_handleHttpRequest, onError: (Object err) {
      onLog?.call('HTTP server error: $err');
    });

    if (enableNativeBridge && !bindAddress.isLoopback) {
      final settings = settingsProvider();
      _nativeBridge ??= PlatformNetworkBridge(
        onBonjourPeerResolved: (host, port, nodeId, ledgerId) {
          unawaited(registerDiscoveredTcpPeer(host, port));
        },
      );
      await _nativeBridge!.acquireMulticastLock();
      await _nativeBridge!.startBonjour(
        nodeId: settings.nodeId,
        ledgerId: settings.ledgerId,
        tcpPort: _httpServer!.port,
      );
    }

    await _discoverBroadcastTargets();

    try {
      _udpSocket = await RawDatagramSocket.bind(
        bindAddress,
        udpPort,
        reuseAddress: true,
      );
      _udpSocket!.broadcastEnabled = true;
      try {
        if (bindAddress.address == InternetAddress.anyIPv4.address) {
          _udpSocket!.joinMulticast(InternetAddress(multicastAddress));
        }
      } catch (_) {
        // Multicast join is best-effort; broadcast still works on most LANs.
      }
      _udpSocket!.listen(_handleUdpEvent, onError: (Object err) {
        onLog?.call('UDP error: $err');
      });
    } catch (e) {
      onLog?.call('UDP discovery unavailable on port $udpPort: $e');
    }

    _beaconTimer = Timer.periodic(beaconInterval, (_) {
      broadcastBeacon();
    });
    broadcastBeacon();
    onPeersOrSyncChanged?.call();
  }

  Future<void> stop() async {
    _running = false;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    await _nativeBridge?.stopBonjour();
    await _nativeBridge?.releaseMulticastLock();
    _udpSocket?.close();
    _udpSocket = null;
    await _httpServer?.close(force: true);
    _httpServer = null;
    _httpClient?.close(force: true);
    _httpClient = null;
  }

  Future<void> _discoverBroadcastTargets() async {
    _extraBroadcastTargets.clear();
    if (bindAddress.isLoopback) {
      _extraBroadcastTargets.add(InternetAddress.loopbackIPv4);
      return;
    }
    _extraBroadcastTargets.add(InternetAddress('255.255.255.255'));
    _extraBroadcastTargets.add(InternetAddress(multicastAddress));
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4) {
            final subnetBroadcast =
                InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255');
            if (!_extraBroadcastTargets.contains(subnetBroadcast)) {
              _extraBroadcastTargets.add(subnetBroadcast);
            }
          }
        }
      }
    } catch (_) {
      // Best-effort subnet enumeration.
    }
  }

  /// Immediately announces current `stateDigest` on the network so peers pull/push
  /// changes right after any local edit.
  void broadcastBeacon() {
    if (!_running || _udpSocket == null || _httpServer == null) return;
    final settings = settingsProvider();
    final masterKey = LanSyncCrypto.deriveMasterKey(
      settings.ledgerId,
      passphrase: settings.syncPassphrase,
    );
    final tcpPort = _httpServer!.port;
    final entryCount = engine.activeEntryCount;
    final digest = engine.stateDigest;
    final sig = LanSyncCrypto.signBeacon(
      masterKey: masterKey,
      nodeId: settings.nodeId,
      ledgerId: settings.ledgerId,
      tcpPort: tcpPort,
      entryCount: entryCount,
      stateDigest: digest,
    );
    final payload = utf8.encode(
      jsonEncode(<String, dynamic>{
        'v': 2,
        'nodeId': settings.nodeId,
        'nodeName': settings.nodeName,
        'ledgerId': settings.ledgerId,
        'tcpPort': tcpPort,
        'entryCount': entryCount,
        'stateDigest': digest,
        'sig': sig,
      }),
    );

    if (udpPort > 0) {
      for (final target in _extraBroadcastTargets) {
        try {
          _udpSocket!.send(payload, target, udpPort);
        } catch (_) {}
      }
    }
    for (final peer in explicitUdpPeers) {
      try {
        _udpSocket!.send(payload, peer.address, peer.port);
      } catch (_) {}
    }
  }

  void _handleUdpEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read || _udpSocket == null) return;
    while (true) {
      final datagram = _udpSocket!.receive();
      if (datagram == null) break;
      try {
        final raw = jsonDecode(utf8.decode(datagram.data));
        if (raw is! Map<String, dynamic>) continue;
        final String? nodeId = raw['nodeId'] as String?;
        final String? nodeName = raw['nodeName'] as String?;
        final String? ledgerId = raw['ledgerId'] as String?;
        final int? tcpPort = (raw['tcpPort'] as num?)?.toInt();
        final int entryCount = (raw['entryCount'] as num?)?.toInt() ?? 0;
        final int stateDigest = (raw['stateDigest'] as num?)?.toInt() ?? 0;
        final String? sig = raw['sig'] as String?;

        if (nodeId == null || ledgerId == null || tcpPort == null) continue;
        final settings = settingsProvider();
        if (nodeId == settings.nodeId) continue;
        if (ledgerId != settings.ledgerId) continue;

        final masterKey = LanSyncCrypto.deriveMasterKey(
          settings.ledgerId,
          passphrase: settings.syncPassphrase,
        );
        final validSig = LanSyncCrypto.verifyBeacon(
          masterKey: masterKey,
          nodeId: nodeId,
          ledgerId: ledgerId,
          tcpPort: tcpPort,
          entryCount: entryCount,
          stateDigest: stateDigest,
          signatureHex: sig,
        );
        if (!validSig) {
          onLog?.call('Ignored unauthenticated beacon from $nodeName');
          continue;
        }

        final now = DateTime.now().millisecondsSinceEpoch;
        final existing = _peers[nodeId];
        final updatedPeer = (existing ??
                SyncPeer(
                  nodeId: nodeId,
                  nodeName: nodeName ?? 'Peer',
                  ledgerId: ledgerId,
                  address: datagram.address.address,
                  tcpPort: tcpPort,
                  lastSeenMillis: now,
                  entryCount: entryCount,
                  stateDigest: stateDigest,
                ))
            .copyWith(
          nodeName: nodeName ?? 'Peer',
          address: datagram.address.address,
          tcpPort: tcpPort,
          lastSeenMillis: now,
          entryCount: entryCount,
          stateDigest: stateDigest,
        );
        _peers[nodeId] = updatedPeer;
        onPeersOrSyncChanged?.call();

        if (settings.autoSyncEnabled && stateDigest != engine.stateDigest) {
          _maybeTriggerAutoSync(updatedPeer);
        }
      } catch (_) {
        // Ignore malformed UDP datagrams from unrelated LAN services.
      }
    }
  }

  void _maybeTriggerAutoSync(SyncPeer peer) {
    if (_inFlightPeerIds.contains(peer.nodeId)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final lastAttempt = _lastAutoSyncAttemptMs[peer.nodeId] ?? 0;
    if (now - lastAttempt < 400) return;
    _lastAutoSyncAttemptMs[peer.nodeId] = now;
    unawaited(syncWithPeer(peer));
  }

  /// Registers a peer discovered via native Bonjour/mDNS (`_finfinfin._tcp`)
  /// and automatically triggers encrypted sync if enabled.
  Future<void> registerDiscoveredTcpPeer(String host, int port) async {
    if (!_running) return;
    try {
      final settings = settingsProvider();
      if (!settings.autoSyncEnabled) return;
      await connectAndSyncManual(host, port);
    } catch (e) {
      onLog?.call('Bonjour peer sync error ($host:$port): $e');
    }
  }

  /// Manually connects to a peer at `host:port` (e.g. when AP isolation
  /// blocks UDP broadcasts) and immediately performs a bidirectional sync.
  Future<SyncPeer?> connectAndSyncManual(String host, int port) async {
    final uri = Uri(scheme: 'http', host: host, port: port, path: '/api/v1/hello');
    final req = await _client.getUrl(uri);
    final res = await req.close();
    if (res.statusCode != HttpStatus.ok) {
      throw HttpException('Peer returned HTTP ${res.statusCode}', uri: uri);
    }
    final body = await res.transform(utf8.decoder).join();
    final info = jsonDecode(body) as Map<String, dynamic>;
    final settings = settingsProvider();
    final String peerLedgerId = (info['ledgerId'] as String?) ?? '';
    if (peerLedgerId != settings.ledgerId) {
      throw StateError(
        'Ledger ID mismatch: peer is on "$peerLedgerId", local is "${settings.ledgerId}".',
      );
    }
    final peer = SyncPeer(
      nodeId: info['nodeId'] as String,
      nodeName: (info['nodeName'] as String?) ?? host,
      ledgerId: peerLedgerId,
      address: host,
      tcpPort: port,
      lastSeenMillis: DateTime.now().millisecondsSinceEpoch,
      entryCount: (info['entryCount'] as num?)?.toInt() ?? 0,
      stateDigest: (info['stateDigest'] as num?)?.toInt() ?? 0,
    );
    _peers[peer.nodeId] = peer;
    onPeersOrSyncChanged?.call();
    await syncWithPeer(peer);
    return _peers[peer.nodeId];
  }

  /// Performs an incremental bidirectional delta sync with [peer].
  Future<void> syncWithPeer(SyncPeer peer) async {
    if (!_running || _inFlightPeerIds.contains(peer.nodeId)) return;
    _inFlightPeerIds.add(peer.nodeId);
    _peers[peer.nodeId] = peer.copyWith(isSyncing: true, clearLastSyncError: true);
    onPeersOrSyncChanged?.call();

    try {
      final settings = settingsProvider();
      final watermark =
          _watermarks.putIfAbsent(peer.nodeId, () => _PeerWatermark());
      final int preSyncSeq = engine.currentSeq;
      final List<LedgerEntry> outboundDelta =
          engine.entriesSinceSeq(watermark.lastSentLocalSeq);

      final requestPayload = <String, dynamic>{
        'nodeId': settings.nodeId,
        'nodeName': settings.nodeName,
        'ledgerId': settings.ledgerId,
        'clientKnownServerSeq': watermark.lastKnownRemoteSeq,
        'deltaEntries':
            outboundDelta.map((e) => e.toJson()).toList(growable: false),
        'expenseCategories': settings.expenseCategories,
        'incomeCategories': settings.incomeCategories,
        'expenseCategoryLimitsCents': settings.expenseCategoryLimitsCents,
      };

      final masterKey = LanSyncCrypto.deriveMasterKey(
        settings.ledgerId,
        passphrase: settings.syncPassphrase,
      );
      final compressedBody =
          Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(requestPayload))));
      final encryptedBody =
          LanSyncCrypto.encryptAndAuthenticate(compressedBody, masterKey);
      final uri = Uri(
        scheme: 'http',
        host: peer.address,
        port: peer.tcpPort,
        path: '/api/v1/sync',
      );
      final req = await _client.postUrl(uri);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
      req.headers.set(encHeaderName, encHeaderValue);
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
      req.add(encryptedBody);

      final res = await req.close();
      final rawBytes = await res.fold<List<int>>(
        <int>[],
        (prev, chunk) => prev..addAll(chunk),
      );
      if (res.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Sync failed with HTTP ${res.statusCode}',
          uri: uri,
        );
      }

      final decryptedBytes = LanSyncCrypto.decryptAndVerify(
        Uint8List.fromList(rawBytes),
        masterKey,
      );
      final decodedStr = utf8.decode(gzip.decode(decryptedBytes));
      final map = jsonDecode(decodedStr) as Map<String, dynamic>;

      final List<dynamic> rawIncoming =
          (map['serverDeltaEntries'] as List<dynamic>?) ?? const <dynamic>[];
      final List<LedgerEntry> incoming = rawIncoming
          .map((e) => LedgerEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(growable: false);

      if (incoming.isNotEmpty) {
        final mergeResult = engine.mergeEntries(incoming);
        if (mergeResult.changedEntries.isNotEmpty) {
          await onPersistRemoteChanges(mergeResult.changedEntries);
        }
      }

      if (onMergeRemoteCategories != null) {
        await onMergeRemoteCategories!(
          RemoteCategoryUpdate(
            expenseCategories: List<String>.from(
              (map['expenseCategories'] as List<dynamic>?) ?? const <String>[],
            ),
            incomeCategories: List<String>.from(
              (map['incomeCategories'] as List<dynamic>?) ?? const <String>[],
            ),
            expenseCategoryLimitsCents: Map<String, int>.fromEntries(
              ((map['expenseCategoryLimitsCents'] as Map<String, dynamic>?) ??
                      const <String, dynamic>{})
                  .entries
                  .map((e) => MapEntry(e.key, (e.value as num).toInt())),
            ),
          ),
        );
      }

      watermark.lastSentLocalSeq = preSyncSeq;
      watermark.lastKnownRemoteSeq =
          (map['newServerSeq'] as num?)?.toInt() ?? watermark.lastKnownRemoteSeq;

      final now = DateTime.now().millisecondsSinceEpoch;
      final remoteDigest =
          (map['stateDigest'] as num?)?.toInt() ?? engine.stateDigest;
      _peers[peer.nodeId] = (_peers[peer.nodeId] ?? peer).copyWith(
        isSyncing: false,
        lastSyncedAtMillis: now,
        lastSeenMillis: now,
        stateDigest: remoteDigest,
        entryCount: (map['entryCount'] as num?)?.toInt() ??
            engine.activeEntryCount,
        clearLastSyncError: true,
      );
      onPeersOrSyncChanged?.call();

      // If a conflict/collision generated a local state adjustment during merge,
      // announce immediately so the peer pulls that deterministic adjustment.
      if (remoteDigest != engine.stateDigest) {
        broadcastBeacon();
      }
    } catch (e) {
      _peers[peer.nodeId] = (_peers[peer.nodeId] ?? peer).copyWith(
        isSyncing: false,
        lastSyncError: e.toString(),
      );
      onPeersOrSyncChanged?.call();
      onLog?.call('Sync with ${peer.nodeName} failed: $e');
    } finally {
      _inFlightPeerIds.remove(peer.nodeId);
    }
  }

  Future<void> _handleHttpRequest(HttpRequest req) async {
    try {
      final settings = settingsProvider();

      if (req.method == 'GET' && req.uri.path == '/api/v1/hello') {
        final payload = jsonEncode(<String, dynamic>{
          'nodeId': settings.nodeId,
          'nodeName': settings.nodeName,
          'ledgerId': settings.ledgerId,
          'entryCount': engine.activeEntryCount,
          'stateDigest': engine.stateDigest,
          'currentSeq': engine.currentSeq,
        });
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.json;
        req.response.write(payload);
        await req.response.close();
        return;
      }

      if (req.method == 'POST' && req.uri.path == '/api/v1/sync') {
        final rawBytes = await req.fold<List<int>>(
          <int>[],
          (prev, chunk) => prev..addAll(chunk),
        );
        final masterKey = LanSyncCrypto.deriveMasterKey(
          settings.ledgerId,
          passphrase: settings.syncPassphrase,
        );
        if (req.headers.value(encHeaderName) != encHeaderValue) {
          req.response.statusCode = HttpStatus.unauthorized;
          req.response.write('Encrypted sync protocol v1 required');
          await req.response.close();
          return;
        }
        final Uint8List decryptedBytes;
        try {
          decryptedBytes = LanSyncCrypto.decryptAndVerify(
            Uint8List.fromList(rawBytes),
            masterKey,
          );
        } on FormatException catch (e) {
          req.response.statusCode = HttpStatus.unauthorized;
          req.response.write(e.message);
          await req.response.close();
          return;
        }
        final bodyStr = utf8.decode(gzip.decode(decryptedBytes));
        final map = jsonDecode(bodyStr) as Map<String, dynamic>;

        final String peerNodeId = (map['nodeId'] as String?) ?? '';
        final String peerNodeName = (map['nodeName'] as String?) ?? 'Peer';
        final String peerLedgerId = (map['ledgerId'] as String?) ?? '';
        if (peerLedgerId != settings.ledgerId) {
          req.response.statusCode = HttpStatus.conflict;
          req.response.write('Ledger ID mismatch');
          await req.response.close();
          return;
        }

        final int clientKnownServerSeq =
            (map['clientKnownServerSeq'] as num?)?.toInt() ?? 0;
        final List<dynamic> rawDelta =
            (map['deltaEntries'] as List<dynamic>?) ?? const <dynamic>[];
        final List<LedgerEntry> incoming = rawDelta
            .map((e) => LedgerEntry.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(growable: false);

        final Map<String, int> sentHashesById = <String, int>{
          for (final item in incoming) item.id: item.versionHash,
        };

        if (incoming.isNotEmpty) {
          final mergeResult = engine.mergeEntries(incoming);
          if (mergeResult.changedEntries.isNotEmpty) {
            await onPersistRemoteChanges(mergeResult.changedEntries);
          }
        }

        if (onMergeRemoteCategories != null) {
          await onMergeRemoteCategories!(
            RemoteCategoryUpdate(
              expenseCategories: List<String>.from(
                (map['expenseCategories'] as List<dynamic>?) ??
                    const <String>[],
              ),
              incomeCategories: List<String>.from(
                (map['incomeCategories'] as List<dynamic>?) ??
                    const <String>[],
              ),
              expenseCategoryLimitsCents: Map<String, int>.fromEntries(
                ((map['expenseCategoryLimitsCents'] as Map<String, dynamic>?) ??
                        const <String, dynamic>{})
                    .entries
                    .map((e) => MapEntry(e.key, (e.value as num).toInt())),
              ),
            ),
          );
        }

        // Send only entries newer than clientKnownServerSeq whose hash differs
        // from what the peer just sent us in this very request.
        final List<LedgerEntry> candidates =
            engine.entriesSinceSeq(clientKnownServerSeq);
        final List<LedgerEntry> outbound = candidates.where((e) {
          final sentHash = sentHashesById[e.id];
          return sentHash == null || sentHash != e.versionHash;
        }).toList(growable: false);

        final updatedSettings = settingsProvider();
        final responseMap = <String, dynamic>{
          'serverNodeId': updatedSettings.nodeId,
          'serverNodeName': updatedSettings.nodeName,
          'newServerSeq': engine.currentSeq,
          'entryCount': engine.activeEntryCount,
          'stateDigest': engine.stateDigest,
          'serverDeltaEntries':
              outbound.map((e) => e.toJson()).toList(growable: false),
          'expenseCategories': updatedSettings.expenseCategories,
          'incomeCategories': updatedSettings.incomeCategories,
          'expenseCategoryLimitsCents':
              updatedSettings.expenseCategoryLimitsCents,
        };

        final now = DateTime.now().millisecondsSinceEpoch;
        if (peerNodeId.isNotEmpty && _peers.containsKey(peerNodeId)) {
          _peers[peerNodeId] = _peers[peerNodeId]!.copyWith(
            nodeName: peerNodeName,
            lastSyncedAtMillis: now,
            lastSeenMillis: now,
            clearLastSyncError: true,
          );
        }

        final compressed =
            Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(responseMap))));
        final encrypted =
            LanSyncCrypto.encryptAndAuthenticate(compressed, masterKey);
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.binary;
        req.response.headers.set(encHeaderName, encHeaderValue);
        req.response.add(encrypted);
        await req.response.close();
        onPeersOrSyncChanged?.call();
        return;
      }

      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    } catch (e) {
      onLog?.call('HTTP request handler error: $e');
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        req.response.write(e.toString());
        await req.response.close();
      } catch (_) {}
    }
  }
}
