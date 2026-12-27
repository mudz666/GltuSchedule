import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit
import Foundation
import Network
import Security

enum Vault {
  static func query(_ name: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.ltyksa.gltuschedule.mac", kSecAttrAccount as String: name,
    ]
  }
  static func read(_ name: String) throws -> Data? {
    var q = query(name)
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    let result = SecItemCopyMatching(q as CFDictionary, &item)
    guard result == errSecSuccess || result == errSecItemNotFound else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(result))
    }
    return item as? Data
  }
  static func set(_ name: String, _ data: Data?) throws {
    var q = query(name)
    guard let data else {
      let result = SecItemDelete(q as CFDictionary)
      if result != errSecSuccess && result != errSecItemNotFound {
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(result))
      }
      return
    }
    let patch = [kSecValueData as String: data]
    var status = SecItemUpdate(q as CFDictionary, patch as CFDictionary)
    if status == errSecItemNotFound {
      q[kSecValueData as String] = data
      status = SecItemAdd(q as CFDictionary, nil)
    }
    if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
  }
  static func identity() throws -> (SecIdentity, String) {
    // The per-installation passphrase and identity are both protected by Keychain.
    let secret = try read("passphrase") ?? Data(UUID().uuidString.utf8)
    let password = String(decoding: secret, as: UTF8.self)
    let bytes: Data
    if let saved = try read("server") {
      bytes = saved
    } else {
      let fm = FileManager.default
      let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(
        at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      defer { try? fm.removeItem(at: dir) }
      func run(_ args: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        task.currentDirectoryURL = dir
        task.arguments = args
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        if task.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }
      }
      try run([
        "req", "-new", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650", "-subj",
        "/CN=GLTU Schedule", "-keyout", "key.pem", "-out", "cert.pem",
      ])
      try secret.write(to: dir.appendingPathComponent("pass"), options: .atomic)
      try run([
        "pkcs12", "-export", "-in", "cert.pem", "-inkey", "key.pem", "-out", "identity.p12",
        "-passout", "file:pass",
      ])
      bytes = try Data(contentsOf: dir.appendingPathComponent("identity.p12"))
      try set("passphrase", secret)
      try set("server", bytes)
    }
    var list: CFArray?
    var opts: [String: Any] = [kSecImportExportPassphrase as String: password]
    if #available(macOS 15.0, *) { opts[kSecImportToMemoryOnly as String] = true }
    let status = SecPKCS12Import(bytes as CFData, opts as CFDictionary, &list)
    guard status == errSecSuccess, let first = (list as? [[String: Any]])?.first,
      let raw = first[kSecImportItemIdentity as String]
    else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    let identity = raw as! SecIdentity
    var cert: SecCertificate?
    SecIdentityCopyCertificate(identity, &cert)
    guard let cert else { throw CocoaError(.fileReadCorruptFile) }
    return (
      identity,
      SHA256.hash(data: SecCertificateCopyData(cert) as Data).map { String(format: "%02x", $0) }
        .joined()
    )
  }
}

