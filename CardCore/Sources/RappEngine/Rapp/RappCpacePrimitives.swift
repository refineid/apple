// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// Append one length-value pair (draft-irtf-cfrg-cpace-21 Appendix A.1.1).
private func appendLengthValue(_ bytes: Data, to output: inout Data) {
  // LEB128 reserves the high bit for continuation and sends low groups first.
  let payloadBits = UInt8.bitWidth - 1
  let continuation: UInt8 = 1 << payloadBits
  let payloadMask = continuation - 1
  var remaining = bytes.count
  repeat {
    let payload = UInt8(truncatingIfNeeded: remaining) & payloadMask
    remaining >>= payloadBits
    output.append(remaining == 0 ? payload : payload | continuation)
  } while remaining != 0
  output.append(bytes)
}

/// Length-value concatenation (draft-irtf-cfrg-cpace-21 Appendix A.1.3).
internal func cpaceLvCat(_ slices: [Data]) -> Data {
  var output = Data()
  for slice in slices {
    appendLengthValue(slice, to: &output)
  }
  return output
}

/// Fill the first SHA-512 block as specified in draft-irtf-cfrg-cpace-21 Appendix A.2.
internal func cpaceGeneratorString(
  dsi: Data, prs: Data, channelInfo: Data, sid: Data
) -> Data {
  var output = cpaceLvCat([dsi, prs])
  // Appendix A.2 reserves one octet for the padding length.
  let paddingCount = max(0, SHA512.blockByteCount - 1 - output.count)
  appendLengthValue(Data(repeating: 0, count: paddingCount), to: &output)
  appendLengthValue(channelInfo, to: &output)
  appendLengthValue(sid, to: &output)
  return output
}

/// Initiator-responder transcript encoding (draft-irtf-cfrg-cpace-21 Appendix A.3.4).
internal func cpaceTranscriptIR(
  partyAPublic: Data,
  additionalDataA: Data,
  partyBPublic: Data,
  additionalDataB: Data
) -> Data {
  cpaceLvCat([partyAPublic, additionalDataA, partyBPublic, additionalDataB])
}

/// Computes the CPace generator point g (draft-irtf-cfrg-cpace-21 Section 8.3).
///
/// An identity generator aborts the offer (RAPP v26.12.29 §6.1.1); there is
/// no fallback point.
internal func cpaceCalculateGenerator(
  prs: Data, channelInfo: Data, sid: Data
) throws -> RistrettoPoint {
  let genStr = cpaceGeneratorString(
    dsi: RappCpaceConstants.dsi,
    prs: prs,
    channelInfo: channelInfo,
    sid: sid
  )
  let hash = Data(SHA512.hash(data: genStr))
  guard let point = RistrettoPoint.fromUniformBytes(hash) else {
    throw RappCpaceError.invalidPoint
  }
  guard point != RistrettoPoint.identity else { throw RappCpaceError.identityGenerator }
  return point
}

/// Computes the 64-byte intermediate session key (ISK) (draft-irtf-cfrg-cpace-21 Section 7.2).
internal func cpaceCalculateIsk(
  sid: Data,
  sharedPoint: Data,
  transcriptIR: Data
) -> Data {
  var iskInput = cpaceLvCat([RappCpaceConstants.iskDsi, sid, sharedPoint])
  iskInput.append(transcriptIR)
  return Data(SHA512.hash(data: iskInput))
}

/// Computes the 64-byte intermediate session key (ISK) with empty additional data.
internal func cpaceCalculateIsk(
  sid: Data,
  sharedPoint: Data,
  partyAPublic: Data,
  partyBPublic: Data
) -> Data {
  let transcript = cpaceTranscriptIR(
    partyAPublic: partyAPublic,
    additionalDataA: Data(),
    partyBPublic: partyBPublic,
    additionalDataB: Data()
  )
  return cpaceCalculateIsk(
    sid: sid,
    sharedPoint: sharedPoint,
    transcriptIR: transcript
  )
}
