// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Reading the ICAO Doc 9303 eMRTD application over an established PACE
/// secure-messaging channel.
///
/// No PIN is presented on this path, so no retry counter is touched.
extension CardOperations {
  /// Drives the complete eMRTD personal-data read over an established
  /// ``SecureMessagingChannel``: `SELECT eMRTD` -> `DG1` -> `DG2` -> `EF.SOD`
  /// inventory -> optional `DG7`, `DG14` (+ Chip Authentication rekey), and
  /// `DG15` (+ Active Authentication).
  public static func readTravelDocument(
    over secureChannel: SecureMessagingChannel,
    caScalarSource: PaceEphemeralScalarSource = .secureRandom,
    aaChallenge: Data? = nil
  ) throws -> TravelDocumentData {
    let operations = Self(channel: secureChannel)
    try operations.selectTravelDocumentApplication()

    let dg1Bytes = try operations.readTravelDocumentFile(shortFile: .machineReadableZone)
    guard let mrzString = Self.extractMachineReadableZone(from: dg1Bytes) else {
      throw CardOperationError.malformedResponse
    }

    let dg2Bytes = try operations.readTravelDocumentFile(shortFile: .encodedFace)
    let sodBytes = try? operations.readTravelDocumentFile(shortFile: .securityObject)
    let inventory =
      sodBytes.flatMap { SecurityObjectFile(bytes: $0)?.inventory }
      ?? DataGroupInventory(dataGroups: [])

    let dg7Bytes = operations.readOptionalTravelDocumentFile(
      .displayedSignature, when: inventory.contains(.dg7))
    let dg14Bytes = operations.readOptionalTravelDocumentFile(
      .securityOptions, when: inventory.contains(.dg14))
    let chipAuth = dg14Bytes.flatMap { rawDg14 in
      Self.evaluateChipAuthentication(
        dataGroup14: rawDg14,
        over: secureChannel,
        scalarSource: caScalarSource
      )
    }

    let dg15Bytes = operations.readOptionalTravelDocumentFile(
      .activeAuthenticationKey,
      when: inventory.contains(.dg15)
    )
    let activeAuth = dg15Bytes.flatMap { rawDg15 in
      Self.evaluateActiveAuthentication(
        dataGroup15: rawDg15,
        over: secureChannel,
        challenge: aaChallenge
      )
    }

    return TravelDocumentData(
      mrzString: mrzString,
      faceImage: TravelDocumentImage.extract(from: dg2Bytes),
      signatureImage: dg7Bytes.flatMap { TravelDocumentImage.extract(from: $0) },
      dg7Bytes: dg7Bytes,
      sodBytes: sodBytes,
      dataGroups: inventory.dataGroups,
      dg14Bytes: dg14Bytes,
      dg15Bytes: dg15Bytes,
      chipAuthentication: chipAuth,
      activeAuthentication: activeAuth
    )
  }

  /// Extracts the ASCII MRZ string from `EF.DG1` (`61 { 5F 1F <mrz> }`).
  public static func extractMachineReadableZone(from dataGroup1: Data) -> String? {
    let file = IcaoTlv(dataGroup1)
    guard
      let template = file.outermost,
      template.tag == TravelDocumentValues.dataGroup1Tag,
      !template.hasTwoByteTag
    else {
      return nil
    }
    for record in file.records(within: template.content)
    where record.hasTwoByteTag
      && record.tag == TravelDocumentValues.machineReadableZoneTagSecond
    {
      return String(data: file.content(of: record), encoding: .ascii)
    }
    return nil
  }

  /// Decodes the total encoded byte length (tag + length + content) of an
  /// outer BER-TLV object from its initial probe bytes.
  internal static func decodeOuterBerTotalLength(of header: Data) -> Int? {
    let bytes = Array(header)
    guard bytes.count >= TravelDocumentValues.minimumHeaderByteCount else { return nil }
    var index = 1
    if bytes[0] & TravelDocumentValues.multiByteTagMask == TravelDocumentValues.multiByteTagMask {
      while index < bytes.count, bytes[index] & Iso7816Values.derLongFormMask != 0 {
        index += 1
      }
      index += 1
    }
    guard index < bytes.count else { return nil }
    let firstLength = bytes[index]
    index += 1
    let contentLength: Int
    if firstLength & Iso7816Values.derLongFormMask == 0 {
      contentLength = Int(firstLength)
    } else {
      let octetCount = Int(firstLength & Iso7816Values.derLengthCountMask)
      guard
        octetCount >= 1,
        octetCount <= TravelDocumentValues.maximumLengthOctets,
        index + octetCount <= bytes.count
      else {
        return nil
      }
      var decoded = 0
      for offset in 0..<octetCount {
        decoded = (decoded << Iso7816Values.byteShift) | Int(bytes[index + offset])
      }
      index += octetCount
      contentLength = decoded
    }
    let total = index + contentLength
    guard total <= BinaryReadAssembler.maximumTotalLength else { return nil }
    return total
  }