final class Receiver {
  var update: (String) -> Void = { _ in }
  var accept: (Agenda, String) throws -> Void = { _, _ in }
  var paired: () -> Void = {}
  private var listener: NWListener?
  private var active: NWConnection?
  private var pin = ""
  private var code = ""
  private var expires = Date.distantPast
  private var clients = [ObjectIdentifier: NWConnection]()
  func start() throws {
    guard listener == nil else { return }
    let (identity, hash) = try Vault.identity()
    pin = hash
    let tls = NWProtocolTLS.Options()
    sec_protocol_options_set_local_identity(
      tls.securityProtocolOptions, sec_identity_create(identity)!)
    let params = NWParameters(tls: tls)
    let ws = NWProtocolWebSocket.Options()
    ws.autoReplyPing = true
    ws.maximumMessageSize = 8 * 1024 * 1024
    params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
    let server = try NWListener(using: params)
    server.service = .init(name: "GLTU-" + String(pin.prefix(12)), type: "_gltuschedule._tcp")
    server.newConnectionHandler = { [weak self] c in self?.listen(c) }
    server.stateUpdateHandler = { [weak self] state in
      if case .failed(let err) = state {
        self?.listener = nil
        self?.update(err.localizedDescription)
      }
    }
    listener = server
    server.start(queue: .main)
  }
  func qr() throws -> NSImage {
    try start()
    code = UUID().uuidString + UUID().uuidString
    expires = Date().addingTimeInterval(120)
    let generator = CIFilter.qrCodeGenerator()
    generator.message = try JSONSerialization.data(withJSONObject: [
      "version": 1, "service": "GLTU-" + String(pin.prefix(12)), "pin": pin, "code": code,
    ])
    let ci = generator.outputImage!.transformed(by: .init(scaleX: 6, y: 6))
    let image = NSImage(size: ci.extent.size)
    image.addRepresentation(NSCIImageRep(ciImage: ci))
    return image
  }
  func revoke() throws {
    try Vault.set("pair", nil)
    code = ""
    active?.cancel()
    active = nil
    update("已解绑")
  }
  func refresh() {
    if let active {
      send(active, ["type": "requestSnapshot"])
    } else {
      update("请在同一局域网打开手机课表，检查网络是否允许设备互访")
    }
  }
  private func listen(_ c: NWConnection) {
    guard clients.count < 8 else {
      c.cancel()
      return
    }
    let id = ObjectIdentifier(c)
    clients[id] = c
    c.stateUpdateHandler = { [weak self, weak c] state in
      guard let self, let c else { return }
      switch state {
      case .failed, .cancelled:
        self.clients.removeValue(forKey: id)
        if self.active === c {
          self.active = nil
          self.update("手机离线 · 使用本地课表")
        }
      default: break
      }
    }
    c.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self, weak c] in
      if let c, self?.active !== c { c.cancel() }
    }
    receive(c, nil)
  }
  private func send(_ c: NWConnection, _ message: [String: Any], close: Bool = false) {
    let ctx = NWConnection.ContentContext(
      identifier: "json", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
    c.send(
      content: try? JSONSerialization.data(withJSONObject: message), contentContext: ctx,
      isComplete: true,
      completion: .contentProcessed { err in if close || err != nil { c.cancel() } })
  }
  private func receive(_ c: NWConnection, _ source: String?) {
    c.receiveMessage { [weak self] data, ctx, _, error in
      guard let self, error == nil else {
        c.cancel()
        return
      }
      if let meta = ctx?.protocolMetadata(definition: NWProtocolWebSocket.definition)
        as? NWProtocolWebSocket.Metadata
      {
        if meta.opcode == .ping || meta.opcode == .pong {
          self.receive(c, source)
          return
        }
      }
      guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else {
        c.cancel()
        return
      }
      do {
        if let source {
          guard c === self.active, obj["type"] as? String == "snapshot" else {
            c.cancel()
            return
          }
          let a = try JSONDecoder().decode(Agenda.self, from: data)
          try self.accept(a, source)
          self.send(c, ["type": "ack", "revision": a.revision])
          self.receive(c, source)
        } else {
          guard obj["type"] as? String == "hello", let source = obj["sourceId"] as? String,
            UUID(uuidString: source) != nil,
            let credential = obj["credential"] as? String
          else {
            c.cancel()
            return
          }
          var response = ["type": "ready"]
          if !self.code.isEmpty && credential == self.code && Date() < self.expires {
            let token = UUID().uuidString + UUID().uuidString
            try Vault.set("pair", Data((source + token).utf8))
            self.code = ""
            response["token"] = token
            self.paired()
          } else if try Vault.read("pair") != Data((source + credential).utf8) {
            self.send(c, ["type": "error"], close: true)
            return
          }
          self.active?.cancel()
          self.active = c
          self.send(c, response)
          self.receive(c, source)
        }
      } catch {
        self.send(c, ["type": "error"], close: true)
        self.update("同步未完成，保留上次数据")
      }
    }
  }
}
