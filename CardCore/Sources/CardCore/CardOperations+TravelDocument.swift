// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Reading the ICAO Doc 9303 eMRTD application over an established PACE
/// secure-messaging channel.
///
/// No PIN is presented on this path, so no retry counter is touched.
extension CardOperations {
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

  /// Reads only the requested payloads, together with the local checks.
  ///
  /// The optional authentication leaf must come from this same secure session.
  public static func readTravelDocument(
    over secureChannel: SecureMessagingChannel,
    caScalarSource: PaceEphemeralScalarSource = .secureRandom,
    aaChallenge: Data? = nil,
    selection: TravelDocumentSelection = [],
    expectedSecurityObject: Data? = nil,
    expectedCertificate: Data? = nil,
    progress: (TravelDocumentProgress) throws -> Void = { _ in
      // No meter.
    }
  ) throws -> TravelDocumentData {
    let operations = Self(channel: secureChannel)
    try operations.selectTravelDocument(matching: expectedCertificate)
    let files = try operations.readTravelFiles(
      selection: selection, expectedSecurityObject: expectedSecurityObject, progress: progress)
    let groups = files.groups
    let chip = try groups[.dg14].flatMap { bytes in
      try evaluateChipAuthentication(
        dataGroup14: bytes, over: secureChannel, scalarSource: caScalarSource)
    }
    let active = try groups[.dg15].flatMap { bytes in
      try evaluateActiveAuthentication(
        dataGroup15: bytes, over: secureChannel, challenge: aaChallenge)
    }
    return TravelDocumentData(
      mrzString: files.raw,
      parsedMrz: files.mrz,
      faceImage: groups[.dg2].flatMap { TravelDocumentImage.extract(from: $0, group: .dg2) },
      signatureImage: groups[.dg7].flatMap { TravelDocumentImage.extract(from: $0, group: .dg7) },
      dg7Bytes: groups[.dg7],
      dg11Bytes: groups[.dg11],
      dg12Bytes: groups[.dg12],
      sodBytes: files.sod,
      sodIntegrity: files.integrity,
      dataGroups: files.securityObject.inventory.dataGroups,
      dg14Bytes: groups[.dg14],
      dg15Bytes: groups[.dg15],
      chipAuthentication: chip,
      activeAuthentication: active
    )
  }

  /// Extracts the ASCII MRZ string from `EF.DG1` (`61 { 5F 1F <mrz> }`).
  public static func extractMachineReadableZone(from dataGroup1: Data) -> String? {
    guard let body = IcaoTlv.exact(dataGroup1, tag: .dataGroup1),
      let zone = IcaoTlv.exact(body, tag: .machineReadableZone)
    else { return nil }
    return String(data: zone, encoding: .ascii)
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
  ) throws -> ChipAuthentication.Outcome? {
    guard let entries = try? TravelDocumentSecurityInfos.parse(dataGroup14: dataGroup14) else {
      return nil
    }
    guard let inputs = TravelDocumentSecurityInfos.pickChipAuthenticationAes256(from: entries)
    else {
      return .noSupportedProtocol
    }
    let outcome = try ChipAuthentication.run(
      over: secureChannel,
      inputs: inputs,
      probeFile: .machineReadableZone,
      scalarSource: scalarSource
    )
    switch outcome {
    case .verified, .noSupportedProtocol, .unsupportedCurve:
      return outcome
    default:
      throw CardOperationError.malformedResponse
    }
  }

  private static func evaluateActiveAuthentication(
    dataGroup15: Data,
    over secureChannel: SecureMessagingChannel,
    challenge: Data?
  ) throws -> ActiveAuthentication.Outcome? {
    guard let publicKey = Iso9796Ds1.RsaPublicKey(dataGroup15: dataGroup15) else {
      return nil
    }
    let outcome = try ActiveAuthentication.run(
      over: secureChannel,
      publicKey: publicKey,
      challenge: challenge
    )
    guard case .verified = outcome else { throw CardOperationError.malformedResponse }
    return outcome
  }

  /// Complete a Finnish citizen setup on the original CAN channel.
  ///
  /// Both enrollment observations must already be present. Selecting the
  /// travel application is the last operation of this exclusive session.
  public func readSetupTravelImages(
    chip: ChipSerial,
    certificate: Data,
    progress: (TravelDocumentProgress) throws -> Void
  ) throws -> TravelDocumentData {
    guard channelPin == nil, let secure = channel as? SecureMessagingChannel, !secure.failed,
      resolvedNumbering == .citizen, referenceMemo.activatedNumbering == .citizen,
      referenceMemo.observedChip == chip, !certificate.isEmpty,
      referenceMemo.certificates[.authentication] == certificate
    else { throw CardOperationError.travelDocumentMismatch }
    return try Self.readTravelDocument(over: secure, selection: .images, progress: progress)
  }

  internal func selectTravelDocument(matching expectedCertificate: Data?) throws {
    if let expectedCertificate {
      guard !expectedCertificate.isEmpty,
        try readCertificate(.authentication) == expectedCertificate
      else { throw CardOperationError.travelDocumentMismatch }
    }
    try selectTravelDocumentApplication()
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

    case .fileNotFound, .other(Iso7816Values.swIncorrectParameters):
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

}
