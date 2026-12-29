// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation
import Testing

@testable import RefineIDTestHost

@Suite
internal struct NearFieldProgressTests {
  @Test
  internal func onlySuccessfulOperationsFinish() {
    for operation in NearFieldOperation.allCases {
      var meter = NearFieldMeter(operation)
      #expect(meter.percentage == 0)
      for step in operation.steps {
        meter.reach(step)
        var failure = meter
        failure.fail(at: step)
        failure.finish()
        #expect(failure.percentage < 100)
      }
      meter.advance()
      #expect(meter.percentage < 100)
      meter.finish()
      #expect(meter.percentage == 100)
      #expect(NearFieldMeter(operation).percentage == 0)
    }
  }

  @Test
  internal func paceRoundsAndCertificateBytesStayWithinTheirStep() {
    var meter = NearFieldMeter(.setup)
    meter.reach(.secureChannel)
    #expect(meter.percentage == 20)
    meter.record(.pace(.nonce))
    #expect(meter.percentage == 25)
    meter.record(.pace(.mapping))
    #expect(meter.percentage == 30)
    meter.record(.pace(.agreement))
    #expect(meter.percentage == 35)
    meter.record(.pace(.confirmation))
    #expect(meter.percentage == 40)
    #expect(meter.states == [.done, .done, .running, .waiting, .waiting])
    meter.channelOpened()
    meter.record(.certificate(accepted: 150, total: 600))
    #expect(meter.percentage == 45)
    meter.record(.certificate(accepted: 75, total: 600))
    meter.record(.certificate(accepted: 1, total: 0))
    meter.record(.pace(.nonce))
    #expect(meter.percentage == 45)
    meter.record(.certificate(accepted: 600, total: 600))
    #expect(meter.percentage == 60)
    meter.reach(.registered)
    #expect(meter.percentage == 80)
    meter.fail(at: nil)
    #expect(meter.percentage == 80)
  }

  @Test
  internal func signatureCountUsesOnlyRecordedResults() {
    let sheet = NearFieldSheet(.signature) { _ in
      // Inspect the meter directly without displaying a system sheet.
    }
    sheet.reach(.secureChannel)
    sheet.channelOpened()
    sheet.tracking {
      CardOperationProgress.observer?(.verifying)
      #expect(sheet.current.percentage == 60)
      CardOperationProgress.observer?(.signing)
      #expect(sheet.current.percentage == 80)
      CardOperationProgress.observer?(.recordedSignatures(completed: 1, total: 2))
      #expect(sheet.current.percentage == 90)
      CardOperationProgress.observer?(.verifying)
      #expect(sheet.current.percentage == 90)
      CardOperationProgress.observer?(.recordedSignatures(completed: 2, total: 2))
      #expect(sheet.current.percentage == 99)
    }
    #expect(CardOperationProgress.observer == nil)
    sheet.finish()
    #expect(sheet.current.percentage == 100)
  }

  @Test
  internal func travelCompletionWaitsForDocumentChecks() {
    #expect(NearFieldMeter.travelOpening.hasPrefix("0 %\n"))
    let status = NearFieldMeter.Document(CardAnswers.passport).title
    #expect(status == String(localized: "Reading passport"))
    #expect(!NearFieldMeter.travelOpening.contains(status))
    let other = NearFieldMeter.Document(CardAnswers.thalesV51Contactless).title
    #expect(other == NearFieldOperation.identity.title)
    #expect(NearFieldMeter.Document(nil).title == String(localized: "Reading"))
    for percent in [0, 1, 63, 99, 100] {
      let count = "\(min(percent, 99)) %"
      let expected = String(localized: "\(count) complete")
      let message = NearFieldMeter.travel(status, received: percent)
      #expect(message.components(separatedBy: "\n") == [status, "", expected])
    }
    let full = "100 %"
    #expect(NearFieldMeter.travelComplete.hasSuffix("\n\n" + String(localized: "\(full) complete")))
  }
}
