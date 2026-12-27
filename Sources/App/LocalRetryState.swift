// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CardCore
import Foundation

/// Counter details belong to one local publication, or one recovered handle.
@MainActor
internal final class LocalRetryState {
  #if os(iOS)
    internal let revision = UUID()
  #endif
  internal let publication: PublishedCardSlot?
  internal var opened = false
  internal var certificates: DocumentCertificates?
  /// Application selection survives a counter refresh on this publication.
  internal private(set) var numbering: CredentialReferenceSet?
  internal private(set) var report: CredentialProbeReport?
  internal private(set) var requiresChange = false
  private let changed: () -> Void

  internal init(publication: PublishedCardSlot?, changed: @escaping () -> Void) {
    self.publication = publication
    self.changed = changed
  }

  internal func record(_ report: CredentialProbeReport?) {
    if let report { numbering = report.numbering }
    self.report = report
    if requiresChange, report?.pin2ChangeRecord != .changed {
      requireChange()
      return
    }
    requiresChange = report?.pin2RequiresChangeBeforeSigning ?? false
    changed()
  }

  internal func requireChange() {
    requiresChange = true
    if let report {
      self.report = CredentialProbeReport(
        pin1: report.pin1, pin2: report.pin2, puk: report.puk,
        numbering: report.numbering, pin2ChangeRecord: .unchanged)
    }
    changed()
  }
}
