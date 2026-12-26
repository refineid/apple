// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Darwin
import Foundation

/// Only a RAPP token can use this companion to a fresh-PIN lease.
/// A different filename keeps the containing app from claiming a Safari login.
extension WebEidFreshPinLeaseStore {
  /// One site binding without the challenge or any credential.
  public struct RemoteLogin: Codable, Equatable, Sendable {
    /// The HTTPS site validated by Safari.
    public let origin: WebEidOrigin
    /// The challenge hash for the selected key profile.
    public let nonceHash: Data
    /// The fingerprint of the authentication leaf Safari selected.
    public let certificateSHA256: Data
    private let leaseID: UUID
    private let expiresAt: Date

    internal init?(_ request: WebEidNativeCeremonyRunner.Request, lease: WebEidFreshPinLease) {
      let hash = WebEidCrypto.authParameters(for: request.profile).hashFunction
      guard request.remote, let nonce = hash.digest(Data(request.challengeNonce.utf8)) else {
        return nil
      }
      leaseID = lease.leaseID
      expiresAt = lease.expiresAt
      origin = request.origin
      nonceHash = nonce
      certificateSHA256 = Data(SHA256.hash(data: request.certificateDER))
    }

    internal func matches(
      lease: WebEidFreshPinLease, digest: Data, certificate: Data, profile: CardKeyProfile
    ) -> Bool {
      let hash = WebEidCrypto.authParameters(for: profile).hashFunction
      guard lease.leaseID == self.leaseID, lease.expiresAt == expiresAt,
        lease.matches(signingDigest: digest),
        certificateSHA256 == Data(SHA256.hash(data: certificate)),
        nonceHash.count == hash.digestByteCount, let site = hash.digest(Data(origin.value.utf8))
      else { return false }
      return hash.digest(site + nonceHash) == digest
    }
  }

  internal static let remotePrefix = "phone-login-"

  private func remoteURL(_ leaseID: UUID) -> URL? {
    directoryProvider()?.appendingPathComponent(
      Self.remotePrefix + leaseID.uuidString + WebEidValues.freshPinFileSuffix)
  }

  internal func stageRemoteLogin(
    _ request: WebEidNativeCeremonyRunner.Request, lease: WebEidFreshPinLease
  ) -> Bool {
    guard let url = remoteURL(lease.leaseID), let login = RemoteLogin(request, lease: lease),
      let bytes = try? JSONEncoder().encode(login)
    else { return false }
    return Self.writePrivateExclusive(bytes, to: url)
  }

  internal func removeRemoteLogin(_ leaseID: UUID) {
    if let url = remoteURL(leaseID) { _ = Darwin.unlink(url.path) }
  }

  /// Only the first callback may use the origin.
  ///
  /// A retry still sees the lease
  /// but cannot run a second phone operation or use the ordinary TLS path.
  public func claimRemoteLogin(
    lease: WebEidFreshPinLease, digest: Data, certificate: Data, profile: CardKeyProfile
  ) -> RemoteLogin? {
    guard let url = remoteURL(lease.leaseID),
      let bytes = Self.readPrivateData(at: url), Darwin.unlink(url.path) == 0,
      let login = try? JSONDecoder().decode(RemoteLogin.self, from: bytes),
      login.matches(lease: lease, digest: digest, certificate: certificate, profile: profile),
      WebEidTokenSignPolicy.evaluate(snapshot: inspectLeases(matchingDigest: digest))
        == .matched(lease)
    else { return nil }
    return login
  }
}
