// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import CardCore
  import Testing

  @testable import RefineIDTestHost

  /// Which card the window's card operations go to.
  @Suite
  @MainActor
  internal struct CardSelectionTests {
    private static let firstSlot = "Contact Reader"
    private static let secondSlot = "Contactless Reader"

    private static let citizen = DocumentChoice(
      publication: PublishedCardSlot(tokenID: "citizen-token", slotName: secondSlot),
      holderLine: "Virtanen Liisa")
    private static let organisation = DocumentChoice(
      publication: PublishedCardSlot(tokenID: "organisation-token", slotName: firstSlot),
      holderLine: "Virtanen Liisa, Testiorganisaatio Oy")

    @Test("one card is the target without a choice")
    internal func oneCardIsImplicit() {
      let selection = CardSelection()
      selection.show([Self.citizen])
      #expect(selection.selectedCard == Self.citizen)
      #expect(selection.target == .slot(Self.secondSlot))
      #expect(!selection.awaitsChoice)
      selection.choose(Self.citizen.documentID)
      #expect(selection.chosenCard == nil)
    }

    @Test("two cards have no target until one is chosen")
    internal func twoCardsAwaitChoice() {
      let selection = CardSelection()
      selection.show([Self.citizen, Self.organisation])
      #expect(selection.chosenCard == nil)
      #expect(selection.target == .unchosen)
      #expect(selection.awaitsChoice)
      #expect(selection.selectedCard == nil)
      selection.choose(Self.organisation.documentID)
      #expect(selection.selectedCard == Self.organisation)
      #expect(selection.target == .slot(Self.firstSlot))
      #expect(!selection.awaitsChoice)
      selection.choose(Self.citizen.documentID)
      #expect(selection.target == .slot(Self.secondSlot))
    }

    @Test("a chosen card that leaves takes the choice with it")
    internal func chosenCardLeaving() {
      let selection = CardSelection()
      let third = DocumentChoice(
        publication: PublishedCardSlot(tokenID: "third-token", slotName: "Third Reader"),
        holderLine: "Aalto Aino")
      selection.show([Self.citizen, Self.organisation, third])
      selection.choose(Self.citizen.documentID)
      selection.show([Self.organisation, third])
      #expect(selection.chosenCard == nil)
      #expect(selection.target == .unchosen)
    }

    @Test("the other card leaving leaves one card, and its return asks again")
    internal func otherCardLeavingAndReturning() {
      let selection = CardSelection()
      selection.show([Self.citizen, Self.organisation])
      selection.choose(Self.citizen.documentID)
      selection.show([Self.citizen])
      #expect(selection.target == .slot(Self.secondSlot))
      selection.show([Self.citizen, Self.organisation])
      #expect(selection.target == .unchosen)
    }

    @Test("another card in the chosen card's slot is not chosen")
    internal func replacedCardInSameSlot() {
      let selection = CardSelection()
      selection.show([Self.citizen, Self.organisation])
      selection.choose(Self.citizen.documentID)
      let replacement = DocumentChoice(
        publication: PublishedCardSlot(tokenID: "replacement-token", slotName: Self.secondSlot),
        holderLine: "Korhonen Matti")
      selection.show([replacement, Self.organisation])
      #expect(selection.target == .unchosen)
    }

    @Test("a card awaiting activation is the target of the activation form")
    internal func activationSlotIsTarget() {
      let registry = DocumentRegistry()
      let selection = CardSelection(registry: registry)
      selection.show([Self.citizen])
      registry.replace(
        [Self.firstSlot, Self.secondSlot].map { name in
          LocalInsertion(
            observation: ReaderSlotObservation(name: name, state: .validCard, answerToReset: nil))
        })
      let first = PublishedCardSlot.activation(Self.firstSlot)
      registry.publish([first])
      #expect(selection.activationTarget == .slot(Self.firstSlot))
      #expect(selection.target == .slot(Self.firstSlot))

      registry.publish([first, .activation(Self.secondSlot)])
      #expect(selection.activationTarget == .ambiguous)
      #expect(selection.target == .unchosen)

      registry.publish([first, .activation(Self.firstSlot)])
      #expect(selection.target == .unchosen)

      registry.publish([])
      #expect(selection.activationTarget == .noActivation)
      #expect(selection.target == .slot(Self.secondSlot))
    }

    @Test("no card listed leaves every reader open")
    internal func noCardListed() {
      #expect(CardSelection().target == .anyReader)
    }

    @Test("operations reach only the target's slot")
    internal func targetAdmitsSlots() {
      let chosen = ReaderTarget.slot(Self.secondSlot)
      #expect(ReaderTarget.anyReader.admits(slotNamed: Self.firstSlot))
      #expect(chosen.admits(slotNamed: Self.secondSlot))
      #expect(!chosen.admits(slotNamed: Self.firstSlot))
      #expect(!ReaderTarget.unchosen.admits(slotNamed: Self.secondSlot))
    }

    @Test("lines are ordered by holder line in Finnish collation")
    internal func orderedByName() {
      let names = [
        "\u{D6}hman Olli",
        "Zetterberg Ville",
        "\u{C4}yr\u{E4}m\u{F6} Matti",
        "Aalto Aino",
        "\u{C5}berg Eva",
      ]
      let cards = names.enumerated().map { index, name in
        DocumentChoice(
          publication: PublishedCardSlot(tokenID: "token-\(index)", slotName: "Reader \(index)"),
          holderLine: name)
      }
      #expect(
        CardSelection.ordered(cards).map(\.holderLine) == [
          "Aalto Aino",
          "Zetterberg Ville",
          "\u{C5}berg Eva",
          "\u{C4}yr\u{E4}m\u{F6} Matti",
          "\u{D6}hman Olli",
        ])
    }

    @Test("equal names keep a stable order by organisation, then by slot")
    internal func tiesAreStable() {
      let twin = DocumentChoice(
        publication: PublishedCardSlot(tokenID: "twin-token", slotName: Self.firstSlot),
        holderLine: "Virtanen Liisa")
      let ordered = CardSelection.ordered([Self.organisation, Self.citizen, twin])
      #expect(
        ordered.map(\.tokenID) == [twin.tokenID, Self.citizen.tokenID, Self.organisation.tokenID])
      #expect(CardSelection.ordered(Array(ordered.reversed())) == ordered)
    }

    @Test("the window keeps its order while cards come and go")
    internal func orderDoesNotFollowArrival() {
      let selection = CardSelection()
      selection.show([Self.organisation, Self.citizen])
      let first = selection.cards
      selection.show([Self.citizen, Self.organisation])
      #expect(selection.cards == first)
    }

    @Test("three or more cards can each be selected and keep choice when another card arrives")
    internal func threeOrMoreCardsSelection() {
      let selection = CardSelection()
      let third = DocumentChoice(
        publication: PublishedCardSlot(
          tokenID: "fi.refineid.ReFineID.token:refineid-card-test00003", slotName: "Third Reader"),
        holderLine: "Korhonen Matti")
      let fourth = DocumentChoice(
        publication: PublishedCardSlot(
          tokenID: "fi.refineid.ReFineID.token:refineid-card-test00004", slotName: "Fourth Reader"),
        holderLine: "Aalto Aino")
      selection.show([Self.citizen, Self.organisation, third])
      #expect(selection.cards.count == 3)
      #expect(selection.awaitsChoice)

      selection.choose(third.documentID)
      #expect(selection.target == .slot("Third Reader"))
      #expect(!selection.awaitsChoice)

      // Adding a fourth card preserves the holder's choice.
      selection.show([Self.citizen, Self.organisation, third, fourth])
      #expect(selection.cards.count == 4)
      #expect(selection.chosenCard == third)
      #expect(selection.target == .slot("Third Reader"))

      selection.choose(fourth.documentID)
      #expect(selection.target == .slot("Fourth Reader"))
    }

    @Test("PIN codes window title includes the chosen card number when multiple cards are present")
    internal func pinCodesWindowTitleIdentifiesChosenCard() {
      let first = DocumentChoice(
        publication: PublishedCardSlot(
          tokenID: "fi.refineid.ReFineID.token:refineid-card-123456789", slotName: Self.firstSlot),
        holderLine: "Virtanen Liisa")
      let second = DocumentChoice(
        publication: PublishedCardSlot(
          tokenID: "fi.refineid.ReFineID.token:refineid-card-ab0012345", slotName: Self.secondSlot),
        holderLine: "Virtanen Liisa")
      let third = DocumentChoice(
        publication: PublishedCardSlot(
          tokenID: "fi.refineid.ReFineID.token:refineid-card-987654321", slotName: "Third Reader"),
        holderLine: "Virtanen Liisa, Testiorganisaatio Oy")

      let selection = CardSelection()
      let plainTitle = String(localized: "PIN Codes")
      selection.show([first])
      selection.choose(first.documentID)
      #expect(PinCodesWindow.windowTitle(chosenCard: selection.chosenCard) == plainTitle)

      selection.show([first, second, third, Self.citizen])
      #expect(PinCodesWindow.windowTitle(chosenCard: selection.chosenCard) == plainTitle)
      selection.choose(Self.citizen.documentID)
      #expect(PinCodesWindow.windowTitle(chosenCard: selection.chosenCard) == plainTitle)

      selection.choose(first.documentID)
      #expect(
        PinCodesWindow.windowTitle(chosenCard: selection.chosenCard)
          == String(localized: "PIN Codes - Card: \("123456789")"))
      selection.choose(second.documentID)
      #expect(
        PinCodesWindow.windowTitle(chosenCard: selection.chosenCard)
          == String(localized: "PIN Codes - Card: \("AB0012345")"))

      selection.show([first, third])
      #expect(PinCodesWindow.windowTitle(chosenCard: selection.chosenCard) == plainTitle)
    }
  }
  extension DocumentChoice {
    internal init(publication: PublishedCardSlot, holderLine: String) {
      self.init(publication: publication, holderLine: holderLine, documentID: DocumentID())
    }
  }

  extension CardSelection {
    internal convenience init() {
      self.init(registry: DocumentRegistry())
    }
  }
#endif
