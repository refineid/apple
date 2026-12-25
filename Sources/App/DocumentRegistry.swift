// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import CryptoTokenKit
import Foundation
import Observation

/// The live local catalog shared by card selection and travel workflows.
@Observable
@MainActor
internal final class DocumentRegistry {
  internal static let shared = DocumentRegistry(
    isCurrent: { reader, insertion in reader.isCurrent(insertion) },
    activationChanged: { bindings in
      #if os(macOS)
        ActivationWatch.shared.updateActivations(bindings)
      #endif
    })

  /// Empty activation tokens keyed by mint, each bound to its live insertion.
  internal private(set) var activations: [String: LocalInsertion] = [:]
  private let isCurrent: (LocalDocumentReader, LocalInsertion) -> Bool
  private let activationChanged: ([String: LocalInsertion]) -> Void

  internal private(set) var insertions: [String: LocalInsertion] = [:]
  internal private(set) var documents: [DocumentID: IdentityDocument] = [:]
  internal private(set) var prompts: [String: ScopedDriverAsk] = [:]
  private let reader = LocalDocumentReader()
  // Only an observed departure establishes a vacancy. A new reader's
  // watcher events can precede its first slot observation.
  private var vacantSlots: Set<String> = []
  private var pendingPublications: [PublishedCardSlot] = []
  private var withdrawn: Set<String> = []
  private var events: [ScopedDriverAsk] = []
  private var retired: Set<UUID> = []
  // A nonce may arrive before the first slot observation. Once matched,
  // retain its owner while published and retire the nonce on withdrawal.
  // A replay after withdrawal must never acquire a different owner.
  private var activationOwners: [String: DocumentID] = [:]
  private var retiredActivations: Set<String> = []
  private var pendingActivations: [String: LocalInsertion] = [:]
  private var publications: [String: PublishedCardSlot] = [:]
  private var names: [DocumentID: String] = [:]

  internal var singlePassport: LocalInsertion? {
    let passports = insertions.values.filter { documents[$0.documentID]?.kind == .finnishPassport }
    return passports.count == 1 ? passports.first : nil
  }

  internal var publishedIDs: Set<String> { Set(publications.values.map(\.tokenID)) }
  internal var publishedSlots: Set<String> { Set(publications.keys) }

  internal var bindings: [String: DocumentID] {
    insertions.mapValues(\.documentID)
  }

  internal init(
    isCurrent: @escaping (LocalDocumentReader, LocalInsertion) -> Bool,
    activationChanged: @escaping ([String: LocalInsertion]) -> Void
  ) {
    self.isCurrent = isCurrent
    self.activationChanged = activationChanged
  }

  internal func observe(
    _ observations: [ReaderSlotObservation], slots: [String: TKSmartCardSlot]
  ) {
    // A watcher snapshot may precede the inventory for a new reader.
    // Only an explicit vacancy ends the wait for an unmatched mint.
    let empty = observations.filter { $0.state == .empty || $0.state == .missing }
    let vacancies = Set(empty.map(\.name))
    for token in pendingPublications where vacancies.contains(token.slotName) {
      let mint = token.tokenID
      if activationOwners[mint] == nil, ActivationTokenIdentity.isEvent(tokenID: mint) {
        retiredActivations.insert(mint)
      }
    }
    replace(reader.observe(observations, slots: slots))
  }

  /// Retire the old association before accepting events for a replacement.
  internal func replace(_ current: [LocalInsertion]) {
    let valid = current.filter { insertion in
      insertion.observation.state == .validCard
        && CardTransport.transport(forSlotNamed: insertion.slotName) == .reader
    }
    let grouped = Dictionary(grouping: valid, by: \.slotName)
    let next = grouped.compactMapValues { $0.count == 1 ? $0.first : nil }
    retireDisplacedEvents(next)
    guard next != insertions else { return }
    vacantSlots.formUnion(insertions.keys)
    vacantSlots.subtract(next.keys)
    for (name, previous) in insertions where next[name] != previous {
      publications[name] = nil
      names[previous.documentID] = nil
    }
    insertions = next
    reconcilePublications()
    rebuild()
  }

  /// Even an unchanged empty scan supersedes unmatched events received earlier.
  private func retireDisplacedEvents(_ next: [String: LocalInsertion]) {
    func displaced(_ name: String) -> Bool {
      guard let insertion = next[name] else { return true }
      return insertions[name].map { $0 != insertion } ?? false
    }
    for token in pendingPublications
    where displaced(token.slotName) && !ActivationTokenIdentity.isEvent(tokenID: token.tokenID) {
      withdrawn.insert(token.tokenID)
    }
    for event in events where displaced(event.slotName) {
      retired.insert(event.insertionID)
    }
  }

