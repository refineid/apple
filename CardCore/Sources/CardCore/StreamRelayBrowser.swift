// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import Foundation

#if canImport(Network)
  import Network

  /// Finds a card holder publishing the stream transport, browsing with the
  /// plain name service.
  public final class StreamRelayBrowser: @unchecked Sendable {
    private let onFound: @Sendable (NWEndpoint) -> Void
    private let name: String?
    private let recordMatches: (@Sendable ([String: String]) -> Bool)?
    /// Whether every matching service is reported, or only the first.
    private let reportsEach: Bool
    private let queue = DispatchQueue(label: "fi.refineid.stream-browser")
    private var browser: NWBrowser?
    private var reported: [NWEndpoint] = []

    /// Reports a published requester to one owner.
    ///
    /// A network carries more than one of these, so a caller that knows
    /// which it wants says so; a caller that does not takes the first.
    @preconcurrency
    public init(
      matching name: String? = nil,
      onFound: @escaping @Sendable (NWEndpoint) -> Void
    ) {
      self.name = name
      self.recordMatches = nil
      self.reportsEach = false
      self.onFound = onFound
    }

    /// Reports the first service matching the TXT filter, or every match
    /// once when gathering candidates for a pairing search.
    @preconcurrency
    public init(
      matchingRecord recordMatches: @escaping @Sendable ([String: String]) -> Bool,
      reportsEach: Bool = false,
      onFound: @escaping @Sendable (NWEndpoint) -> Void
    ) {
      self.name = nil
      self.recordMatches = recordMatches
      self.reportsEach = reportsEach
      self.onFound = onFound
    }

    /// Starts browsing.
    public func start() {
      let parameters = NWParameters.tcp
      parameters.includePeerToPeer = true
      let descriptor: NWBrowser.Descriptor =
        recordMatches == nil
        ? .bonjour(type: StreamRelayListener.serviceType, domain: nil)
        : .bonjourWithTXTRecord(type: StreamRelayListener.serviceType, domain: nil)
      let made = NWBrowser(for: descriptor, using: parameters)
      made.browseResultsChangedHandler = { [weak self] results, _ in
        guard let self else { return }
        let wanted = results.filter(matches).map(\.endpoint)
        queue.async { [weak self] in
          self?.report(wanted)
        }
      }
      browser = made
      made.start(queue: queue)
    }

    /// Reports the services not reported yet: each one, or only the first.
    private func report(_ endpoints: [NWEndpoint]) {
      for endpoint in endpoints where !reported.contains(endpoint) {
        guard reportsEach || reported.isEmpty else { return }
        reported.append(endpoint)
        onFound(endpoint)
      }
    }

    private func matches(_ result: NWBrowser.Result) -> Bool {
      if let name {
        guard case .service(let serviceName, _, _, _) = result.endpoint else { return false }
        return serviceName == name
      }
      guard let recordMatches else { return true }
      guard case .bonjour(let record) = result.metadata,
        let decoded = StreamRendezvousName.Record(record.data)
      else { return false }
      return recordMatches(decoded.attributes)
    }

    /// Stops browsing.
    public func cancel() {
      queue.async {
        self.browser?.cancel()
        self.browser = nil
      }
    }
  }
#endif
