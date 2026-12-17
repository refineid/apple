// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

/// Which side of a pairing an endpoint is.
public enum RappEndpointRole: Sendable {
  case proxy
  case requester
}
