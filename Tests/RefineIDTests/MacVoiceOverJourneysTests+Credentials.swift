// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import Foundation
  import SwiftUI
  import Testing

  @testable import RefineIDTestHost

  extension MacVoiceOverJourneysTests {
    internal struct LocalizedScreenWords {
      internal let connectReader: String
      internal let verifyOnlyInvitation: String
      internal let dropInvitation: String
      internal let pinCodes: String
      internal let pileLabel: String
      internal let clear: String
      internal let stampToggle: String
    }

    private static func expectedWords(for language: String) -> LocalizedScreenWords {
      let table: [String: LocalizedScreenWords] = [
        "fi": LocalizedScreenWords(
          connectReader: "Liitä kortinlukija.",
          verifyOnlyInvitation: "Pudota asiakirjat tähän tarkastettavaksi.",
          dropInvitation: Self.dropInvitation(
            sign: "Pudota asiakirjat tähän allekirjoitettavaksi.",
            signOrVerify: "Pudota asiakirjat tähän allekirjoitettavaksi tai tarkastettavaksi."),
          pinCodes: "PIN-koodit", pileLabel: "Allekirjoitettavat asiakirjat",
          clear: "Tyhjennä", stampToggle: "Lisää PDF-tiedostoon leima"),
        "sv": LocalizedScreenWords(
          connectReader: "Anslut en kortläsare.",
          verifyOnlyInvitation: "Släpp dokument här för att granska dem.",
          dropInvitation: Self.dropInvitation(
            sign: "Släpp dokument här för att underteckna dem.",
            signOrVerify: "Släpp dokument här för att underteckna eller granska dem."),
          pinCodes: "PIN-koder", pileLabel: "Dokument att underteckna",
          clear: "Rensa", stampToggle: "Lägg till en stämpel i PDF-filen"),
        "et": LocalizedScreenWords(
          connectReader: "Ühenda kaardilugeja.",
          verifyOnlyInvitation: "Lohista dokumendid siia, et neid kontrollida.",
          dropInvitation: Self.dropInvitation(
            sign: "Lohista dokumendid siia, et neid allkirjastada.",
            signOrVerify: "Lohista dokumendid siia, et neid allkirjastada või kontrollida."),
          pinCodes: "PIN-koodid", pileLabel: "Allkirjastatavad dokumendid",
          clear: "Tühjenda", stampToggle: "Lisa PDF-failile tempel"),
      ]
      return table[language]
        ?? LocalizedScreenWords(
          connectReader: "Connect a card reader.",
          verifyOnlyInvitation: "Drop documents here to verify them.",
          dropInvitation: Self.dropInvitation(
            sign: "Drop documents here to sign them.",
            signOrVerify: "Drop documents here to sign or verify them."),
          pinCodes: "PIN Codes", pileLabel: "Documents to sign",
          clear: "Clear", stampToggle: "Add a stamp to the PDF file")
    }

    private static func dropInvitation(sign: String, signOrVerify: String) -> String {
      #if FEATURE_DOCUMENT_VERIFICATION
        signOrVerify
      #else
        sign
      #endif
    }

    @Test("No-card status window speaks reader guidance and hides card controls")
    internal func noCardJourneySpeaksReaderGuidance() async throws {
      let demo = DemoMode.shared
      demo.activate(scenario: .absent)
      defer { demo.deactivate() }

      let nodes = await Self.inspect(StatusView())
      #expect(nodes.speaks("Connect a card reader."))
      #expect(!nodes.hasIdentifier("pinCodesButton"))
      #if FEATURE_DOCUMENT_VERIFICATION
        #expect(nodes.hasIdentifier("documentDropArea"))
        #expect(nodes.speaks("Drop documents here to verify them."))
      #else
        #expect(!nodes.hasIdentifier("documentDropArea"))
      #endif
      #if REFINEID_REMOTE_CARD
        let instruction = try #require(
          nodes.first { $0.spokenText.contains("Connect a card reader.") })
        let remote = try #require(nodes.first { $0.identifier == "remoteUseSwitch" })
        #expect(remote.isEnabled)
        #expect(remote.frame.minX >= instruction.frame.maxX)
        #expect(remote.frame.minY < instruction.frame.maxY)
        #expect(remote.frame.maxY > instruction.frame.minY)
      #else
        #expect(!nodes.hasIdentifier("remoteUseSwitch"))
      #endif
      #expect(!nodes.hasIdentifier("pairingCodeField"))
    }

    @Test("Document signing PIN 2 field and outcome rows are spoken")
    internal func documentSigningPinAndOutcomeJourneyIsSpoken() async {
      let firstDocument = URL(filePath: "/documents/Agreement.pdf")
      let secondDocument = URL(filePath: "/documents/Appendix.pdf")
      let signing = SignDocumentModel()
      signing.accept([firstDocument])
      _ = await Self.inspect(
        Form {
          StatusSignatureSection(
            signing: signing,
            format: .constant(.pades),
            target: .anyReader
          )
        }
      )

      let outcome = StatusMessage.outcome(notice: nil, signed: [firstDocument, secondDocument])
      let outcomeNodes = await Self.inspect(
        StatusMessageRow(message: outcome, acknowledge: Self.noOp))
      #expect(outcomeNodes.speaks(StatusMessage.savedSentence(count: SampleCount.twoDocuments)))
      #expect(!outcomeNodes.hasIdentifier("statusAcknowledge"))

      let failure = StatusMessage.failure("Signature PIN 2 is incorrect.\n4 attempts remaining.")
      let failureNodes = await Self.inspect(
        StatusMessageRow(message: failure, acknowledge: Self.noOp))
      #expect(failureNodes.speaks("Signature PIN 2 is incorrect."))
      #expect(failureNodes.speaks("4 attempts remaining."))
      #expect(!failureNodes.hasIdentifier("statusAcknowledge"))
    }

    @Test("Card activation takeover exposes headers, secret fields, and Activate Card action")
    internal func cardActivationJourneyExposesFieldsAndValidation() async {
      let demo = DemoMode.shared
      demo.activate(scenario: .factoryFreshReader)
      defer { demo.deactivate() }

      let model = CardManagementModel(
        transport: .reader,
        activationRequired: true,
        cardAccessNumber: nil,
        activation: demo.activation,
        activationNeeds: demo.activationNeeds,
        pinLengths: DemoMode.pinLengths
      )
      let nodes = await Self.inspect(
        Form {
          CardActivationSection(
            model: model,
            lengths: DemoMode.pinLengths,
            onActivated: Self.noOp
          )
        }
      )

      #expect(nodes.speaks("Activate Card"))
      #expect(nodes.speaks("Basic PIN 1"))
      #expect(nodes.speaks("Signature PIN 2"))
      #expect(nodes.hasIdentifier("managementActivationEntry") || nodes.speaks("Activation PIN"))
      #expect(nodes.hasIdentifier("managementActivationPin1") || nodes.speaks("New Basic PIN 1"))
      #expect(
        nodes.hasIdentifier("managementActivationPin1Repeat") || nodes.speaks("Repeat Basic PIN 1")
      )
      #expect(
        nodes.hasIdentifier("managementActivationPin2") || nodes.speaks("New Signature PIN 2")
      )
      #expect(
        nodes.hasIdentifier("managementActivationPin2Repeat")
          || nodes.speaks("Repeat Signature PIN 2")
      )
      #expect(
        nodes.containsDisabledControl(identifier: "managementActivate"),
        "Activate Card stays disabled while fields are empty"
      )
    }

    @Test("PIN Codes window exposes task selector and change and unblock forms")
    internal func pinCodesWindowJourneyExposesTasksAndForms() async {
      let demo = DemoMode.shared
      demo.activate(scenario: .activatedReader)
      defer { demo.deactivate() }

      let nodes = await Self.inspect(
        CardManagementView(
          readerCardIsPresent: true,
          activationRequired: false,
          cardAccessNumber: nil,
          activation: nil,
          activationNeeds: nil,
          pinLengths: DemoMode.pinLengths,
          onActivationSucceeded: nil
        )
      )

      #expect(
        nodes.hasIdentifier("managementChangePIN1Current")
          || nodes.speaks("Current Basic PIN 1")
      )
      #expect(nodes.hasIdentifier("managementChangePIN1New") || nodes.speaks("New Basic PIN 1"))
      #expect(
        nodes.hasIdentifier("managementChangePIN1Repeat") || nodes.speaks("Repeat Basic PIN 1")
      )
      #expect(nodes.containsDisabledControl(identifier: "managementChangePIN1"))

      let model = CardManagementModel(
        transport: .reader,
        activationRequired: false,
        cardAccessNumber: nil,
        activation: nil,
        activationNeeds: nil,
        pinLengths: DemoMode.pinLengths
      )
      let unblockNodes = await Self.inspect(
        Form {
          CredentialUnblockSection(
            model: model,
            target: .pin2,
            lengths: DemoMode.pinLengths
          )
        }
      )
      #expect(unblockNodes.hasIdentifier("managementResetPIN2Puk") || unblockNodes.speaks("PUK"))
      #expect(
        unblockNodes.hasIdentifier("managementResetPIN2New")
          || unblockNodes.speaks("New Signature PIN 2")
      )
      #expect(
        unblockNodes.hasIdentifier("managementResetPIN2Repeat")
          || unblockNodes.speaks("Repeat Signature PIN 2")
      )
      #expect(unblockNodes.containsDisabledControl(identifier: "managementResetPIN2"))
    }

    @Test("PIN Codes window retry counters and floor guidance speak their state")
    internal func pinCodesWindowRetryCountersAndFloorGuidanceSpeak() async throws {
      let four = try #require(RetryCount(attemptsRemaining: SampleCount.reducedRetries))
      let two = try #require(RetryCount(attemptsRemaining: SampleCount.lowRetries))
      let zero = try #require(RetryCount(attemptsRemaining: SampleCount.blockedRetries))
      let report = CredentialProbeReport(
        pin1: .remaining(four), pin2: .remaining(two),
        puk: .remaining(zero),
        numbering: .citizen
      )
      let readings = CardManagementView.readingsBelowFull(report)
      #expect(readings.count == SampleCount.credentialCount)

      let view = CardManagementView(
        readerCardIsPresent: true,
        activationRequired: false,
        cardAccessNumber: nil
      )
      let barNodes = await Self.inspect(view.attemptsBar(readings))
      let pin1Name = CredentialLabels.name(for: .pin1)
      let pin2Name = CredentialLabels.name(for: .pin2)
      let reducedSpoken = String(localized: "\(four.attemptsRemaining) attempts remaining")
      let lowSpoken = String(localized: "\(two.attemptsRemaining) attempts remaining - low")
      let blockedSpoken = String(localized: "blocked - unblock with the PUK")
      #expect(barNodes.speaks("Attempts left:"))
      #expect(
        barNodes.contains { node in
          node.spokenText.contains(pin1Name) && node.spokenText.contains(reducedSpoken)
        }
      )
      #expect(
        barNodes.contains { node in
          node.spokenText.contains(pin2Name) && node.spokenText.contains(lowSpoken)
        }
      )
      #expect(
        barNodes.contains { node in
          node.spokenText.contains("PUK") && node.spokenText.contains(blockedSpoken)
        }
      )

      let floorReason = "Only 1 attempt remaining. Unblock with the PUK."
      let floorNodes = await Self.inspect(
        Form {
          CardFormButton(
            title: "Change Basic PIN 1",
            identifier: "managementChangePIN1",
            enabled: false,
            blockedReason: floorReason,
            action: Self.noOp
          )
        }
      )
      #expect(floorNodes.speaks(floorReason))
    }

    @Test(
      "Every macOS MVP screen speaks localized labels in English, Estonian, Finnish, and Swedish",
      arguments: ["en", "et", "fi", "sv"]
    )
    internal func mvpScreensSpeakInEveryShippingLanguage(language: String) async {
      let words = Self.expectedWords(for: language)
      let demo = DemoMode.shared
      demo.activate(scenario: .absent)
      defer { demo.deactivate() }

      let absentNodes = await Self.inspect(StatusView(), localeIdentifier: language)
      #expect(absentNodes.speaks(words.connectReader), "\(language): \(words.connectReader)")
      #if FEATURE_DOCUMENT_VERIFICATION
        #expect(
          absentNodes.speaks(words.verifyOnlyInvitation),
          "\(language): \(words.verifyOnlyInvitation)")
      #endif

      demo.activate(scenario: .activatedReader)
      let readyNodes = await Self.inspect(StatusView(), localeIdentifier: language)
      #expect(readyNodes.speaks(words.dropInvitation), "\(language): \(words.dropInvitation)")
      #expect(
        readyNodes.containsSpokenControl(identifier: "pinCodesButton", spoken: words.pinCodes),
        "\(language): \(words.pinCodes)"
      )

      let document = URL(filePath: "/documents/Agreement.pdf")
      let pileNodes = await Self.inspect(
        SignDocumentPile(
          documents: [document],
          offersSigning: true,
          remove: Self.ignoreURL,
          add: Self.noOp,
          clear: Self.noOp
        ),
        localeIdentifier: language
      )
      #expect(pileNodes.speaks(words.pileLabel), "\(language): \(words.pileLabel)")
      #expect(pileNodes.speaks(words.clear), "\(language): \(words.clear)")

      #if FEATURE_PDF_STAMP
        let stampNodes = await Self.inspect(StampSettingsView(), localeIdentifier: language)
        #expect(stampNodes.speaks(words.stampToggle), "\(language): \(words.stampToggle)")
        #expect(stampNodes.hasIdentifier("stampEnabledToggle"), "\(language): stampEnabledToggle")
      #endif
    }

    #if FEATURE_DOCUMENT_VERIFICATION
      @Test("Verify-only document pile speaks Documents to verify")
      internal func verifyOnlyPileSpeaksDocumentsToVerify() async {
        let document = URL(filePath: "/documents/Agreement.pdf")
        let nodes = await Self.inspect(
          SignDocumentPile(
            documents: [document], offersSigning: false,
            remove: Self.ignoreURL, add: Self.noOp, clear: Self.noOp
          )
        )
        #expect(nodes.speaks("Documents to verify"))
      }
    #endif
  }

#endif
