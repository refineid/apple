// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Pure reader enumeration, mute-card classification, and slot selection over
/// ``ReaderSlotObservation`` values.
public enum HarnessReaderInventory {
  /// Classifies a slot observation's physical interface from its ATR when
  /// present, falling back to slot-name heuristics (`PICC`, `CL`, `NFC`, `Contactless`).
  public static func interface(for observation: ReaderSlotObservation) -> HarnessInterface {
    if let atr = observation.answerToReset, !atr.isEmpty {
      return AnswerToReset.indicatesContactlessInterface(bytes: atr) ? .nfc : .contact
    }
    let lowered = observation.name.lowercased()
    let contactlessHints = ["picc", "contactless", "nfc", "cl "]
    if contactlessHints.contains(where: { lowered.contains($0) }) {
      return .nfc
    }
    return .contact
  }

  /// Selects the single responsive slot matching `targetInterface` and an
  /// optional case-insensitive substring `slotFilter`, surfacing mute-card
  /// diagnosis distinctly from empty slots.
  public static func selectSlot(
    from observations: [ReaderSlotObservation],
    interface targetInterface: HarnessInterface,
    slotFilter: String?
  ) throws -> ReaderSlotObservation {
    let filtered = applyFilter(observations, slotFilter: slotFilter)
    switch ReaderSlotDiagnosis.diagnose(filtered) {
    case .noReaders:
      if slotFilter != nil {
        throw HarnessError.noMatchingCard(interface: targetInterface, filter: slotFilter)
      }
      throw HarnessError.noReaders

    case .noCardPresent:
      throw HarnessError.noMatchingCard(interface: targetInterface, filter: slotFilter)

    case .cardMute(let readers):
      throw HarnessError.muteCard(readers: readers)

    case .responsive(let responsive):
      if let match = responsive.first(where: { Self.interface(for: $0) == targetInterface }) {
        return match
      }
      let muteMatchingInterface = filtered.filter { observation in
        observation.isCardMute && Self.interface(for: observation) == targetInterface
      }
      if !muteMatchingInterface.isEmpty {
        throw HarnessError.muteCard(readers: muteMatchingInterface.map(\.name))
      }
      throw HarnessError.noMatchingCard(interface: targetInterface, filter: slotFilter)
    }
  }

  /// Formats a human-readable reader table with mute diagnosis and card-type
  /// identification (zero PII).
  public static func formatSummary(_ observations: [ReaderSlotObservation]) -> String {
    guard !observations.isEmpty else {
      return "No smart-card readers attached."
    }
    var lines: [String] = []
    for observation in observations {
      lines.append(formatRow(observation))
    }
    switch ReaderSlotDiagnosis.diagnose(observations) {
    case .cardMute(let readers):
      lines.append(
        "Diagnosis: card is physically present but did not answer reset (MUTE): "
          + readers.joined(separator: ", ")
      )

    case .noCardPresent:
      lines.append("Diagnosis: readers attached, no card present.")

    case .noReaders:
      lines.append("Diagnosis: no readers attached.")

    case .responsive(let responsive):
      lines.append("Diagnosis: \(responsive.count) responsive card(s) ready.")
    }
    return lines.joined(separator: "\n")
  }

  private static func applyFilter(
    _ observations: [ReaderSlotObservation],
    slotFilter: String?
  ) -> [ReaderSlotObservation] {
    guard let slotFilter, !slotFilter.isEmpty else {
      return observations
    }
    let needle = slotFilter.lowercased()
    return observations.filter { $0.name.lowercased().contains(needle) }
  }

  private static func formatRow(_ observation: ReaderSlotObservation) -> String {
    let iface = interface(for: observation).rawValue
    let stateLabel = describeState(observation)
    let modelLabel = describeModel(observation)
    return "- [\(iface)] \(observation.name): state=\(stateLabel)\(modelLabel)"
  }

  private static func describeState(_ observation: ReaderSlotObservation) -> String {
    if observation.isCardMute {
      return "MUTE(no ATR)"
    }
    switch observation.state {
    case .empty:
      return "empty"

    case .missing:
      return "missing"

    case .muteCard:
      return "MUTE"

    case .probing:
      return "probing"

    case .validCard:
      return "validCard"
    }
  }

  private static func describeModel(_ observation: ReaderSlotObservation) -> String {
    guard let atrBytes = observation.answerToReset, !atrBytes.isEmpty else {
      return ""
    }
    var details: [String] = ["atrLen=\(atrBytes.count)B"]
    if let parsed = AnswerToReset(bytes: atrBytes),
      let model = FineidCardModel.classify(answerToReset: parsed)
    {
      details.append("model=\"\(model.displayName)\"")
    } else if let identified = CardTypeIdentification.identify(answerToReset: atrBytes) {
      let confidence = identified.confidence == .documented ? "documented" : "family"
      details.append("card=\"\(identified.name)\"(\(confidence))")
    }
    return " " + details.joined(separator: " ")
  }
}