  /// The watcher supplies a complete snapshot, including removals.
  internal func receive(_ updates: [ScopedDriverAsk]) {
    events = updates
    retired.formIntersection(updates.map(\.insertionID))
    rebuild()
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

  internal func accepts(_ prompt: ScopedDriverAsk) -> Bool {
    prompts[prompt.slotName] == prompt && prompt.ask != .cardSlot
  }

  internal func activationDocument(in slot: String) -> DocumentID? {
    guard activations.count == 1, let card = activations.values.first,
      card.slotName == slot
    else { return nil }
    return card.documentID
  }

  internal func answered(_ prompt: ScopedDriverAsk) -> Bool {
    if publications[prompt.slotName] != nil { return true }
    if activationDocument(in: prompt.slotName) != nil { return true }
    guard let next = prompts[prompt.slotName] else { return false }
    return next.insertionID != prompt.insertionID
  }

  internal func publish(_ tokens: [PublishedCardSlot]) {
    let live = Set(tokens.map(\.tokenID))
    for token in pendingPublications
    where !live.contains(token.tokenID) && ActivationTokenIdentity.isEvent(tokenID: token.tokenID) {
      retiredActivations.insert(token.tokenID)
      activationOwners[token.tokenID] = nil
    }
    pendingPublications = tokens
    withdrawn.formIntersection(live)
    reconcilePublications()
    rebuild()
  }

  /// A delayed withdrawal cannot turn the previous token into the new card.
  internal func removed(tokenID: String) {
    publish(pendingPublications.filter { $0.tokenID != tokenID })
  }

  private func reconcilePublications() {
    for token in pendingPublications
    where vacantSlots.contains(token.slotName)
      && !ActivationTokenIdentity.isEvent(tokenID: token.tokenID)
    {
      withdrawn.insert(token.tokenID)
    }
    let eligible = pendingPublications.filter { !withdrawn.contains($0.tokenID) }
    pendingActivations = [:]
    for token in eligible where ActivationTokenIdentity.isEvent(tokenID: token.tokenID) {
      guard !retiredActivations.contains(token.tokenID) else { continue }
      guard let insertion = insertions[token.slotName],
        insertion.observation.cardModel != .finnishPassport, isCurrent(reader, insertion)
      else { continue }
      if let owner = activationOwners[token.tokenID], owner != insertion.documentID { continue }
      activationOwners[token.tokenID] = insertion.documentID
      pendingActivations[token.tokenID] = insertion
    }
    let activationSlots = Set(pendingActivations.values.map(\.slotName))
    // An empty activation token excludes a conflicting identity for this slot only.
    let ready = eligible.filter { token in
      !activationSlots.contains(token.slotName)
        && !ActivationTokenIdentity.recognizes(tokenID: token.tokenID)
    }
    let groups = Dictionary(grouping: ready, by: \.slotName)
    let next = groups.compactMapValues { $0.count == 1 ? $0.first : nil }
      .filter { insertions[$0.key] != nil }
    guard next != publications else { return }
    for (slot, old) in publications where next[slot] != old {
      if let insertion = insertions[slot] { names[insertion.documentID] = nil }
    }
    publications = next
  }

  internal func choices() async -> [DocumentChoice] {
    let captured = bindings
    let published = publications
    let found = await Task.detached(priority: .utility) {
      published.values.compactMap { item -> DocumentChoice? in
        guard let document = captured[item.slotName],
          let holder = PublishedIdentityName.name(ofTokenIdentifier: item.tokenID)
        else { return nil }
        return DocumentChoice(publication: item, holderLine: holder, documentID: document)
      }
    }.value
    guard !Task.isCancelled else { return [] }
    let live = found.filter { row in
      insertions[row.slotName]?.documentID == row.documentID
        && publications[row.slotName]?.tokenID == row.tokenID
    }
    names = Dictionary(uniqueKeysWithValues: live.map { ($0.documentID, $0.holderLine) })
    rebuild()
    return live.filter { documents[$0.documentID]?.holderLine == $0.holderLine }
  }

  internal func hasPrintedSerial(_ slot: String) -> Bool {
    publications[slot]?.printedSerial != nil
  }

  internal func printedSerial(for insertion: LocalInsertion) -> String? {
    guard insertions[insertion.slotName] == insertion else { return nil }
    return documents[insertion.documentID]?.printedNumber?.value
  }

  private func currentEvents() -> [ScopedDriverAsk] {
    for event in events where vacantSlots.contains(event.slotName) {
      retired.insert(event.insertionID)
    }
    return events.filter { !retired.contains($0.insertionID) }
  }

  private func lifecycle(
    kind: DocumentKind, prompt: ScopedDriverAsk?, activation: Bool, published: Bool
  ) -> DocumentLifecycle {
    switch prompt?.ask {
    case nil where activation && kind != .unrecognized:
      .awaitingActivation
    case .cardAccessNumber where kind.capabilities.unsealCredential == .personalCan:
      .awaitingCan(refused: false)
    case .refusedAccessNumber where kind.capabilities.unsealCredential == .personalCan:
      .awaitingCan(refused: true)
    case .cardSlot where kind.capabilities.unsealCredential == .organizationCredential:
      .awaitingCardSlot
    default:
      published ? .ready : .unresolved
    }
  }

  private func rebuild() {
    let grouped = Dictionary(grouping: currentEvents(), by: \.slotName)
    var visible: [String: ScopedDriverAsk] = [:]
    let pending = pendingActivations
    let activationSlots = Set(pending.values.map(\.slotName))
    var catalog: [DocumentID: IdentityDocument] = [:]
    for (name, insertion) in insertions {
      let observation = insertion.observation
      let kind = DocumentKind(model: observation.cardModel)
      let publication = publications[name]
      if !activationSlots.contains(name), publication == nil, observation.interface == .contactless,
        kind != .finnishPassport, let group = grouped[name], group.count == 1
      {
        visible[name] = group.first
      }
      let lifecycle = lifecycle(
        kind: kind, prompt: visible[name], activation: activationSlots.contains(name),
        published: publication != nil)
      guard
        let source = DocumentSource(
          local: insertion.readerID, kind: kind, lifecycle: lifecycle,
          certificates: nil, pinStatus: nil,
          activation: lifecycle == .awaitingActivation ? .ready : .undecided, at: Date())
      else { continue }
      catalog[insertion.documentID] = IdentityDocument(
        documentID: insertion.documentID, source: source, otherSources: [],
        printedNumber: publication?.printedSerial.flatMap(PrintedSerial.init(printed:)),
        holderLine: names[insertion.documentID])
    }
    if visible != prompts { prompts = visible }
    if catalog != documents { documents = catalog }
    if pending != activations {
      activations = pending
      activationChanged(pending)
    }
  }
}