  private static func evaluateChipAuthentication(
    dataGroup14: Data,
    over secureChannel: SecureMessagingChannel,
    scalarSource: PaceEphemeralScalarSource
  ) -> ChipAuthentication.Outcome? {
    guard let entries = try? TravelDocumentSecurityInfos.parse(dataGroup14: dataGroup14) else {
      return nil
    }
    guard let inputs = TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries)
    else {
      return .noSupportedProtocol
    }
    return try? ChipAuthentication.run(
      over: secureChannel,
      inputs: inputs,
      probeFile: .machineReadableZone,
      scalarSource: scalarSource
    )
  }

  private static func evaluateActiveAuthentication(
    dataGroup15: Data,
    over secureChannel: SecureMessagingChannel,
    challenge: Data?
  ) -> ActiveAuthentication.Outcome? {
    guard let publicKey = Iso9796Ds1.RsaPublicKey(dataGroup15: dataGroup15) else {
      return nil
    }
    return try? ActiveAuthentication.run(
      over: secureChannel,
      publicKey: publicKey,
      challenge: challenge
    )
  }

  /// Selects the eMRTD application (`A0 00 00 02 47 10 01`); its files become
  /// reachable inside secure messaging.
  ///
  /// Classifies `6A82` (file not found) and `6A86` (incorrect P1-P2, returned
  /// by EstEID 2025 right after PACE) as
  /// ``CardOperationError/travelDocumentNotPresent``.
  public func selectTravelDocumentApplication() throws {
    let response = try transmit(
      .selectApplication(.travelDocumentApplication)
    )
    switch response.statusWord {
    case .success:
      return

    case .fileNotFound, .other(TravelDocumentValues.swIncorrectParameters):
      throw CardOperationError.travelDocumentNotPresent

    default:
      throw CardOperationError.selectRejected(response.statusWord)
    }
  }

  /// Reads the data-group inventory from `EF.SOD`, sorted ascending by
  /// ``DataGroupNumber``.
  public func readDataGroupInventory() throws -> DataGroupInventory {
    let sodBytes = try readTravelDocumentFile(shortFile: .securityObject)
    guard let parsed = SecurityObjectFile(bytes: sodBytes) else {
      return DataGroupInventory(dataGroups: [])
    }
    return parsed.inventory
  }

  /// The holder's handwritten signature (`EF.DG7`), when `EF.SOD` lists it.
  public func readDisplayedSignature() throws -> DisplayedSignature.Image? {
    try readDisplayedSignature(listedBy: readDataGroupInventory())
  }

  /// Reads `EF.DG7` under an inventory already read in this secure session.
  public func readDisplayedSignature(
    listedBy inventory: DataGroupInventory
  ) throws -> DisplayedSignature.Image? {
    guard inventory.carriesDisplayedSignature else {
      return nil
    }
    let group = try readTravelDocumentFile(shortFile: .displayedSignature)
    return try DisplayedSignature.image(inDataGroup: group)
  }

  /// Reads an entire eMRTD elementary file by its short file identifier:
  /// a 4-byte SFI header probe at offset 0 followed by 15-bit direct-offset
  /// chunks up to the decoded outer BER-TLV total length.
  public func readTravelDocumentFile(shortFile: ShortFileIdentifier) throws -> Data {
    let (header, totalLength) = try readTravelDocumentHeader(shortFile: shortFile)
    var buffer = Data(header.prefix(totalLength))
    let chunkCeiling = ReadChunkLength.secureMessagingCeiling
    while buffer.count < totalLength {
      let want = min(chunkCeiling, totalLength - buffer.count)
      let chunkResponse = try readDirectChunk(at: buffer.count, length: want)
      if chunkResponse.payload.isEmpty { break }
      buffer.append(chunkResponse.payload)
      if chunkResponse.statusWord == .endOfFile { break }
    }
    guard buffer.count == totalLength else {
      throw CardOperationError.malformedResponse
    }
    return buffer
  }

  private func readOptionalTravelDocumentFile(
    _ shortFile: ShortFileIdentifier,
    when present: Bool
  ) -> Data? {
    guard present else { return nil }
    return try? readTravelDocumentFile(shortFile: shortFile)
  }

  private func readTravelDocumentHeader(
    shortFile: ShortFileIdentifier
  ) throws -> (header: Data, totalLength: Int) {
    guard
      let probeLength = ExpectedResponseLength(count: TravelDocumentValues.headerProbeLength)
    else {
      throw CardOperationError.malformedResponse
    }
    let response = try transmit(
      .readBinary(shortFile: shortFile, offset: 0, expectedLength: probeLength)
    )
    guard response.statusWord == .success || response.statusWord == .endOfFile else {
      throw CardOperationError.readFailed(.unexpectedStatus(response.statusWord))
    }
    guard !response.payload.isEmpty else {
      throw CardOperationError.readFailed(.emptyFile)
    }
    guard
      response.payload.count <= TravelDocumentValues.headerProbeLength,
      let totalLength = Self.decodeOuterBerTotalLength(of: response.payload)
    else {
      throw CardOperationError.malformedResponse
    }
    return (response.payload, totalLength)
  }

  private func readDirectChunk(at offset: Int, length want: Int) throws -> ResponseApdu {
    guard
      let offsetUInt16 = UInt16(exactly: offset),
      let readOffset = ReadOffset(value: offsetUInt16),
      let expected = ExpectedResponseLength(count: want)
    else {
      throw CardOperationError.readFailed(.objectTooLarge)
    }
    let response = try transmit(.readBinary(offset: readOffset, expectedLength: expected))
    guard response.statusWord == .success || response.statusWord == .endOfFile else {
      throw CardOperationError.readFailed(.unexpectedStatus(response.statusWord))
    }
    guard response.payload.count <= want else {
      throw CardOperationError.readFailed(.oversizedChunk)
    }
    return response
  }
}
