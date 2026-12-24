import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, NetServiceDelegate, NetServiceBrowserDelegate {
  private let channelName = "io.github.arcticascetic.finfinfin/network"
  private let serviceType = "_finfinfin._tcp."
  private let serviceDomain = "local."

  private var networkChannel: FlutterMethodChannel?
  private var publishedService: NetService?
  private var serviceBrowser: NetServiceBrowser?
  private var resolvingServices: [NetService] = []
  private var localNodeId: String = ""
  private var localLedgerId: String = ""

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(name: channelName, binaryMessenger: controller.binaryMessenger)
      self.networkChannel = channel
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result(false)
          return
        }
        switch call.method {
        case "startBonjour":
          let args = call.arguments as? [String: Any] ?? [:]
          let nodeId = args["nodeId"] as? String ?? ""
          let ledgerId = args["ledgerId"] as? String ?? ""
          let tcpPort = args["tcpPort"] as? Int ?? 0
          self.startBonjour(nodeId: nodeId, ledgerId: ledgerId, tcpPort: tcpPort)
          result(true)
        case "stopBonjour":
          self.stopBonjour()
          result(true)
        case "acquireMulticastLock", "releaseMulticastLock":
          // Not applicable on iOS; discovery uses Bonjour (NetService).
          result(false)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func startBonjour(nodeId: String, ledgerId: String, tcpPort: Int) {
    stopBonjour()
    guard tcpPort > 0 else { return }

    localNodeId = nodeId
    localLedgerId = ledgerId

    let shortId = String(nodeId.prefix(8))
    let service = NetService(
      domain: serviceDomain,
      type: serviceType,
      name: "FinFinFin-\(shortId)",
      port: Int32(tcpPort)
    )
    service.delegate = self
    let txtData: [String: Data] = [
      "nodeId": Data(nodeId.utf8),
      "ledgerId": Data(ledgerId.utf8),
    ]
    service.setTXTRecord(NetService.data(fromTXTRecord: txtData))
    service.publish()
    publishedService = service

    let browser = NetServiceBrowser()
    browser.delegate = self
    browser.searchForServices(ofType: serviceType, inDomain: serviceDomain)
    serviceBrowser = browser
  }

  private func stopBonjour() {
    serviceBrowser?.stop()
    serviceBrowser = nil
    for s in resolvingServices {
      s.stop()
    }
    resolvingServices.removeAll()
    publishedService?.stop()
    publishedService = nil
  }

  // MARK: - NetServiceBrowserDelegate

  func netServiceBrowser(
    _ browser: NetServiceBrowser,
    didFind service: NetService,
    moreComing: Bool
  ) {
    service.delegate = self
    resolvingServices.append(service)
    service.resolve(withTimeout: 5.0)
  }

  func netServiceBrowser(
    _ browser: NetServiceBrowser,
    didRemove service: NetService,
    moreComing: Bool
  ) {
    resolvingServices.removeAll { $0 === service }
  }

  // MARK: - NetServiceDelegate

  func netServiceDidResolveAddress(_ sender: NetService) {
    defer { resolvingServices.removeAll { $0 === sender } }

    guard sender.port > 0, let addresses = sender.addresses else { return }
    var peerNodeId = ""
    var peerLedgerId = ""
    if let txtData = sender.txtRecordData() {
      let dict = NetService.dictionary(fromTXTRecord: txtData)
      if let d = dict["nodeId"] { peerNodeId = String(data: d, encoding: .utf8) ?? "" }
      if let d = dict["ledgerId"] { peerLedgerId = String(data: d, encoding: .utf8) ?? "" }
    }
    if peerNodeId == localNodeId { return }
    if !localLedgerId.isEmpty && !peerLedgerId.isEmpty && peerLedgerId != localLedgerId { return }

    guard let ipv4 = extractIPv4(from: addresses) else { return }
    networkChannel?.invokeMethod(
      "onBonjourPeerResolved",
      arguments: [
        "host": ipv4,
        "port": sender.port,
        "nodeId": peerNodeId,
        "ledgerId": peerLedgerId,
      ]
    )
  }

  func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
    resolvingServices.removeAll { $0 === sender }
  }

  private func extractIPv4(from addresses: [Data]) -> String? {
    for data in addresses {
      var result: String?
      data.withUnsafeBytes { rawBuffer in
        guard let baseAddress = rawBuffer.baseAddress else { return }
        let sockaddrPtr = baseAddress.assumingMemoryBound(to: sockaddr.self)
        if sockaddrPtr.pointee.sa_family == sa_family_t(AF_INET) {
          var addrIn = baseAddress.assumingMemoryBound(to: sockaddr_in.self).pointee
          var hostBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
          if inet_ntop(AF_INET, &addrIn.sin_addr, &hostBuffer, socklen_t(INET_ADDRSTRLEN)) != nil {
            result = String(cString: hostBuffer)
          }
        }
      }
      if let ip = result, ip != "0.0.0.0" {
        return ip
      }
    }
    return nil
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    stopBonjour()
    super.applicationWillTerminate(application)
  }
}
