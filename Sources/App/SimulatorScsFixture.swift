// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && os(iOS) && targetEnvironment(simulator)
  import CardCore
  import Foundation
  import Network
  import Security

  /// The test harness owns a short-lived TLS identity and a separate
  /// loopback site.
  ///
  /// Both modes accept requests only from that site.
  internal struct SimulatorScsFixture {
    private struct Configuration: Decodable {
      let sitePort: UInt16
      let servicePort: UInt16
      let safari: Bool
    }

    internal let safari: Bool
    internal let origin: String
    internal let parameters: NWParameters

    internal init() throws {
      let folder = FileManager.default.temporaryDirectory.appending(path: "fi.refineid.scs-test")
      let config = try JSONDecoder().decode(
        Configuration.self, from: Data(contentsOf: folder.appending(path: "ports.json")))
      let bundle = folder.appending(path: "server.p12")
      let data = try Data(contentsOf: bundle)
      try FileManager.default.removeItem(at: bundle)
      guard config.sitePort != 0, config.servicePort != 0,
        config.sitePort != config.servicePort,
        let port = NWEndpoint.Port(rawValue: config.servicePort),
        let identity = Self.localIdentity(data)
      else { throw ScsBackendFailure.signingUnavailable("invalid simulator fixture") }
      safari = config.safari
      origin = "https://127.0.0.1:\(config.sitePort)"
      let tls = NWProtocolTLS.Options()
      sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
      parameters = NWParameters(tls: tls)
      parameters.allowLocalEndpointReuse = false
      parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)
    }

    private static func localIdentity(_ data: Data) -> sec_identity_t? {
      let options = [kSecImportExportPassphrase as String: ""] as CFDictionary
      var items: CFArray?
      guard SecPKCS12Import(data as CFData, options, &items) == errSecSuccess,
        let first = (items as? [[String: Any]])?.first,
        let item = first[kSecImportItemIdentity as String] as CFTypeRef?,
        CFGetTypeID(item) == SecIdentityGetTypeID()
      else { return nil }
      return sec_identity_create(unsafeDowncast(item as AnyObject, to: SecIdentity.self))
    }
  }
#endif
