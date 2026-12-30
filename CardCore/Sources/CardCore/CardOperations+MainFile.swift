// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension CardOperations {
  /// Selects the main file, trying the proven wire variants in order
  /// (select-by-file-id, then select-by-name) since card generations
  /// differ.
  ///
  /// Discovery can leave the travel application selected, where
  /// MSE:Set AT can fail. The registered iPhone path separately tries
  /// selecting EF.CardAccess directly before falling back here.
  ///
  /// An organization card on the contactless interface answers `6985` to
  /// the select by file identifier before PACE, and answers the select by
  /// name with no usable response, after which the phone's platform ends
  /// the card session (observed on hardware). That refusal is therefore
  /// final: the card is left where it is, from where EF.CardAccess is
  /// still selected and read.
  public func selectMainFile() throws {
    if referenceMemo.resolved == .estonian2018 {
      try selectEstonian2018Root()
      return
    }
    let byFileId = try transmit(
      .selectFile(.mainFile, selectionP1: Iso7816Values.selectByFileIdP1))
    if byFileId.statusWord == .success {
      return
    }
    guard byFileId.statusWord != .conditionsNotSatisfied else {
      throw CardOperationError.selectRejected(byFileId.statusWord)
    }
    try selectFirstThatSucceeds([
      .selectFile(.mainFile, selectionP1: Iso7816Values.selectByAidP1)
    ])
  }

  /// Try EF.CardAccess directly on a returning iPhone card.
  ///
  /// Only a file-selection refusal can restart navigation, before PACE begins.
  internal func readRegisteredCardAccess() throws -> CardAccess {
    let reply = try transmit(.selectElementaryFile(.cardAccess))
    switch reply.statusWord {
    case .success:
      var file = BinaryReadAssembler(mode: .singleDerObject, chunkLength: channel.readChunkLength)
      return try CardAccess(file: CardAccessFile(der: drive(&file)))
    case .fileNotFound, .wrongParametersP1P2, .conditionsNotSatisfied,
      .other(Iso7816Values.swIncorrectParameters):
      guard reply.payload.isEmpty else { throw CardOperationError.malformedResponse }
      return try readCardAccess()
    default:
      throw CardOperationError.selectRejected(reply.statusWord)
    }
  }
}
