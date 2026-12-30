// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

extension DocumentRegistry {
  /// A form without a slot picker needs one uninterrupted, unambiguous insertion.
  internal struct SoleReader: Hashable {
    internal let document: DocumentID
    internal let revision = UUID()

    fileprivate init(_ document: DocumentID) {
      self.document = document
    }
  }

  #if os(iOS)
    internal enum SetupSource: Equatable {
      case antenna(Antenna, UUID)
      case virtual(UUID, UUID)
    }

    /// Classification evidence for one setup read, without any credentials.
    internal struct AntennaActivation: Equatable {
      internal let source: SetupSource
      internal let classification: ActivationClassification
      internal let needs: CardActivationNeeds
      internal let lengths: CardPinLengths
    }

    internal enum ActivationTarget: Equatable {
      case antenna(AntennaActivation)
      case reader(UUID)
    }

    /// Recreate credential controls on a retap or a new token mint.
    internal struct ReaderForm: Hashable {
      internal let reader: SoleReader
      internal let publication: UUID
      internal let activation: String?
    }

    internal var setupSource: SetupSource? {
      if DemoMode.shared.isActive { return .virtual(DemoMode.shared.sourceID, setupGeneration) }
      return Antenna(in: self).map { .antenna($0, setupGeneration) }
    }

    /// The sole live reader insertion takes priority over an antenna observation.
    internal var activationTarget: ActivationTarget? {
      let demo = DemoMode.shared
      if demo.isActive {
        if demo.isReaderCardPresent {
          return demo.activationNeeds.any ? .reader(demo.sourceID) : nil
        }
      } else if let form = readerForm, let mint = form.activation {
        guard activationProgress[mint]?.any != false else { return nil }
        return .reader(form.reader.revision)
      }
      guard let antennaActivation, antennaActivation.source == setupSource else { return nil }
      return .antenna(antennaActivation)
    }

    /// An empty token still present after the final write grants no key use.
    internal var awaitingReaderPublication: Bool {
      guard !DemoMode.shared.isActive, let mint = readerForm?.activation else { return false }
      return activationProgress[mint]?.any == false
    }

    /// Nil until both factory flags have been resolved for this selection.
    internal var pendingActivationNeeds: CardActivationNeeds? {
      switch activationTarget {
      case .antenna(let pending):
        pending.needs
      case .reader:
        DemoMode.shared.isActive
          ? DemoMode.shared.activationNeeds
          : readerForm?.activation.flatMap { activationProgress[$0] }
      case nil:
        nil
      }
    }

    internal var readerForm: ReaderForm? {
      guard let choice = soleReader, accepts(choice),
        let state = reader.retries(for: choice.document)
      else { return nil }
      return ReaderForm(
        reader: choice, publication: state.revision,
        activation: activations.first { $0.value.documentID == choice.document }?.key)
    }

    /// A hold that finished after the source changed cannot open a form for its replacement.
    internal func recordActivation(_ evidence: AntennaActivation) -> Bool {
      guard evidence.classification.scheme != nil, evidence.needs.any,
        evidence.source == setupSource
      else { return false }
      antennaActivation = evidence
      return true
    }

    /// Reopening after a partially successful activation asks only for the remaining PIN.
    internal func updateActivation(_ original: AntennaActivation, remaining: CardActivationNeeds)
      -> Bool
    {
      guard activationTarget == .antenna(original) else { return false }
      antennaActivation =
        remaining.any
        ? AntennaActivation(
          source: original.source, classification: original.classification,
          needs: remaining, lengths: original.lengths)
        : nil
      return true
    }

    /// End pending setup even when the next operation uses the same antenna.
    internal func clearAntennaActivation() {
      setupGeneration = UUID()
      antennaActivation = nil
    }
  #endif

  /// A mint only proves that activation is pending.
  ///
  /// The read-only probe determines which PINs the form can ask for.
  /// No evidence survives a remint.
  internal func recordActivation(_ needs: CardActivationNeeds, for mint: String) {
    guard let insertion = activations[mint], isCurrent(reader, insertion) else { return }
    guard activationProgress[mint] != needs, activationProgress[mint]?.any != false else { return }
    activationProgress[mint] = needs
    if !needs.any { rebuild() }
  }

  internal func candidate(for document: DocumentID) -> CardMaintenance.UncheckedCard? {
    guard let insertion = insertions.values.first(where: { $0.documentID == document }) else {
      return nil
    }
    return reader.candidate(insertion)
  }

  internal func binding(for target: ReaderTarget) -> DocumentID? {
    let candidates = insertions.values.filter { target.admits(slotNamed: $0.slotName) }
    return candidates.count == 1 ? candidates.first?.documentID : nil
  }

  internal func resolvedSoleReader(
    _ next: [String: LocalInsertion], inventory: SmartCardAdapter.Inventory
  ) -> SoleReader? {
    let occupied = inventory.observations.filter(\.isCardPresent)
    if inventory.priority == .occupied, occupied.count == 1, let slot = occupied.first,
      slot.state == .validCard, let insertion = next[slot.name], next.count == 1,
      insertion.observation == slot
    {
      if soleReader?.document == insertion.documentID, routeMonitor.permits(sessionRoute) {
        return soleReader
      }
      return SoleReader(insertion.documentID)
    }
    return nil
  }

  internal func accepts(_ choice: SoleReader?) -> Bool {
    guard let choice, choice == soleReader, routeMonitor.permits(.reader(choice)),
      let insertion = insertions.values.first(where: { $0.documentID == choice.document })
    else { return false }
    return isCurrent(reader, insertion)
  }
}
