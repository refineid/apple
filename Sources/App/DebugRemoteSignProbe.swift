// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && (os(iOS) || os(macOS)) && REFINEID_REMOTE_CARD

  import CardCore
  import Foundation
  import RappEngine
  import Security

  /// Asks the paired phone for one browser-authentication signature.
  ///
  /// The same request CryptoTokenKit makes when a website asks for the
  /// card, run from the app instead of the token extension: the extension
  /// has no console, so a failure there is a number and nothing else,
  /// while this reports which step refused and how long it took.
  ///
  /// DEBUG only. The digest is this device's own bytes, never a page's.
  internal enum DebugRemoteSignProbe {
    // MARK: Static Properties

    /// What a second is, where the elapsed line wants milliseconds.
    private static let millisecondsPerSecond = 1_000

    // MARK: Static Functions

    /// Runs one signature over the relay and reports what came back.
    internal static func report() -> DebugModeReport {
      var lines = ["remote-sign: asking the paired device"]
      let started = Date()
      do {
        #if os(macOS)
          let displayContext = "macOS CryptoTokenKit"
        #else
          let displayContext = "iOS CryptoTokenKit"
        #endif
        let (pairing, leaf) = try RappPersistentRequesterClient.readIdentity()
        let parameters = WebEidCrypto.authParameters(for: leaf.keyProfile)
        let bytes = Data("refineid remote sign probe".utf8)
        guard let digest = parameters.hashFunction.digest(bytes),
          let algorithm = RappOperationDriver.SignatureAlgorithm(parameters.cardAlgorithm),
          let certificate = SecCertificateCreateWithData(nil, leaf.leafDER as CFData),
          let key = SecCertificateCopyKey(certificate)
        else { throw RappRequesterClientError.protocolFailure }
        let client = RappPersistentRequesterClient(pairing: pairing, authentication: leaf)
        let response = try client.perform(
          .browserAuthentication(
            displayContext: displayContext,
            keyProfile: RappOperationDriver.KeyProfile(leaf.keyProfile),
            algorithm: algorithm, digest: digest))
        guard case .signature(let signature) = response,
          WebEidCrypto.verifyRawSignature(
            signature, overDigest: digest, hashFunction: parameters.hashFunction,
            profile: leaf.keyProfile, publicKey: key)
        else { throw RappRequesterClientError.unexpectedResult }
        lines.append("signature: \(signature.count) bytes")
        lines.append(elapsedLine(since: started))
        return DebugModeReport(lines: lines, succeeded: !signature.isEmpty)
      } catch {
        lines.append("FAIL: \(String(describing: error))")
        lines.append(elapsedLine(since: started))
        return DebugModeReport(lines: lines, succeeded: false)
      }
    }

    /// How long the whole request took, in milliseconds.
    private static func elapsedLine(since started: Date) -> String {
      let elapsed = Date().timeIntervalSince(started) * Double(millisecondsPerSecond)
      return "elapsed: \(Int(elapsed))ms"
    }
  }

#endif
