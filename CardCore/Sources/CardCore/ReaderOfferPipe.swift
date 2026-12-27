// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Darwin
import Foundation
import os

/// A one-shot, local transfer from the running app to the token extension.
///
/// The FIFO has a name but no file contents. The kernel drops queued bytes
/// when its last descriptor closes. The shared Keychain holds only a random
/// key, so neither the group container nor the Keychain can supply a CAN
/// on its own. Each offer has its own UUID, key and authenticated account.
internal final class ReaderOfferPipe: Sendable {
  private static let maximumPacket = 128
  private static let keySize = SymmetricKeySize.bits256
  private let writer = OSAllocatedUnfairLock<FileHandle?>(initialState: nil)

  private static func path(account: String) -> String? {
    guard let suffix = account.split(separator: ":").last,
      let identifier = UUID(uuidString: String(suffix))
    else { return nil }
    let file = "reader-" + identifier.uuidString
    #if DEBUG
      if TestCredentialEnvironment.isTestMode {
        return FileManager.default.temporaryDirectory.appendingPathComponent(file).path
      }
    #endif
    return FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: WebEidValues.appGroupIdentifier)?
      .appendingPathComponent(file).path
  }

  /// Refuse a replaced path, including any regular file or symlink.
  private static func openPipe(_ path: String, mode: Int32) -> FileHandle? {
    let descriptor = Darwin.open(path, mode | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
    guard descriptor >= 0 else { return nil }
    var info = stat()
    guard fstat(descriptor, &info) == 0,
      (info.st_mode & S_IFMT) == S_IFIFO, info.st_uid == geteuid()
    else {
      Darwin.close(descriptor)
      return nil
    }
    return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  }

  /// Only the consumer that claimed the Keychain item may open the packet.
  internal static func take(account: String) -> CardAccessNumber? {
    guard let secret = CardCredentialStore.readShared(account: account),
      let key = Data(base64Encoded: secret), key.count * UInt8.bitWidth == keySize.bitCount,
      let path = path(account: account), let handle = openPipe(path, mode: O_RDONLY),
      CardCredentialStore.deleteShared(account: account)
    else { return nil }
    defer { remove(account: account) }
    var packet = Data(count: maximumPacket)
    let count = packet.withUnsafeMutableBytes { buffer in
      Darwin.read(handle.fileDescriptor, buffer.baseAddress, buffer.count)
    }
    guard count > 0,
      let box = try? AES.GCM.SealedBox(combined: packet.prefix(count)),
      let bytes = try? AES.GCM.open(
        box, using: SymmetricKey(data: key), authenticating: Data(account.utf8))
    else { return nil }
    return String(data: bytes, encoding: .utf8).flatMap(CardAccessNumber.init(digits:))
  }

  internal static func remove(account: String) {
    if let path = path(account: account) { unlink(path) }
  }

  internal func publish(_ number: CardAccessNumber, account: String) -> Bool {
    let key = SymmetricKey(size: Self.keySize)
    guard let path = Self.path(account: account),
      let packet = try? AES.GCM.seal(
        Data(number.storageValue.utf8), using: key, authenticating: Data(account.utf8)
      ).combined,
      packet.count <= Self.maximumPacket, mkfifo(path, S_IRUSR | S_IWUSR) == 0
    else { return false }
    // A nonblocking read/write descriptor holds the packet until the retap.
    guard let handle = Self.openPipe(path, mode: O_RDWR),
      packet.withUnsafeBytes({ Darwin.write(handle.fileDescriptor, $0.baseAddress, $0.count) })
        == packet.count
    else {
      unlink(path)
      return false
    }
    writer.withLock { $0 = handle }
    let secret = key.withUnsafeBytes { Data($0).base64EncodedString() }
    guard ReaderCanOffer.storeKey(secret, account: account) else {
      close()
      unlink(path)
      return false
    }
    return true
  }

  internal func close() {
    writer.withLock { $0 = nil }
  }
}
