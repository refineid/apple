// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Reading `EF.DIR` (`3F00/2F00`) to inspect application labels such as
/// `"Organisaatiokortti"` and `"Estonian eID"`.
extension CardOperations {
  /// Selects the main file and reads `EF.DIR` (`2F00`) with confirmed EOF.
  ///
  /// When `EF.DIR` unambiguously announces `"Organisaatiokortti"`, memoizes
  /// `.organization` numbering for this session.
  public func readApplicationDirectory() throws -> ApplicationDirectory {
    try selectMainFile()
    try selectFirstThatSucceeds([
      .selectElementaryFile(.applicationDirectory),
      .selectFile(.applicationDirectory, selectionP1: Iso7816Values.selectByFileIdP1),
    ])
    let read = try readBinaryConfirmed()
    guard let directory = ApplicationDirectory(confirmedRead: read) else {
      throw CardOperationError.malformedResponse
    }
    if directory.indicatesOrganizationCard {
      referenceMemo.resolved = .organization
    }
    return directory
  }
}
