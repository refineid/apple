// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_REMOTE_CARD

  import RappRequester
  import SwiftUI

  /// A confirmed phone identity can open a scan for its own certificate.
  internal struct PairedPhoneLine: View {
    /// What the line says.
    internal let lead: IdentityLine.PairedLead

    /// The holder's name from the certificate the phone confirmed, once
    /// read.
    internal let holder: String?

    internal var body: some View {
      if lead == .holder, let holder, let scanner = RemoteTravelScanner(.identity(holder: holder)) {
        RemoteTravelLink(scanner: scanner) {
          HStack {
            lineText
            DisclosureChevron()
          }
        }
      } else {
        lineText.textSelection(.enabled)
      }
    }

    private var lineText: some View {
      Text(Self.line(lead: lead, holder: holder))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The words of the line: the holder's name in the primary color,
    /// everything else in the secondary one.
    ///
    /// The holder's line ends with "(via phone)"; until the holder's name
    /// is read the line is empty.
    nonisolated internal static func line(
      lead: IdentityLine.PairedLead, holder: String?
    ) -> AttributedString {
      switch lead {
      case .holder:
        guard let holder, !holder.isEmpty else { return AttributedString() }
        var line = AttributedString(holder)
        line.append(Self.secondary(" " + String(localized: "(via phone)")))
        return line

      case .phoneReader:
        return Self.secondary(PhoneCardRequestLine.instruction(for: .insertIntoPhoneReader))
      }
    }

    nonisolated private static func secondary(_ words: String) -> AttributedString {
      var styled = AttributedString(words)
      styled[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = .secondary
      return styled
    }
  }

#endif
