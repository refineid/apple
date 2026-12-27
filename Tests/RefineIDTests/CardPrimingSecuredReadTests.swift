// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import Foundation
  import Testing

  @testable import CardCore
  @testable import RefineIDTestHost

  extension SharedCertificateCacheTests {
    /// The card reads of a first setup, counted on a card that answers
    /// from its files.
    @Suite(.serialized)
    internal struct CardPrimingSecuredReadTests {
      /// A synthetic current-card serial: letters, nine printed characters.
      private static let chipSerial = "XA1234567"

      /// TokenInfo version.
      private static let tokenInfoVersion = 0

      /// A card carrying every certificate setup could read.
      private static func card(
        _ chain: CardAuthorityChainFixtures.Chain, signing: Bool = true
      ) -> FileSystemCardChannel {
        var files: [(FileIdentifier, Data)] = [
          (.authCertificate, chain.leaf),
          (.issuingCertificate, chain.issuing),
          (.rootCertificate, chain.root),
          (
            .tokenInfo,
            DerEncoder.sequence([
              DerEncoder.integer(Self.tokenInfoVersion),
              DerEncoder.octetString(Data(Self.chipSerial.utf8)),
            ])
          ),
        ]
        if signing {
          files.append((.signatureCertificate, chain.leaf))
          files.append((.secondSignatureCertificate, chain.leaf))
        }
        return FileSystemCardChannel(files: files, readChunkLength: .secureMessaged)
      }

      /// Runs the secured reads and records the files read before the store.
      private static func prime(
        _ card: FileSystemCardChannel
      ) throws -> (payload: CardPriming.Payload, readBeforeStore: [UInt16]) {
        var readBeforeStore: [UInt16] = []
        let payload = try CardPriming.readSecuredPayload(
          operations: CardOperations(channel: card),
          sheet: NearFieldSheet(.setup) { _ in
            // The sheet's text is not under test.
          },
          store: { _ in readBeforeStore = card.filesRead })
        return (payload, readBeforeStore)
      }

      @Test
      internal func webSetupDefersBothSigningFiles() throws {
        ChainMaterialCache.shared.reset()
        defer { ChainMaterialCache.shared.reset() }
        let card = Self.card(try CardAuthorityChainFixtures.make())

        let (payload, _) = try Self.prime(card)

        #expect(payload.identity.signingCheck == .onDemand)
        #expect(!card.filesRead.contains(FileIdentifier.signatureCertificate.value))
        #expect(!card.filesRead.contains(FileIdentifier.secondSignatureCertificate.value))
      }

      @Test
      internal func missingSigningCertificateStillStoresAuthentication() throws {
        ChainMaterialCache.shared.reset()
        defer { ChainMaterialCache.shared.reset() }
        let chain = try CardAuthorityChainFixtures.make()
        let (payload, _) = try Self.prime(Self.card(chain, signing: false))
        #expect(payload.identity.certificate == chain.leaf)
        #expect(payload.identity.signingCheck == .onDemand)
      }

      @Test
      internal func setupLeavesTheRootForSigning() throws {
        ChainMaterialCache.shared.reset()
        defer { ChainMaterialCache.shared.reset() }
        let chain = try CardAuthorityChainFixtures.make()
        let card = Self.card(chain)

        let (payload, readBeforeStore) = try Self.prime(card)

        #expect(payload.identity.certificate == chain.leaf)
        #expect(payload.identity.issuer == chain.issuing)
        #expect(
          readBeforeStore == [
            FileIdentifier.authCertificate.value,
            FileIdentifier.tokenInfo.value,
            FileIdentifier.issuingCertificate.value,
          ])
        #expect(card.filesRead == readBeforeStore)
        #expect(ChainMaterialCache.shared.rootCertificate == nil)
        #expect(payload.credentialReport != nil)

        let signingCard = Self.card(chain)
        let operations = CardOperations(channel: signingCard)
        CardMaintenance.cacheCardAuthorities(for: chain.leaf, operations: operations)
        #expect(signingCard.filesRead == [FileIdentifier.rootCertificate.value])
        #expect(signingCard.fileBytesRead == chain.root.count)
        let protectedChunk = 223
        let chunks = (chain.root.count + protectedChunk - 1) / protectedChunk
        let selectMainAndRoot = 2
        #expect(signingCard.commandCount == selectMainAndRoot + chunks)
        #expect(ChainMaterialCache.shared.rootCertificate == chain.root)

        let afterFirstRead = signingCard.commandCount
        CardMaintenance.cacheCardAuthorities(for: chain.leaf, operations: operations)
        #expect(signingCard.commandCount == afterFirstRead)
      }

      @Test
      internal func cachedAuthoritiesLeaveOnlyTheCardsOwnFilesToRead() throws {
        ChainMaterialCache.shared.reset()
        defer { ChainMaterialCache.shared.reset() }
        let chain = try CardAuthorityChainFixtures.make()
        let cold = Self.card(chain)
        _ = try Self.prime(cold)
        let card = Self.card(chain)

        _ = try Self.prime(card)

        #expect(cold.fileBytesRead - card.fileBytesRead == chain.issuing.count)
        #expect(cold.commandCount > card.commandCount)
        #expect(
          card.filesRead == [
            FileIdentifier.authCertificate.value,
            FileIdentifier.tokenInfo.value,
          ])
      }

      @Test
      internal func discoveryReadsOnlyForTheSelectedCard() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let other = Self.card(chain)
        let mismatch = try CardOperations(channel: other).discoverSigningCertificate(
          authentication: chain.issuing, numbering: .citizen)
        #expect(mismatch == .differentCard)
        #expect(other.filesRead == [FileIdentifier.authCertificate.value])

        let duplicate = Self.card(chain)
        let refused = try CardOperations(channel: duplicate).discoverSigningCertificate(
          authentication: chain.leaf, numbering: .citizen)
        #expect(refused == .restricted)
        let correct = FileSystemCardChannel(files: [
          (.authCertificate, chain.leaf), (.signatureCertificate, chain.issuing),
        ])
        let result = try CardOperations(channel: correct).discoverSigningCertificate(
          authentication: chain.leaf, numbering: .citizen)
        #expect(result == .certificate(chain.issuing))
        #expect(
          correct.filesRead == [
            FileIdentifier.authCertificate.value, FileIdentifier.signatureCertificate.value,
          ])
        let missing = Self.card(chain, signing: false)
        let unavailable = try CardOperations(channel: missing).discoverSigningCertificate(
          authentication: chain.leaf, numbering: .citizen)
        #expect(unavailable == .restricted)
      }

      @Test
      internal func eachDocumentReadsTheLiveQualifiedCertificate() throws {
        let chain = try CardAuthorityChainFixtures.make()
        let card = Self.card(chain)
        let operations = CardOperations(channel: card)
        let first = CardMaintenance.qualifiedCertificate(operations: operations)
        let second = CardMaintenance.qualifiedCertificate(operations: operations)
        #expect(first == chain.leaf)
        #expect(second == chain.leaf)
        #expect(
          card.filesRead == [
            FileIdentifier.signatureCertificate.value, FileIdentifier.signatureCertificate.value,
          ])
      }
    }
  }

#endif
