// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && FEATURE_CONTACTLESS

  import CardCore
  import SwiftUI

  /// The entry a sealed contactless card is waiting for: one box per
  /// printed digit.
  ///
  /// Shown only when the slot's answer proves the card is on the
  /// antenna, so it needs no explaining - a personal card's face says
  /// CAN over six digits, and the row shows CAN beside six boxes. The sixth
  /// digit submits on its own: the driver tries a number once, and a
  /// refused number is latched by fingerprint and never re-tried by
  /// itself, so the automatic try spends exactly one of the card's
  /// attempts per number entered. A refusal shakes the row and turns
  /// it red; typing again clears it. The boxes draw what the hidden
  /// field holds, and nothing can be selected or copied back out of
  /// them.
  internal struct SealedCardSection: View {
    /// The step a submitted number's service is on.
    ///
    /// One direction only: the card leaves, the card returns, the
    /// verdict arrives. Deriving the line from card presence alone
    /// flashed "take the card off" again the moment the card came
    /// back, which is the opposite of what the holder just did.
    internal enum Step {
      case liftCard
      case layCard
      case verdict
    }

    /// Keep the step with the prompt when the panel moves between layouts.
    internal struct Submission {
      internal let prompt: ScopedDriverAsk
      private let started = ContinuousClock.now
      internal private(set) var step: Step = .liftCard

      internal init(prompt: ScopedDriverAsk, occupied: [String]) {
        self.prompt = prompt
        update(occupied: occupied, lift: nil)
      }

      /// Only the submitting antenna can advance the instructions.
      internal mutating func update(
        occupied: [String], lift: CardPresence.ReaderLift?
      ) {
        let present = occupied.contains(prompt.slotName)
        let lifted = lift.map { $0.slotName == prompt.slotName && $0.observed > started } ?? false
        if step == .liftCard, !present || lifted {
          step = .layCard
        }
        if step == .layCard, present {
          step = .verdict
        }
      }
    }

    /// How long a submitted number is watched for its verdict.
    ///
    /// Nonisolated: the watching runs off the main actor. Long,
    /// because the verdict waits for the holder to take the card off
    /// and put it back, plus card PACE delay on NFC readers (which can
    /// take 40-50+ seconds); the watch ends early with the verdict.
    nonisolated private static let verdictPolls = 240

    /// The pause between looks, in milliseconds.
    nonisolated private static let refusalPollMilliseconds = 500

    /// Whether this run already took back an earlier run's number.
    @MainActor private static var withdrewEarlierOffer = false

    @Binding internal var submitted: Submission?
    internal let prompt: ScopedDriverAsk

    @State private var number = ""
    @State private var refused = false

    internal var body: some View {
      Group {
        if submitted?.prompt == prompt {
          instruction
        } else {
          entry
        }
      }
      .onAppear { refused = prompt.ask == .refusedAccessNumber }
    }

    /// The step the flow is on, forward only.
    ///
    /// The system looks at a card when it arrives, so the entered
    /// number is served by taking the card off and putting it back.
    /// Once the card is back the line does not return; the quiet
    /// indicator stands for the verdict being fetched.
    @ViewBuilder private var instruction: some View {
      switch submitted?.step {
      case .liftCard:
        Text("Take the card off the reader.")
          .foregroundStyle(.secondary)

      case .layCard:
        Text("Put the card back.")
          .foregroundStyle(.secondary)

      case .verdict, nil:
        ProgressView()
          .controlSize(.small)
      }
    }

    /// The label and one box per printed digit; the sixth digit
    /// submits.
    private var entry: some View {
      CodeBoxesField(
        label: String(localized: "Card Access Number (CAN)"),
        identifier: "sealedCardAccessNumber",
        caption: "CAN",
        length: CardAccessNumber.digitCount,
        groupSize: nil,
        concealed: true,
        text: $number,
        refused: $refused,
        filter: LimitedDigits.cardAccessNumber,
        onComplete: submit
      )
    }

    /// Takes back the number an earlier run offered, once per run;
    /// quitting takes back the current one.
    ///
    /// Not when the card leaves. A contactless card leaves the field
    /// between taps, the offer exists to serve the next tap, and
    /// every contactless session - PIN management included - runs
    /// PACE again and needs it. Not when the window opens again
    /// either: the app outlives its window. The app run is the
    /// offer's lifetime.
    @MainActor
    internal static func withdrawOfferedNumber() {
      guard !withdrewEarlierOffer else { return }
      withdrewEarlierOffer = true
      Task.detached(priority: .utility) {
        CardCredentialStore.withdrawCardAccessNumberFromDriver()
      }
    }

    /// The offer survives the requested lift and retap on this antenna.
    ///
    /// Only a new event or a publication on this reader ends the wait.
    private func submit(_ digits: String) {
      CardPresence.shared.reconcileReaderInsertions()
      guard submitted == nil, DocumentRegistry.shared.accepts(prompt) else { return }
      number = ""
      submitted = Submission(
        prompt: prompt, occupied: CardPresence.shared.occupiedReaderSlotNames)
      let target = prompt
      let offer = ReaderCanOffer(slotName: target.slotName)
      Task {
        let offered = await Task.detached(priority: .utility) {
          offer.publish(digits: digits)
        }.value
        if offered {
          for _ in 0..<Self.verdictPolls {
            try? await Task.sleep(for: .milliseconds(Self.refusalPollMilliseconds))
            guard submitted?.prompt == target else { break }
            let registry = DocumentRegistry.shared
            if let document = registry.activationDocument(in: target.slotName),
              registry.activations[offer.activationTokenID]?.documentID == document
            {
              ActivationWatch.shared.management.activationNumber = (document, digits)
              break
            }
            if DocumentRegistry.shared.answered(target) { break }
          }
          await Task.detached(priority: .utility) {
            offer.withdraw()
          }.value
        }
        guard submitted?.prompt == target else { return }
        submitted = nil
      }
    }
  }

#endif
