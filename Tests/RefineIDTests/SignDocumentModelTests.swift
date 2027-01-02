// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import Foundation
  import Testing

  @testable import RefineIDTestHost

  /// Direct user-facing explanations for failures after the card signs.
  @Suite
  internal struct SignDocumentModelTests {
    private enum EvidenceFailure: Error {
      case unavailable
    }

    @Test
    @MainActor
    internal func validationFailureExplainsThatNoFileWasWritten() {
      let message = DocumentSigningMessage.message(
        for: DocumentSigner.Failure.validation(EvidenceFailure.unavailable)
      )

      #expect(
        message
          == String(
            localized: "error.validation",
            defaultValue:
              "Authenticated certificate and revocation evidence could not be collected.",
            table: "DocumentSigning"
          )
      )
    }

    @Test
    @MainActor
    internal func cardRemovalClearsFailureButKeepsTheChosenDocument() {
      let model = SignDocumentModel()
      let source = URL.temporaryDirectory.appendingPathComponent("waiting.pdf")
      model.accept(source)
      model.report("A card-bound failure")

      model.cardRemoved()

      #expect(model.failure == nil)
      #expect(model.pending == source)
    }
  }
#endif
