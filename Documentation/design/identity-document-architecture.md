<!-- Copyright 2026 Petri Koistinen -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Identity Document & Reader Architecture (As-Is vs. To-Be)

This design note captures the target domain model for RefineID across Apple (`refineid/apple`) and Rust (`refineid/core` / `refineid/unix`), using classic UML composition over inheritance, strict encapsulation (Law of Demeter), type-enforced credential custody between local and remote RAPP readers, and algebraic enums.

Read [How documents and readers work together](document-sources.md) for the reasoning behind ownership, source selection and credential custody.

See the [target architecture UML diagrams](#target-architecture-uml-diagrams) for document readers, local smart-card adapters, browser authentication, credential custody, and document signing and verification.

---

## 1. As-Is Architecture (Today)

Today, a single physical document (citizen ID card, organizational card, EstEID 2018/2025, or Finnish passport) is fragmented across **seven parallel singletons**. Every view re-correlates them manually by `slotName`, `tokenID`, or raw `ATR` bytes.

```mermaid
classDiagram
    direction TB

    class CardPresence {
        <<singleton>>
        +isCardPresent: Bool
        +isReaderCardPresent: Bool
        +isReaderCardReady: Bool
        +occupiedReaderSlotNames: String[]
        +contactlessSlotNames: Set~String~
        +isContactlessCardPresent: Bool
        +isTravelDocumentPresent: Bool
    }

    class LoginIdentityModel {
        <<singleton>>
        +ownedTokenIDs: Set~String~
        +isReady: Bool
        +generation: Int
        +publishedCardSlots: PublishedCardSlot[]
    }

    class CardSelection {
        <<singleton>>
        +cards: SelectableCard[]
        +chosenCard: SelectableCard?
        +selectedCard: SelectableCard?
        +activationTarget: ActivationTarget
        +local: LocalCardRecovery?
        +target: ReaderTarget
    }

    class SelectableCard {
        <<struct>>
        +tokenID: String
        +slotName: String
        +holderLine: String
        +printedSerial: String?
    }

    class PublishedCardSlot {
        <<struct>>
        +tokenID: String
        +slotName: String
        +printedSerial: String?
    }

    class CardAskWatch {
        <<singleton>>
        +ask: CardDriverAsk?
    }

    class ActivationWatch {
        <<singleton>>
        +awaitsActivation: Bool
        +isReading: Bool
        +warnsUnavailableCard: Bool
    }

    class CredentialRetryHealth {
        <<singleton>>
        +level: Level?
        +recovery: Recovery?
        +isEstonianCard: Bool
        +pin2RequiresChangeBeforeSigning: Bool
    }

    class TravelDocumentModel {
        <<singleton>>
        +slots: TravelDocumentSlot[]
        +selectedSlotName: String?
        -statesBySlot: Map~String, SlotState~
    }

    class TravelDocumentSlot {
        <<struct>>
        +slotName: String
        +title: String
        +isContactless: Bool
        +supportsCanTravelDocument: Bool
    }

    class StatusView {
        <<view>>
    }
    class PinCodesWindow {
        <<view>>
    }
    class TravelDocumentView {
        <<view>>
    }

    CardSelection "1" *-- "0..*" SelectableCard
    SelectableCard "1" *-- "1" PublishedCardSlot
    LoginIdentityModel ..> PublishedCardSlot : publishes
    TravelDocumentModel "1" *-- "0..*" TravelDocumentSlot

    StatusView ..> CardPresence : observes
    StatusView ..> LoginIdentityModel : observes
    StatusView ..> CardSelection : observes
    StatusView ..> CardAskWatch : observes
    StatusView ..> ActivationWatch : observes
    StatusView ..> CredentialRetryHealth : observes

    PinCodesWindow ..> CardPresence : observes
    PinCodesWindow ..> CardSelection : re-parses tokenID
    PinCodesWindow ..> ActivationWatch : observes

    TravelDocumentView ..> CardPresence : observes
    TravelDocumentView ..> LoginIdentityModel : observes
    TravelDocumentView ..> CardSelection : maps slotName
    TravelDocumentView ..> TravelDocumentModel : observes
```

On Apple, `CardPresence` derives occupied slots, readiness, and contactless classification from one set of `ReaderSlotObservation` values on each refresh. The contactless and passport slot sets are published together. Passport presence is derived from the passport slot set. The reader attachment is updated before card departure is reported. Travel Document tabs and reader diagnostics use observations captured by the local `SmartCardAdapter`.

### Problems with the fragmented model

1. **Duplicate card projections**: `SelectableCard` and `TravelDocumentSlot` both describe the same physical card in a slot with different field subsets.
2. **Global booleans vs. per-card state**: `isContactlessCardPresent`, `isTravelDocumentPresent`, `CardAskWatch.ask`, and `CredentialRetryHealth` are global rather than scoped to a specific reader/document, causing multi-card collisions (for example placing a 3rd card on NFC while 2 contact cards are already ready).
3. **String-key re-joining in views**: `LoginIdentityModel` supplies published token-to-slot associations and provides slot names and printed serials. `StatusView` still compares those slots with `contactlessSlotNames`, and `TravelDocumentModel` combines them with the printed serials on `SelectableCard` to build `printedSerialBySlot`.

---

## 2. Target architecture and document sources

[Open the architecture overview](diagrams/full-architecture-uml.svg)

- **One catalog**. Views and browser bridges ask `DocumentRegistry` for eligible documents and sources. The registry owns distinct `IdentityDocument` values. Each document identifies one or more local or remote sources. Store typed reader IDs in the value so the registry can resolve live readers without embedding hardware or network sessions.
- **Credential custody enforced by the type system (RAPP v26.11.8)**:
  - **`LocalDocumentReader`** (wired USB readers and iPhone CoreNFC) accepts local credentials and an explicit `SignatureAlgorithm` (`authenticate(card, algorithm, digest, pin1)`, `sign(card, cert, algorithm, digest, pin2)`, `changePin / unblockPin(card, ...)`, `readTravelDocument(card, can)`), and owns a private `SmartCardAdapter`. The adapter enumerates zero or more `SmartCardAdapterSlot` values. Each slot opens at most one active `CardChannel` for its current insertion through CryptoTokenKit, PC/SC, or CoreNFC. Closing the session, removing the card or replacing it invalidates that channel. The channel carries card commands within that session. Carrying `SignatureAlgorithm` explicitly preserves the distinction between PKCS#1 v1.5, RSA-PSS, and ECDSA (`RappEngine/Operation/SignatureAlgorithm.swift`, RAPP §9).
  - **`RemoteDocumentReader`** (paired RAPP phone) **accepts zero PIN, PUK, or CAN parameters**: it exposes only credential-free remote requests carrying the explicit algorithm and RAPP authorization context (`requestAuthentication(card, displayContext, algorithm, digest)` for authentication and `requestSignature(card, cert, algorithm, items: [(DocumentToSign, Data)])` pairing each document with its digest for single or ordered batch document signing per `CardOperation.swift`), and the custodian phone displays that context, collects credentials, and runs its own `LocalDocumentReader` and `SmartCardAdapter`.
- **Two distinct contactless PACE unseal credential classes (`DocumentCapabilities.unsealCredential`)**:
  - **Personal Card CAN (citizen cards, EstEID & passports)**: unseal with the non-secret 6-digit printed CAN (`PACE(CAN)`), which may be cached in the device-only shared App-Group Keychain (`fi.refineid.credentials`, keyed by `ChipSerial` after PACE succeeds) and wiped on refusal.
  - **Organizational PACE — no CAN (FINEID S1 v4.0 §2.1, FINEID S4-2 v4.0 §4.3 & §6)**: organizational cards have **no CAN**; contactless PACE authenticates directly with `PIN 1` (`0x03`, `SE#02`), `PIN 2` (`0x04`, `SE#07`), or `PUK` (`0x12`, `SE#03`). These secret credentials are **never** stored in Keychain, **never** probed with stored Personal Card CANs (which would spend PIN retries), and inherit strict PIN 1 / PIN 2 / PUK custody. Before PACE runs, public identity comes from `OrganizationPrimeStore` (keyed by SHA-256 of the ATR's historical bytes with whole-ATR fallback so contact primes match on NFC, followed by a `ChipSerial` check after PACE).
- **Dual-interface & multi-card RAPP native**: both `LocalDocumentReader` (e.g. ACS ACR1581 holding a contact card and an NFC card/passport simultaneously) and `RemoteDocumentReader` expose `0..*` `IdentityDocument` instances.
- **Multiple sources**. Combine reports only when verified document identity matches. A holder name alone cannot establish that two cards are the same. Keep uncertain reports separate. Remove only the departing source and drop the entry when its last source expires or is withdrawn.
- **Local precedence**. Any local card suspends remote use and withdraws phone offers across the catalog, including offers for other identities. An empty attached reader does not. Compute readiness from the selected eligible source. Never combine flags from different readers or fall back to the phone when a local operation is unavailable. After the last local card leaves, resume discovery when enabled and wait for a fresh phone offer. End an in-flight operation if its source disappears.
- **Workflow selection**: Each window or browser request keeps its own chosen `DocumentID`. If the entry disappears, the workflow clears that choice or ends the operation. A replacement in the same slot cannot inherit it.
- **Document sources and scan lifetimes**:
  - **Continuous local reader (desktop PC/SC contact/NFC, iOS USB-C)**: `LocalDocumentReader` tracks the slot and insertion for each document ID. It matches driver requests to that insertion, rejects stale results, and reports withdrawal to the registry so it removes that source immediately on removal. The workflow clears its associated volatile travel data. The adapter reports hardware state independently of document recognition.
  - **Ephemeral iPhone CoreNFC tap (`TravelDocumentView`)**: `NearFieldCardSession` closes as soon as the scan returns (`TravelDocumentReader.swift`), so the completed volatile `TravelDocument` result is retained in view memory for inspection until the view disappears or the app leaves `.active`, without keeping an active `IdentityDocument` in `DocumentRegistry`.
  - **Remote RAPP reader (`RemoteDocumentReader`)**: tracks the remote identity offer lifetime required by `Documentation/design/rapp.md` (`INV-CARD-DEPART-2` and `INV-CARD-DEPART-4`): after **either** an authenticated absence report **or** RAPP session disconnect (`RemoteIdentityOffer.loseConfirmation(at:)`), the reader keeps reporting the offer during grace for up to **120 seconds** (preserving the original deadline across repeated absence reports), and withdraws **immediately** on `service_withdrawn`, a different certificate fingerprint, pairing revocation, or grace expiry.
  - **Remote travel scan**. The registry offers this operation when both peers support it. Before a tap, the registry may offer an eligible scanner without creating a fictitious document. The paired phone obtains consent, collects the CAN and performs NFC locally. The workflow retains only approved results in memory until dismissal or loss of app activity. RAPP offer grace never extends scan retention.

### What can the holder do now?

`DocumentCapabilities` describes what the document supports. `DocumentLifecycle` explains setup steps such as activation. `DocumentReadiness` tells consumers which operations are available now. A readable certificate or a completed setup alone cannot establish readiness.

| Readiness flag | Local decision |
|---|---|
| `canAuthenticate` | Activated, eligible authentication certificate and usable PIN 1 |
| `canSign` | Activated, eligible signing certificate and usable PIN 2 |
| `canActivate` | Activation is needed and the card profile permits the required steps |

CardCore applies the [retry policy](pin-and-credentials.md#retry-floors-and-puk-handling). A last remaining or unreadable attempt makes an operation requiring that verification unavailable. A blocked PIN cannot authorize its operation. Recovery follows its own rules. The reader refreshes readiness after state changes and rechecks the card before spending an attempt.

`PinCodesWindow` asks the registry for an eligible local source, then obtains detailed `PinStatus` and performs PIN management through that `LocalDocumentReader`. Retry counts stay out of the registry and RAPP. The paired phone enforces its own checks. Retaining an existing remote offer during grace does not authorize an operation.

```mermaid
classDiagram
    direction TB

    class DocumentRegistry {
        <<observable catalog>>
        +documents: IdentityDocument[]
        +documentsForPinManagement() IdentityDocument[]
        +localReader(for: DocumentID) LocalDocumentReader?
        +remoteReader(for: DocumentID) RemoteDocumentReader?
        +syncFromSystemEvents()
    }

    class LocalDocumentReader {
        <<local gateway>>
        +hasMuteCard: Bool
        -adapter: SmartCardAdapter
        -insertions: Map~DocumentID, InsertionID~
        -pendingAsks: ScopedDriverAsk[]
        +authenticate(card, algorithm, digest, pin1)
        +sign(card, cert, algorithm, digest, pin2)
        +pinStatus(card) PinStatus
        +changePin(card)
        +unblockPin(card)
        +readTravelDocument(card, can)
        -resolveSlot(for: DocumentID) SmartCardAdapterSlot
    }

    class RemoteDocumentReader {
        <<remote RAPP gateway>>
        +connectionState: RappLinkState
        -offers: Map~DocumentID, RemoteIdentityOffer~
        +requestAuthentication(card, displayContext, algorithm, digest)
        +requestSignature(card, cert, algorithm, items: DocumentDigest[])
        +requestTravelRead()
    }

    class SmartCardAdapterSlot {
        <<private entity>>
        -id: String
        -kind: SmartCardAdapterSlotKind?
        -state: SmartCardAdapterSlotState
        +openChannel() CardChannel
    }

    class SmartCardAdapter {
        <<local hardware adapter>>
        +slots: SmartCardAdapterSlot[]
    }

    class PairedPhone {
        <<separate device>>
        -reader: LocalDocumentReader
        +authorizeLocally()
    }

    class SmartCardAdapterSlotKind {
        <<enum>>
        contact
        nfc
    }

    class SmartCardAdapterSlotState {
        <<enum / ADT>>
        empty
        probing
        mute
        occupied(insertionID)
    }

    class CardChannel {
        <<interface>>
        +transmit(apdu: CommandAPDU) ResponseAPDU
        +resetCard()
        +close()
    }

    class IdentityDocument {
        <<aggregate root>>
        +id: DocumentID
        +kind: DocumentKind
        +printedNumber: PrintedSerial?
        +holderLine: String?
        +localSources: LocalReaderID[]
        +remoteSources: RemoteReaderID[]
        +capabilities: DocumentCapabilities
        +lifecycle: DocumentLifecycle
        +certificates: DocumentCertificates?
        +readiness: DocumentReadiness
        +displayTitle: String
    }

    class DocumentKind {
        <<enum>>
        finnishCitizenV31
        finnishCitizenV40
        finnishOrganizationV50
        estonianId2018
        estonianId2025
        finnishPassport
        unrecognized
    }

    class DocumentCapabilities {
        <<value object>>
        +canAuthenticate: Bool
        +canSignDocuments: Bool
        +canManagePins: Bool
        +supportsCanTravelDocument: Bool
        +unsealCredential: UnsealCredentialKind
    }

    class DocumentLifecycle {
        <<enum / ADT>>
        awaitingCan(refused: Bool)
        awaitingCardSlot
        awaitingActivation
        ready
    }

    class DocumentCertificates {
        <<value object>>
        +auth: CertBundle?
        +signing: CertBundle[]
    }

    class CertBundle {
        <<value object>>
        +leafDER: Data
        +issuerDER: Data?
        +keyProfile: KeyProfile
    }

    class DocumentReadiness {
        <<value object>>
        +canAuthenticate: Bool
        +canSign: Bool
        +canActivate: Bool
    }

    class PinStatus {
        <<value object>>
        +pin1Remaining: UInt8?
        +pin2Remaining: UInt8?
        +pukRemaining: UInt8?
        +pin2RequiresChange: Bool
        +severity: HealthLevel
    }

    class TravelDocument {
        <<volatile eMRTD>>
        +mrz: TravelDocumentMrz
        +portraitJpeg: Data?
        +signatureJpeg: Data?
        +additionalPersonal: DG11?
        +additionalDocument: DG12?
    }

    class StatusView {
        <<view>>
    }
    class PinCodesWindow {
        <<view>>
    }
    class TravelDocumentView {
        <<view>>
    }

    StatusView --> DocumentRegistry : observes
    TravelDocumentView --> DocumentRegistry : 1 tab per doc
    PinCodesWindow --> DocumentRegistry : eligible local sources

    DocumentRegistry "1" *-- "0..*" IdentityDocument : owns
    IdentityDocument "0..*" --> "0..*" LocalDocumentReader : local sources by ID
    IdentityDocument "0..*" --> "0..*" RemoteDocumentReader : remote sources by ID
    note for IdentityDocument "At least one source across both collections"

    LocalDocumentReader "1" *-- "1" SmartCardAdapter : private adapter
    SmartCardAdapter "1" *-- "0..*" SmartCardAdapterSlot : slots
    SmartCardAdapterSlot "1" *-- "0..1" SmartCardAdapterSlotKind
    SmartCardAdapterSlot "1" *-- "1" SmartCardAdapterSlotState
    SmartCardAdapterSlot "1" --> "0..1" CardChannel : active session
    RemoteDocumentReader ..> PairedPhone : credential-free RAPP

    IdentityDocument "1" *-- "1" DocumentKind
    IdentityDocument "1" *-- "1" DocumentCapabilities
    IdentityDocument "1" *-- "1" DocumentLifecycle
    IdentityDocument "1" *-- "0..1" DocumentCertificates
    DocumentCertificates "1" *-- "0..*" CertBundle : auth + signing certs
    IdentityDocument "1" *-- "1" DocumentReadiness
    LocalDocumentReader ..> PinStatus : local management only
    TravelDocumentView *-- "0..*" TravelDocument : one volatile result per tab
```

### View simplification summary

| View | Today (As-Is) | With `DocumentRegistry` + `IdentityDocument` (To-Be) |
| --- | --- | --- |
| **Main Window (`StatusView`)** | Combines `CardSelection` + `CardPresence` + `LoginIdentityModel` + `CardAskWatch` + `ActivationWatch` | Observes `registry.documents`; renders N-card stack and inline CAN rows without touching slot plumbing |
| **PIN Codes (`PinCodesWindow`)** | Reads the selected card's printed serial; observes `CardPresence` + `CardSelection` + `ActivationWatch` | Requests local sources from the registry, calls the selected local reader for PIN operations and dismisses on loss of that source |
| **Travel Document (`TravelDocumentView`)** | Maintains parallel `TravelDocumentSlot` + `statesBySlot` + scrapes `CardSelection` | Uses eligible sources from the registry. A local scan takes the CAN locally. A remote scan asks for consent and CAN on the phone |

---

## 3. Certificates (Per-Cert Key Profiles), Passports, and Browser Login Bridges

`IdentityDocument.certificates` is optional (`0..1`), and **each `CertBundle` carries its own `keyProfile`** (`rsa2048 | rsa3072 | ecdsaP256 | ecdsaP384`, derived from the certificate's public key, matching `CardKeyProfile.swift`) with `signing: [CertBundle]` supporting multiple signing certificates on one card:

| Document | `certificates.auth` | `certificates.signing` | Travel scan data (eMRTD) | Browser & App Exposure |
| --- | --- | --- | --- | --- |
| **FINEID Citizen (v3.1 / v4.0)** | RSA-2048 / RSA-3072 | RSA QES + optional 2nd ECDSA P-256 QES | Present (DG1/2/7) | mTLS + Web eID + Signing + PINs + eMRTD |
| **FINEID Org (v5.0)** | RSA-3072 | RSA QES (`E.SIGN`) | Absent | mTLS + Web eID + Signing + PINs |
| **EstEID 2018 (v1 / v2)** | ECDSA P-384 | ECDSA P-384 | Absent | Web eID + Signing + PINs |
| **EstEID 2025** | ECDSA P-384 | ECDSA P-384 | Absent | Web eID + Signing + PINs |
| **Finnish Passport** | **Absent (`nil`)** | **Empty** | Present (DG1/2/7/14) | **eMRTD only** — invisible to browsers & signing |
| **Unactivated FINEID** | May be readable for setup | Withheld | Independent of certificate publication | Setup only. No browser, token or RAPP certificate offer |
| **Sealed NFC** | Behind secure messaging | Behind secure messaging | Depends on the document | Opening the channel still requires a [publication check](document-sources.md#certificate-publication) |

The browser bridges discover documents through `DocumentRegistry` and resolve the reader for the chosen document. They execute operations through `LocalDocumentReader` or submit credential-free requests through `RemoteDocumentReader`.

1. **Path A — TLS Client Auth (mTLS) via OS Token Bridge**:
   - Apple (`RefineIDTokenExtension` / CryptoTokenKit, plus `PersistentTokenExtension` for RAPP) and Unix (`librefineid_pkcs11.so` / PKCS#11) publish `doc.certificates.auth` into Keychain / NSS only when `doc.readiness.canAuthenticate` is true and the authentication certificate is available.
   - For a **local** card, the bridge prompts for PIN 1 and calls `LocalDocumentReader.authenticate(card, algorithm, tlsDigest, pin1)`.
   - For a **remote RAPP** phone, `PersistentTokenExtension` keeps the published auth identity alive while the reader retains a confirmed or grace-period offer (120s grace started on absence report or session disconnect per `INV-CARD-DEPART-2`, preserving the original deadline across repeated absence reports; immediate withdrawal on `service_withdrawn`, fingerprint change, or revocation per `INV-CARD-DEPART-4`) and submits a **credential-free** `RemoteDocumentReader.requestAuthentication(card, displayContext, algorithm, tlsDigest)`. Because CryptoTokenKit does not supply the website origin, `PersistentTokenDriver` / `RappHeldSessionHandoff` materialize a fixed platform requesting-surface label (`"macOS CryptoTokenKit"` / `"iOS CryptoTokenKit"`, RAPP §11 item 1) — never claiming a website origin. The Mac never prompts for or touches PIN 1; the custodian phone collects PIN 1 locally.
   - Documents with `certificates == nil` (passports) are never published.
2. **Path B — Web eID Browser Extension**:
   - Website JS (`web-eid.js`) -> Safari Web eID Extension / Chrome & Firefox Native Host -> `DocumentRegistry`.
   - Checks `canAuthenticate` or `canSign` for the requested operation, requires a matching certificate and carries the requested `SignatureAlgorithm` compatible with the chosen `CertBundle.keyProfile`.
   - **Fresh-PIN custody rule (`WebEidCardRunner` / `WebEidTokenSignPolicy`)**: Web eID operations **never** reuse a PIN 1 cached for CryptoTokenKit mTLS; every local Web eID ceremony collects a fresh PIN bound to its single-use lease. For **remote RAPP** Web eID authentication, the custodian phone's `RappPhoneProxyDispatcher` currently reuses held PIN 1 on plain `browserAuthenticate`, so remote Web eID requires an explicit fresh-PIN authorization signal (bypassing `takeHeldPin1`) before enabling remote Web eID in PR 4.
   - **Distinct authorization contexts (RAPP v26.11.8 `CardOperation.context`)**:
     - **Authentication (`browserAuthenticate`)**: supplies the browser-validated website `origin` to `RemoteDocumentReader.requestAuthentication(card, displayContext, algorithm, digest)` (or prompts locally via `LocalDocumentReader`).
     - **Web signing (`signDocument` / `batchSignDocuments`)**: supplies the document label(s) and digest(s) `[(DocumentToSign, Data)]` to `RemoteDocumentReader.requestSignature(...)` (RAPP signing carries document context rather than website origin; for raw-hash Web eID signing without a filename, the host constructs a labeled `DocumentToSign` descriptor from the validated request).

---

## 4. Clean Split of Hardware State vs. Document State

The adapter reports hardware presence. The document describes protocol readiness. The remote reader tracks each offer independently of the link and retains its original grace deadline on repeated loss of confirmation.

```mermaid
stateDiagram-v2
    state "SmartCardAdapterSlot.state (local hardware)" as slot {
        [*] --> empty
        empty --> probing : card inserted / placed on NFC
        probing --> mute : SCARD_STATE_MUTE / empty ATR
        probing --> occupied : valid ATR received
        mute --> empty : card removed
        occupied --> empty : card removed
    }

    state "IdentityDocument.lifecycle (protocol)" as doc {
        [*] --> ready : contact mint OK / stored CAN OK / remote confirmed
        [*] --> awaitingCan : SELECT 6982 or sealed cert read requiring CAN-PACE (FINEID citizen, EstEID 2018/2025, passport)
        [*] --> awaitingCardSlot : 6985 / unprimed org card on NFC
        [*] --> awaitingActivation : factory PINs detected
        awaitingCan --> ready : passport read or token minted
        awaitingCan --> awaitingActivation : unsealed card has factory PINs (Token+Unseal)
        awaitingActivation --> ready : activation completed
    }

    state "RemoteDocumentReader (per offer)" as offer {
        [*] --> confirmed : authenticated offer
        confirmed --> grace : absence or disconnect (120s)
        grace --> grace : repeated loss preserves deadline
        grace --> confirmed : same fingerprint confirmed before expiry
        grace --> [*] : grace expires / service_withdrawn / different fingerprint / revocation
        confirmed --> [*] : service_withdrawn / different fingerprint / revocation (INV-CARD-DEPART-4)
    }
```

---

## 5. Multi-Card Sequence (3rd Card Placed on NFC Alongside 2 Ready Contact Cards)

```mermaid
sequenceDiagram
    participant HW as PC/SC + CTK
    participant Reg as DocumentRegistry
    participant Rdr as LocalDocumentReader (Dual Reader)
    participant Adapter as SmartCardAdapter
    participant UI as StatusView / TravelDocView

    Note over Reg: Already tracks Doc1 (Org 600000001, ready)<br/>and Doc2 (EstEID TEST00002, ready)

    HW->>Adapter: Card placed on NFC
    Adapter-->>Rdr: Slot probing
    Adapter-->>Rdr: Slot occupied (insertionID, FINEID v4.0 ATR)
    HW-->>Rdr: TokenExtension reports ScopedDriverAsk(slot, insertionID, .cardAccessNumber)
    Rdr->>Rdr: Verify request matches current insertion
    Rdr-->>Reg: Report Doc3 awaitingCan
    Reg->>Reg: Add Doc3 to catalog
    Reg-->>UI: documents updated (Doc1 ready, Doc2 ready, Doc3 awaitingCan)

    Note over UI: StatusView keeps Doc1 & Doc2 intact,<br/>shows inline CAN row for Doc3 only.<br/>TravelDocView adds 3rd tab automatically.

    UI->>Reg: Resolve eligible local source for Doc3
    Reg-->>UI: Local reader for this insertion
    UI->>Rdr: submitCan(for: Doc3, digits)
    HW-->>Rdr: Token minted (refineid-card-500000003) & scoped ask cleared
    Rdr->>Rdr: Verify insertion and mark Doc3 ready
    Rdr-->>Reg: Update Doc3 with printed number 500000003
    Reg-->>UI: Doc3 joins vertical ready stack; tab header updates to "500000003"
    HW->>Adapter: Card removed
    Adapter-->>Rdr: Slot empty
    Rdr->>Rdr: Invalidate access for this insertion
    Rdr-->>Reg: Report departure of Doc3
    Reg->>Reg: Remove local source and retain other local cards
    Reg-->>UI: Catalog contains Doc1 and Doc2
    UI->>UI: Clear selection only if Doc3 was selected
```

---

## 6. Swift (`apple`) ↔ Rust (`core` / `unix`) Parity Mapping

Keeping the domain model grounded in **composition + interfaces + rich enums** maps 1-to-1 across both implementations (`Documentation/architecture/two-implementations.md`):

| UML Concept | Swift (`apple` / `CardCore`) | Rust (`core` / `unix`) |
| --- | --- | --- |
| `<<local gateway>>` `LocalDocumentReader` | `@Observable` / actor owning a private `SmartCardAdapter` | Reader owning a private PC/SC adapter |
| `<<remote RAPP gateway>>` `RemoteDocumentReader` | `@Observable` / actor with credential-free RAPP requests | `pub struct RemoteDocumentReader` (no PIN/PUK/CAN parameters) |
| `<<private entity>>` `SmartCardAdapterSlot` | Private slot state owned by `SmartCardAdapter` | Private slot state owned by the PC/SC adapter |
| `<<aggregate root>>` `IdentityDocument` | `public struct IdentityDocument: Sendable, Equatable` | `pub struct IdentityDocument` |
| `<<value object>>` `DocumentCapabilities`, `DocumentCertificates`, `CertBundle`, `DocumentReadiness` | `public struct ...: Sendable, Equatable` | `pub struct ...` (with refinement types like `PrintedSerial`, `CardAccessNumber`) |
| `<<volatile>>` `TravelDocument` | `public struct TravelDocumentData: Sendable` (RAM only, cleared on exit) | `pub struct TravelDocument` (RAM only, zeroized on drop) |
| `<<enum / ADT>>` `DocumentLifecycle`, `SmartCardAdapterSlotState` | `enum` with associated values | `enum` with variant payloads |
| `<<local hardware adapter>>` `SmartCardAdapter` | Target boundary for opening a session through CryptoTokenKit or CoreNFC | Target boundary for opening a PC/SC session |
| `<<interface>>` `CardChannel / CardTransport` | `public protocol CardChannel` | `pub trait CardTransport` |

---

## 7. Incremental Refactor Plan

1. **Core value types**. [CardCore models one effective source per document](document-sources.md#what-cardcore-implements). The local reader projects `PinStatus` into `DocumentReadiness`. The registry receives no counters. Compare the Apple model on hardware before [mirroring it in Rust](https://github.com/refineid/core/issues/88).
2. **PR 2 (Slot-scoped driver events, local readers and registry)**:
   - First replace global `CardDriverAsk` with slot- and insertion-scoped `ScopedDriverAsk(slotName, insertionIdentity, ask)` reporting and clearing in `RefineIDTokenExtension` / `CardCredentialStore`, so multiple unminted contactless cards never collide.
   - Then introduce `DocumentRegistry`, `LocalDocumentReader`, and the private `SmartCardAdapter` and its `SmartCardAdapterSlot` values in `Sources/App` and migrate `CardChoiceList`, `PinCodesWindow`, and `TravelDocumentView` onto them (deleting `SelectableCard` and `TravelDocumentSlot` in the same change).
3. **PR 3 (Per-document PIN status & activation)**: Scope `CredentialRetryHealth` and `ActivationWatch` to each insertion. Publish the resulting readiness on the document. Keep detailed PIN status local.
4. **PR 4 (Unify RAPP & Browser bridges)**: Expose paired RAPP phones as `RemoteDocumentReader` instances (with zero requester-side credentials), distinguish fresh-PIN remote Web eID requests from held-PIN 1 mTLS requests on the custodian, and route Web eID / token publication checks through `DocumentRegistry` and per-certificate `CertBundle.keyProfile`.
5. **Remote travel reads**. RAPP v26.11.8 does not include this operation. Follow [refineid/core#89](https://github.com/refineid/core/issues/89) for the protocol and conformance work before enabling this operation.

---

## Target Architecture UML Diagrams

Select a diagram to open the full-size SVG.

### Domain and hardware

[![DocumentRegistry owns IdentityDocument, readers provide access and SmartCardAdapterSlot opens CardChannel](diagrams/full-architecture-uml.svg)](diagrams/full-architecture-uml.svg)

[Graphviz source](diagrams/full-architecture-uml.dot)

### Browser authentication

[![Browser authentication through mTLS, Web eID, and compile-gated DVV SCS, with certificate profiles and passport capabilities](diagrams/browser-auth-uml.svg)](diagrams/browser-auth-uml.svg)

[Graphviz source](diagrams/browser-auth-uml.dot)

### Credential custody

[![Credential custody, local caches, and wipe policies for local readers and remote RAPP operations](diagrams/credential-custody-uml.svg)](diagrams/credential-custody-uml.svg)

[Graphviz source](diagrams/credential-custody-uml.dot)

### Signing and verification

[![Qualified PAdES and ASiC-E signing and card-independent document verification](diagrams/signing-verification-uml.svg)](diagrams/signing-verification-uml.svg)

[Graphviz source](diagrams/signing-verification-uml.dot)
