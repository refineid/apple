// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import Foundation
  import Testing

  @testable import RefineIDTestHost

  /// The stamp switch reads off unless enabled.
  ///
  /// Serialized: the tests share one isolated domain and take turns.
  @Suite(.serialized)
  internal struct StampStoreTests {
    /// An isolated domain; the tests never touch the shared defaults.
    private static func freshDefaults() throws -> UserDefaults {
      let name = "StampStoreTests"
      let defaults = try #require(UserDefaults(suiteName: name))
      defaults.removePersistentDomain(forName: name)
      return defaults
    }

    /// A minimal single-page blank A4 PDF for testing page placement.
    private static func blankPdf() -> Data {
      var text = "%PDF-1.7\n"
      var offsets: [Int] = []
      let bodies = [
        (1, "<< /Type /Catalog /Pages 2 0 R >>"),
        (2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
        (3, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>"),
      ]
      for (number, body) in bodies {
        offsets.append(text.utf8.count)
        text += "\(number) 0 obj\n\(body)\nendobj\n"
      }
      let xrefOffset = text.utf8.count
      text += "xref\n0 4\n0000000000 65535 f \n"
      for offset in offsets {
        text += String(format: "%010d 00000 n \n", offset)
      }
      text += "trailer\n<< /Size 4 /Root 1 0 R >>\n"
      text += "startxref\n\(xrefOffset)\n%%EOF\n"
      return Data(text.utf8)
    }

    /// Nothing stored means stamp is off.
    @Test
    internal func unsetLoadsOff() throws {
      let defaults = try Self.freshDefaults()
      #expect(!StampStore.isEnabled(in: defaults))
    }

    /// Setting and reading back the stamp preference.
    @Test(arguments: [true, false])
    internal func storedSwitchLoadsBack(enabled: Bool) throws {
      let defaults = try Self.freshDefaults()
      StampStore.setEnabled(enabled, in: defaults)
      #if FEATURE_PDF_STAMP
        #expect(StampStore.isEnabled(in: defaults) == enabled)
      #else
        #expect(!StampStore.isEnabled(in: defaults))
      #endif
    }

    /// Reset clears the preference back to default.
    @Test
    internal func resetClearsPreference() throws {
      let defaults = try Self.freshDefaults()
      StampStore.setEnabled(true, in: defaults)
      StampStore.reset(in: defaults)
      #expect(!StampStore.isEnabled(in: defaults))
    }

    /// Enabling the stamp resolves the shared red advice stamp placed on the PDF.
    @Test
    internal func enabledPreferenceProducesAdviceStampMark() throws {
      let defaults = try Self.freshDefaults()
      let pdf = Self.blankPdf()
      #expect(DocumentSigner.resolveStampMark(for: pdf, defaults: defaults) == nil)
      StampStore.setEnabled(true, in: defaults)
      #if FEATURE_PDF_STAMP
        let mark = try #require(DocumentSigner.resolveStampMark(for: pdf, defaults: defaults))
        #expect(mark.operators.contains("0.7765 0.1569 0.1569 RG"))
        #expect(mark.acrossPage != nil)
        #expect(mark.upPage != nil)
      #else
        #expect(DocumentSigner.resolveStampMark(for: pdf, defaults: defaults) == nil)
      #endif
    }
  }

#endif
