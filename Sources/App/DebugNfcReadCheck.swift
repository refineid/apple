// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if DEBUG && REFINEID_LOCAL_CARD && os(iOS)
  import CardCore
  import Foundation

  /// Timings from one exclusive, read-only card queue.
  ///
  /// Only the two personal card read probes construct this transport.
  /// It never receives PINs, signing requests or data-changing commands.
  internal final class DebugNfcReadCheck: CardReadObserver {
    internal enum Mode {
      case comparison
      case recognition
    }

    internal enum Phase: String {
      case authentication = "authentication"
      case chip = "chip"
      case login = "login"
      case pace = "pace"
      case prefix = "prefix"
      case publication = "publication"
      case recognition = "recognition"
      case read = "read"
      case repeated = "repeated"
      case signing = "signing"
    }

    private static let headerLength = 4
    private let channel: any CardChannel
    private let origin = ContinuousClock.now
    private var started = ContinuousClock.now
    private var waiting: Duration = .zero
    private var commands = 0

    internal var readChunkLength: ReadChunkLength { channel.readChunkLength }

    internal init(_ channel: any CardChannel) {
      self.channel = channel
    }

    /// Check a known card up to the credential boundary.
    ///
    /// No PIN, signature, registration or change to the selected card is requested.
    @MainActor
    internal static func run(_ mode: Mode) async -> Bool {
      let start = ContinuousClock.now
      guard case .personal(let prime)? = PhoneCardPrime.current else { return false }
      let registration = DocumentRegistry.shared.savedPersonalRegistration
      if mode == .recognition {
        guard let registration, registration.numbering == .citizen,
          registration.chip == prime.chipSerial, registration.certificate == prime.certDER
        else { return false }
      }
      DebugConsole.emit("nfc-lookup ms=" + TraceTiming.milliseconds(start.duration(to: .now)))
      do {
        let session = try await NearFieldCardSession.open(showing: .cardStatus)
        defer { session.end() }
        let sheet = session.meter(.cardStatus)
        return try await CardPriming.onCardQueue {
          try session.withCardSession { transport in
            let check = Self(transport)
            let opener = CardMaintenance.CardOpener<Never>.cardAccessNumber(prime.can)
            sheet.reach(.secureChannel)
            guard
              case .opened(let operations) = CardMaintenance.openedNearFieldOperations(
                over: check, kind: .personal, opener: opener)
            else { return false }
            check.report(.pace)
            if mode == .recognition {
              guard let registration else { return false }
              try operations.recognizeRegisteredCard(registration)
              check.report(.recognition)
              return true
            }
            sheet.reach(.certificate)
            guard check.matches(prime, registration: registration, on: operations) else {
              return false
            }
            DebugConsole.emit("nfc-check passed")
            return true
          }
        }
      } catch {
        return false
      }
    }

    private static func hex(_ bytes: Data) -> String {
      bytes.map { String(format: "%02X", $0) }.joined()
    }

    private static func statusText(_ status: StatusWord) -> String {
      if case .pinIncorrect = status { return "63Cx" }
      return String(format: "%04X", status.encoded)
    }

    internal func completedRead(_ command: CommandApdu, count: Int, status: StatusWord) {
      let query = Self.hex(command.encoded)
      DebugConsole.emit("nfc-read cmd=\(query) data=\(count) sw=\(Self.statusText(status))")
    }

    internal func transmit(_ payload: Data) throws -> Data {
      let start = ContinuousClock.now
      let response: Data
      do {
        response = try channel.transmit(payload)
      } catch {
        DebugConsole.emit(
          "nfc-frame failed ms=" + TraceTiming.milliseconds(start.duration(to: .now)))
        throw error
      }
      let duration = start.duration(to: .now)
      waiting += duration
      commands += 1
      let header = Self.hex(payload.prefix(Self.headerLength))
      let status = response.suffix(ResponseApdu.statusWordLength)
      let word =
        status.count == ResponseApdu.statusWordLength
        ? Self.statusText(
          StatusWord(sw1: status[status.startIndex], sw2: status[status.startIndex + 1]))
        : "----"
      let elapsed = TraceTiming.milliseconds(origin.duration(to: start))
      DebugConsole.emit(
        "nfc-frame at=\(elapsed) hdr=\(header) tx=\(payload.count) rx=\(response.count)"
          + " sw=\(word) ms=\(TraceTiming.milliseconds(duration))")
      return response
    }

    internal func report(_ phase: Phase) {
      let elapsed = TraceTiming.milliseconds(started.duration(to: .now))
      let waitTime = TraceTiming.milliseconds(waiting)
      DebugConsole.emit(
        "nfc-io \(phase.rawValue) commands=\(commands) wait=\(waitTime) ms=\(elapsed)")
      waiting = .zero
      commands = 0
      started = .now
    }

    private func matches(
      _ prime: PrimedIdentity, registration: PrimeStore.Registration?, on operations: CardOperations
    ) -> Bool {
      if prime.cardNumbering == .citizen {
        // Exercise the real decision while this channel is still fresh.
        // Subsequent independent reads measure the alternatives.
        guard let registration,
          registration.numbering == .citizen, registration.chip == prime.chipSerial,
          (try? operations.authenticationLeaf(for: registration)) == prime.certDER
        else { return false }
        report(.login)
        let prefix = try? operations.readElementaryFile(
          .tokenInfo, expectedLength: TokenInfoFile.serialWindow)
        let complete = prefix.map { bytes in
          TokenInfoFile.prefixContainsSerial(bytes, expected: prime.chipSerial)
        }
        report(.prefix)
        DebugConsole.emit(complete == true ? "nfc-prefix matched" : "nfc-prefix unavailable")
        guard (try? operations.readChipSerial()) == prime.chipSerial else { return false }
        report(.chip)
      }
      guard let auth = try? operations.sessionCertificate(.authentication),
        auth == prime.certDER
      else { return false }
      report(.authentication)
      guard operations.canPublishCertificate(.authentication, leaf: auth)
      else { return false }
      report(.publication)
      var signingSlot = CertificateSlot.qualifiedSignature
      if let expected = prime.signatureCertDER {
        if (try? operations.sessionCertificate(signingSlot)) == nil {
          signingSlot = .secondQualifiedSignature
        }
        guard let leaf = try? operations.sessionCertificate(signingSlot),
          leaf == expected, operations.canPublishCertificate(.qualifiedSignature, leaf: leaf)
        else { return false }
        report(.signing)
      }
      guard (try? operations.sessionCertificate(.authentication)) == auth else { return false }
      if let expected = prime.signatureCertDER,
        (try? operations.sessionCertificate(signingSlot)) != expected
      {
        return false
      }
      report(.repeated)
      return true
    }
  }
#endif
