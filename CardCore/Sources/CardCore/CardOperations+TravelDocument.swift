// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Reading the ICAO Doc 9303 eMRTD application over an established PACE
/// secure-messaging channel.
///
/// No PIN is presented on this path, so no retry counter is touched.
extension CardOperations {
  private struct OptionalTravelDocumentGroups {
    let dg7: Data?
    let dg11: Data?
    let dg12: Data?
    let dg14: Data?
    let dg15: Data?
    let chipAuthentication: ChipAuthentication.Outcome?
    let activeAuthentication: ActiveAuthentication.Outcome?

    var hashedPairs: [(DataGroupNumber, Data)] {
      var pairs: [(DataGroupNumber, Data)] = []
      if let dg7 { pairs.append((.dg7, dg7)) }
      if let dg11 { pairs.append((.dg11, dg11)) }
      if let dg12 { pairs.append((.dg12, dg12)) }
      if let dg14 { pairs.append((.dg14, dg14)) }
      if let dg15 { pairs.append((.dg15, dg15)) }
      return pairs
    }
  }

  /// Opens a PACE secure-messaging channel directly at the master file for
  /// eMRTD travel-document reading (`PACE(CAN)` or `PACE(MRZ)`), without
  /// selecting a PKCS#15 eID application.
  @preconcurrency
  public static func openTravelDocumentChannel(
    over channel: any CardChannel,
    password: consuming PacePassword,
    diagnostic: (@Sendable (String) -> Void)? = nil
  ) throws -> SecureMessagingChannel {
    let keys = try PaceEstablishment(
      channel: channel,
      diagnostic: diagnostic
    ).establish(with: password).keys
    return SecureMessagingChannel(wrapping: channel, sessionKeys: keys)
  }

  /// Drives the complete eMRTD personal-data read over an established
  /// ``SecureMessagingChannel``: `SELECT eMRTD` -> `DG1` -> `DG2` -> `EF.SOD`
  /// inventory -> optional `DG7`, `DG11`, `DG12`, `DG14` (+ Chip
  /// Authentication rekey), `DG15` (+ Active Authentication), and `EF.SOD`
  /// hash verification across every read data group.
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
    let securityObject = sodBytes.flatMap { SecurityObjectFile(bytes: $0) }
    let inventory = securityObject?.inventory ?? DataGroupInventory(dataGroups: [])

    let optionalGroups = operations.readOptionalTravelDocumentGroups(
      inventory: inventory,
      over: secureChannel,
      caScalarSource: caScalarSource,
      aaChallenge: aaChallenge
    )

    let allReadGroups: [(DataGroupNumber, Data)] =
      [(.dg1, dg1Bytes), (.dg2, dg2Bytes)] + optionalGroups.hashedPairs
    let integrity = securityObject.map { sod in
      TravelDocumentIntegrity.verify(securityObject: sod, dataGroups: allReadGroups)
    }

    return TravelDocumentData(
      mrzString: mrzString,
      parsedMrz: TravelDocumentMrz(rawMrz: mrzString),
      faceImage: TravelDocumentImage.extract(from: dg2Bytes),
      signatureImage: optionalGroups.dg7.flatMap { TravelDocumentImage.extract(from: $0) },
      dg7Bytes: optionalGroups.dg7,
      dg11Bytes: optionalGroups.dg11,
      dg12Bytes: optionalGroups.dg12,
      sodBytes: sodBytes,
      sodIntegrity: integrity,
      dataGroups: inventory.dataGroups,
      dg14Bytes: optionalGroups.dg14,
      dg15Bytes: optionalGroups.dg15,
      chipAuthentication: optionalGroups.chipAuthentication,
      activeAuthentication: optionalGroups.activeAuthentication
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

  private func readOptionalTravelDocumentGroups(
    inventory: DataGroupInventory,
    over secureChannel: SecureMessagingChannel,
    caScalarSource: PaceEphemeralScalarSource,
    aaChallenge: Data?
  ) -> OptionalTravelDocumentGroups {
    let dg7 = readOptionalTravelDocumentFile(.displayedSignature, when: inventory.contains(.dg7))
    let dg11 = readOptionalTravelDocumentFile(
      .additionalPersonalDetails, when: inventory.contains(.dg11))
    let dg12 = readOptionalTravelDocumentFile(
      .additionalDocumentDetails, when: inventory.contains(.dg12))
    let dg14 = readOptionalTravelDocumentFile(.securityOptions, when: inventory.contains(.dg14))
    let chipAuth = dg14.flatMap { rawDg14 in
      Self.evaluateChipAuthentication(
        dataGroup14: rawDg14,
        over: secureChannel,
        scalarSource: caScalarSource
      )
    }
    let dg15 = readOptionalTravelDocumentFile(
      .activeAuthenticationKey, when: inventory.contains(.dg15))
    let activeAuth = dg15.flatMap { rawDg15 in
      Self.evaluateActiveAuthentication(
        dataGroup15: rawDg15,
        over: secureChannel,
        challenge: aaChallenge
      )
    }
    return OptionalTravelDocumentGroups(
      dg7: dg7,
      dg11: dg11,
      dg12: dg12,
      dg14: dg14,
      dg15: dg15,
      chipAuthentication: chipAuth,
      activeAuthentication: activeAuth
    )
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
