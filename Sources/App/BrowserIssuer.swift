// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_REMOTE_CARD && (targetEnvironment(simulator) || os(macOS))
  import CardCore
  import CryptoTokenKit
  import Darwin
  import Foundation
  import Security

  /// A test simulator may need the public intermediate on the token
  /// to satisfy Safari's client certificate filter.
  internal enum BrowserIssuer {
    private static let maximumBytes = 65_536

    internal static func provisioned(for leaf: Data) -> TKTokenKeychainCertificate? {
      guard
        let support = FileManager.default.urls(
          for: .applicationSupportDirectory, in: .userDomainMask
        ).first
      else { return nil }
      let url = support.appending(path: "fi.refineid.rapp-issuer.cer")
      let descriptor = url.withUnsafeFileSystemRepresentation { path in
        path.map { Darwin.open($0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW) } ?? -1
      }
      guard descriptor >= 0 else { return nil }
      let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
      var info = stat()
      guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
        let data = try? file.read(upToCount: maximumBytes + 1), data.count <= maximumBytes
      else { return nil }
      return item(data, for: leaf, at: Date())
    }

    internal static func item(
      _ issuer: Data, for leaf: Data, at date: Date
    ) -> TKTokenKeychainCertificate? {
      guard IssuerCertificate.presents(issuer, for: leaf, at: date),
        let certificate = SecCertificateCreateWithData(nil, issuer as CFData)
      else { return nil }
      return TKTokenKeychainCertificate(
        certificate: certificate, objectID: CardTokenNamespace.issuerCertificateObjectID)
    }
  }
#endif
