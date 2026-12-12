// Copyright 2026 Petri Koistinen. Licensed under the Apache License, Version 2.0.

import Foundation
import Security

/// Accesses card-cached issuing CA certificates for leaf certificates.
///
/// Looks up intermediate or root CA certificates from `ChainMaterialCache`
/// as chain-building material only; never as trust anchors.
public enum IssuerCertificate {
  /// Returns the matching intermediate in DER form from the chain material cache.
  public static func der(matching leafDER: Data) -> Data? {
    ChainMaterialCache.shared.der(matching: leafDER)
  }
}
