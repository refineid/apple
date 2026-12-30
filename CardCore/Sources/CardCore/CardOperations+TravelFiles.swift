// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension CardOperations {
  private struct TravelFile {
    let identifier: ShortFileIdentifier
    let header: Data
    let length: Int
  }

  internal struct TravelFiles {
    internal let sod: Data
    internal let securityObject: SecurityObjectFile
    internal let groups: [DataGroupNumber: Data]
    internal let raw: String
    internal let mrz: TravelDocumentMrz
    internal let integrity: TravelDocumentIntegrity
  }

  /// Freeze the file set before the first count.
  ///
  /// File probes are retained
  /// even though another SFI probe changes the current elementary file.
  internal func readTravelFiles(
    selection: TravelDocumentSelection,
    expectedSecurityObject: Data?,
    progress: (TravelDocumentProgress) throws -> Void
  ) throws -> TravelFiles {
    let sod = try readTravelDocumentFile(shortFile: .securityObject)
    // Check the previous read's signed inventory before probing either image.
    if let expectedSecurityObject, sod != expectedSecurityObject {
      throw CardOperationError.travelDocumentMismatch
    }
    let dg1 = try readTravelDocumentFile(shortFile: .machineReadableZone)
    guard let securityObject = SecurityObjectFile(bytes: sod),
      securityObject.inventory.contains(.dg1),
      let raw = Self.extractMachineReadableZone(from: dg1),
      let mrz = TravelDocumentMrz(rawMrz: raw)
    else { throw CardOperationError.malformedResponse }

    // Keep untested document profiles on the short-read path.
    if mrz.issuingCountry != "FIN", let secure = channel as? SecureMessagingChannel {
      secure.extendedTravelImages = false
    }
    let files = try selection.files(in: securityObject.inventory).map { group in
      guard let identifier = ShortFileIdentifier(value: UInt8(group.rawValue)) else {
        throw CardOperationError.malformedResponse
      }
      return (group, try probeTravelFile(identifier))
    }
    let complete = sod.count + dg1.count
    let total = files.reduce(complete) { $0 + $1.1.length }
    var accepted = files.reduce(complete) { $0 + $1.1.header.count }
    try progress(TravelDocumentProgress(accepted: accepted, total: total))
    var groups: [DataGroupNumber: Data] = [.dg1: dg1]
    for (group, file) in files {
      groups[group] = try finishTravelFile(file, reselect: true) { count in
        accepted += count
        try progress(TravelDocumentProgress(accepted: accepted, total: total))
      }
    }
    let integrity = TravelDocumentIntegrity.verify(
      securityObject: securityObject, dataGroups: groups.map { ($0.key, $0.value) })
    guard integrity.allMatched, integrity.matchedGroups.count == groups.count else {
      throw CardOperationError.malformedResponse
    }
    return TravelFiles(
      sod: sod, securityObject: securityObject, groups: groups, raw: raw, mrz: mrz,
      integrity: integrity)
  }

  /// Reads one elementary file, retaining the SFI probe.
  public func readTravelDocumentFile(shortFile: ShortFileIdentifier) throws -> Data {
    try finishTravelFile(probeTravelFile(shortFile), reselect: false) {
      _ in
      // Individual file read.
    }
  }

  private func probeTravelFile(_ identifier: ShortFileIdentifier) throws -> TravelFile {
    let response = try travelChunk(
      at: 0, length: TravelDocumentValues.headerProbeLength, selecting: identifier)
    guard let total = Self.decodeOuterBerTotalLength(of: response.payload),
      response.payload.count <= total,
      response.statusWord != .endOfFile || response.payload.count == total
    else { throw CardOperationError.malformedResponse }
    return TravelFile(identifier: identifier, header: response.payload, length: total)
  }

  private func finishTravelFile(
    _ file: TravelFile, reselect: Bool, accepted: (Int) throws -> Void
  ) throws -> Data {
    var buffer = file.header
    if reselect, let secure = channel as? SecureMessagingChannel,
      let body = try secure.readTravelImage(
        file: file.identifier, offset: buffer.count, length: file.length - buffer.count)
    {
      buffer.append(body)
      try accepted(body.count)
      return buffer
    }
    while buffer.count < file.length {
      // SFI addressing on the first body chunk also reselects the file.
      // No extra APDU or repeated read of the header is necessary.
      let first = buffer.count == file.header.count
      let length = min(ReadChunkLength.secureMessagingCeiling, file.length - buffer.count)
      let response = try travelChunk(
        at: buffer.count, length: length,
        selecting: first && reselect ? file.identifier : nil)
      buffer.append(response.payload)
      if response.statusWord == .endOfFile, buffer.count != file.length {
        throw CardOperationError.malformedResponse
      }
      try accepted(response.payload.count)
    }
    return buffer
  }

  private func travelChunk(
    at offset: Int, length: Int, selecting file: ShortFileIdentifier?
  ) throws -> ResponseApdu {
    guard let expected = ExpectedResponseLength(count: length) else {
      throw CardOperationError.readFailed(.objectTooLarge)
    }
    func command(_ size: ExpectedResponseLength) throws -> CommandApdu {
      if let file, let start = UInt8(exactly: offset) {
        return .readBinary(shortFile: file, offset: start, expectedLength: size)
      }
      guard file == nil, let start = UInt16(exactly: offset),
        let direct = ReadOffset(value: start)
      else { throw CardOperationError.readFailed(.objectTooLarge) }
      return .readBinary(offset: direct, expectedLength: size)
    }
    var response = try transmit(command(expected))
    var limit = length
    // A 6C correction retries the same offset once. No payload from
    // the refused exchange contributes to the file or the counter.
    if case .wrongExpectedLength(let suggested) = response.statusWord,
      suggested > 0, Int(suggested) < length,
      let corrected = ExpectedResponseLength(count: Int(suggested))
    {
      limit = Int(suggested)
      response = try transmit(command(corrected))
    }
    guard response.statusWord == .success || response.statusWord == .endOfFile else {
      throw CardOperationError.readFailed(.unexpectedStatus(response.statusWord))
    }
    guard !response.payload.isEmpty else { throw CardOperationError.readFailed(.emptyFile) }
    guard response.payload.count <= limit else {
      throw CardOperationError.readFailed(.oversizedChunk)
    }
    return response
  }
}
