// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
internal struct TravelDocumentImageExportTests {
  @Test
  internal func buildsLowercaseDashSeparatedFilenameWithMrzFields() throws {
    let mrz = try #require(
      TravelDocumentMrz(
        rawMrz:
          "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
          + "L898902C36UTO7408122F1204159ZE184226B<<<<<10"
      )
    )
    let portrait = TravelDocumentImageExport.defaultFilename(
      prefix: "kasvokuva",
      mrz: mrz,
      fileExtension: "jpg"
    )
    let signature = TravelDocumentImageExport.defaultFilename(
      prefix: "allekirjoitus",
      mrz: mrz,
      fileExtension: "jpg"
    )
    #expect(portrait == "kasvokuva-eriksson-anna-maria-l898902c3.jpg")
    #expect(signature == "allekirjoitus-eriksson-anna-maria-l898902c3.jpg")
  }

  @Test
  internal func fallsBackToPrefixWhenMrzIsUnavailable() {
    let filename = TravelDocumentImageExport.defaultFilename(
      prefix: "portrait",
      mrz: nil,
      fileExtension: "jp2"
    )
    #expect(filename == "portrait.jp2")
  }

  @Test
  internal func readErrorProvidesLocalizedMessageInsteadOfBridgedCode() {
    let error: any Error = TravelDocumentReader.ReadError.notTravelDocument
    #expect(!error.localizedDescription.contains("ReadError"))
    #expect(!error.localizedDescription.isEmpty)
  }

  @Test
  @MainActor
  internal func autoReadFlagPreventsLoopUntilCleared() async {
    let model = TravelDocumentModel()
    #expect(!model.hasAttemptedAutoRead)
    await model.readWithStoredCanIfAvailable(candidates: [])
    #expect(model.hasAttemptedAutoRead)
    model.clearAll()
    #expect(!model.hasAttemptedAutoRead)
  }
}
