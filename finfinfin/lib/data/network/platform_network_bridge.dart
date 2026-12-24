import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Optional native networking bridge for Android `MulticastLock` and iOS
/// Bonjour (`_finfinfin._tcp`) discovery. Gracefully no-ops in unit tests and
/// on desktop platforms where standard UDP sockets work directly.
class PlatformNetworkBridge {
  static const MethodChannel _channel =
      MethodChannel('io.github.arcticascetic.finfinfin/network');

  final void Function(String host, int port, String nodeId, String ledgerId)?
      onBonjourPeerResolved;

  PlatformNetworkBridge({this.onBonjourPeerResolved}) {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onBonjourPeerResolved') {
      final args = call.arguments;
      if (args is Map) {
        final host = args['host'] as String?;
        final port = (args['port'] as num?)?.toInt();
        final nodeId = (args['nodeId'] as String?) ?? '';
        final ledgerId = (args['ledgerId'] as String?) ?? '';
        if (host != null && port != null && port > 0) {
          onBonjourPeerResolved?.call(host, port, nodeId, ledgerId);
        }
      }
    }
    return null;
  }

  Future<void> acquireMulticastLock() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('acquireMulticastLock');
    } catch (_) {
      // No-op if running headless or plugin channel not registered.
    }
  }

  Future<void> releaseMulticastLock() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('releaseMulticastLock');
    } catch (_) {}
  }

  Future<void> startBonjour({
    required String nodeId,
    required String ledgerId,
    required int tcpPort,
  }) async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      await _channel.invokeMethod<bool>(
        'startBonjour',
        <String, dynamic>{
          'nodeId': nodeId,
          'ledgerId': ledgerId,
          'tcpPort': tcpPort,
        },
      );
    } catch (_) {}
  }

  Future<void> stopBonjour() async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      await _channel.invokeMethod<bool>('stopBonjour');
    } catch (_) {}
  }
}
