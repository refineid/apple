<!-- Copyright 2026 Petri Koistinen -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Identity Document & Reader Architecture (As-Is vs. To-Be)

This design note captures the target domain model for RefineID across Apple (`refineid/apple`) and Rust (`refineid/core` / `refineid/unix`), using classic UML composition over inheritance, strict encapsulation (Law of Demeter), and algebraic enums.

Two renderable Graphviz diagrams accompany this document:

- Full end-to-end architecture: [diagrams/full-architecture-uml.dot](diagrams/full-architecture-uml.dot)
- Certificates, passports (no certificates), and browser login flows: [diagrams/browser-auth-uml.dot](diagrams/browser-auth-uml.dot)

---

## 1. As-Is Architecture (Today)

Today, a single physical document (citizen ID card, organizational card, EstEID 2025, or Finnish passport) is fragmented across **seven parallel singletons**. Every view re-correlates them manually by `slotName`, `tokenID`, or raw `ATR` bytes.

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
        +slotName(ofTokenID) String?
    }

    class CardSelection {
        <<singleton>>
        +cards: SelectableCard[]
        +chosen: String?
        +activationSlots: String[]
        +local: LocalCardRecovery?
        +target: ReaderTarget
    }

    class SelectableCard {
        <<struct>>
        +tokenID: String
        +slotName: String
        +holderLine: String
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
        +statesBySlot: Map~String, SlotState~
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

### Problems with the fragmented model

1. **Duplicate card projections**: `SelectableCard` and `TravelDocumentSlot` both describe the same physical card in a slot with different field subsets.
2. **Global booleans vs. per-card state**: `isContactlessCardPresent`, `isTravelDocumentPresent`, `CardAskWatch.ask`, and `CredentialRetryHealth` are global rather than scoped to a specific reader/document, causing multi-card collisions (for example placing a 3rd card on NFC while 2 contact cards are already ready).
3. **String-key re-joining in views**: `PinCodesWindow` parses `tokenID` strings back into a printed serial; `StatusView` subtracts `ownedTokenIDs` slots from `contactlessSlotNames`; `TravelDocumentModel` scrapes `CardSelection` + `LoginIdentityModel` to build `printedSerialBySlot`.

---

## 2. To-Be Architecture (`DocumentReader` Facade + Private `ReaderSlot` + `IdentityDocument`)

Applying classic OOP (**encapsulation / Law of Demeter + composition over inheritance + interface-based polymorphism**):

- **Views and browser bridges only depend on 3 public domain concepts**: `DocumentRegistry`, `DocumentReader`, and `IdentityDocument`.
- **`DocumentRegistry`** is the single reactive catalog of attached `DocumentReader`s (physical USB readers, iPhone CoreNFC, and paired RAPP phones).
- **`DocumentReader`** is the **gateway/facade** for all card operations (`authenticate`, `sign`, `changePin`, `unblockPin`, `readTravelDocument`). It exposes `documents: [IdentityDocument]` (`0..*`) — supporting dual-interface readers (e.g. ACS ACR1581 holding a contact card and an NFC card/passport simultaneously) and multi-card RAPP endpoints natively.
- **`ReaderSlot`** (`1..*`) and **`CardChannel / CardTransport`** are **encapsulated (`private`/`internal`) inside `DocumentReader`**, hiding PC/SC slot names, T=0/T=1 fallback, card resets, and dual-reader contact/antenna deduplication from every view and browser bridge.
- **`IdentityDocument`** exists only while a responsive card or passport is present, owning pure document/protocol facts (`DocumentKind`, `DocumentCapabilities`, `DocumentLifecycle`, optional `DocumentCertificates`, optional `PinStatus`, and volatile RAM-only `TravelDocument`).

```mermaid
classDiagram
    direction TB

    class DocumentRegistry {
        <<observable catalog>>
        +readers: DocumentReader[]
        +documents: IdentityDocument[]
        +selectedDocumentID: DocumentID?
        +selectedDocument: IdentityDocument?
        +select(documentID: DocumentID)
        +reader(hosting: DocumentID) DocumentReader?
        +syncFromSystemEvents()
    }

    class DocumentReader {
        <<gateway / facade>>
        +id: String
        +displayName: String
        +isRemote: Bool
        +documents: IdentityDocument[]
        +hasMuteCard: Bool
        -slots: ReaderSlot[]
        +contains(documentID: DocumentID) Bool
        +authenticate(with: DocumentID, hash, pin1)
        +sign(with: DocumentID, hash, pin2)
        +changePin(for: DocumentID)
        +unblockPin(for: DocumentID)
        +readTravelDocument(for: DocumentID, can)
        -resolveSlot(for: DocumentID) ReaderSlot
    }

    class ReaderSlot {
        <<private entity>>
        -id: String
        -kind: ReaderSlotKind?
        -state: ReaderSlotState
        -openChannel() CardChannel
        -reset()
    }

    class ReaderSlotKind {
        <<enum>>
        contact
        nfc
        rapp
    }

    class ReaderSlotState {
        <<enum / ADT>>
        empty
        connecting
        probing
        mute
        occupied(IdentityDocument)
    }

    class CardChannel {
        <<interface>>
        +transmit(apdu: CommandAPDU) ResponseAPDU
        +resetCard()
    }

    class IdentityDocument {
        <<aggregate root>>
        +id: DocumentID
        +kind: DocumentKind
        +printedNumber: PrintedSerial?
        +holderLine: String?
        +tokenID: String?
        +capabilities: DocumentCapabilities
        +lifecycle: DocumentLifecycle
        +certificates: DocumentCertificates?
        +pinStatus: PinStatus?
        +travelDocument: TravelDocument?
        +displayTitle: String
        +clearVolatileData()
    }

    class DocumentKind {
        <<enum>>
        finnishCitizenV31
        finnishCitizenV40
        finnishOrganizationV50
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
        +sign: CertBundle?
        +keyProfile: KeyProfile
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
    PinCodesWindow --> DocumentReader : PIN/PUK ops via facade

    DocumentRegistry "1" *-- "0..*" DocumentReader : tracks attached
    DocumentReader "1" *-- "1..*" ReaderSlot : private slots
    DocumentReader "1" o-- "0..*" IdentityDocument : exposes documents
    ReaderSlot "1" *-- "0..1" ReaderSlotKind
    ReaderSlot "1" *-- "1" ReaderSlotState
    ReaderSlot ..> CardChannel : opens
    ReaderSlot "1" *-- "0..1" IdentityDocument : hosts

    IdentityDocument "1" *-- "1" DocumentKind
    IdentityDocument "1" *-- "1" DocumentCapabilities
    IdentityDocument "1" *-- "1" DocumentLifecycle
    IdentityDocument "1" *-- "0..1" DocumentCertificates
    IdentityDocument "1" *-- "0..1" PinStatus
    IdentityDocument "1" *-- "0..1" TravelDocument
```

### View simplification summary

| View | Today (As-Is) | With `DocumentReader` + `IdentityDocument` (To-Be) |
| --- | --- | --- |
| **Main Window (`StatusView`)** | Combines `CardSelection` + `CardPresence` + `LoginIdentityModel` + `CardAskWatch` + `ActivationWatch` | Observes `registry.readers` and `registry.documents`; renders N-card stack and inline CAN rows without touching slot plumbing |
| **PIN Codes (`PinCodesWindow`)** | Parses `tokenID` string to recover serial; observes `CardPresence` + `CardSelection` + `ActivationWatch` | Talks strictly to `DocumentReader` facade (`changePin`, `unblockPin`) for the chosen `IdentityDocument`; title is `doc.printedNumber`; dismisses when `!reader.contains(doc)` |
| **Travel Document (`TravelDocumentView`)** | Maintains parallel `TravelDocumentSlot` + `statesBySlot` + scrapes `CardSelection` | One tab per `IdentityDocument` with header `doc.displayTitle`; calls `reader.readTravelDocument(for: doc)`; `doc.capabilities.supportsCanTravelDocument` guards org cards automatically |

---

## 3. Certificates, Passports (No Certificates), and Browser Login Bridges

`IdentityDocument.certificates` is optional (`0..1`):

| Document | `certificates.auth` | `certificates.sign` | `travelDocument` (eMRTD) | Browser & App Exposure |
| --- | --- | --- | --- | --- |
| **FINEID Citizen (v3.1 / v4.0)** | Present (RSA) | Present (RSA QES) | Present (DG1/2/7) | mTLS + Web eID + Signing + PINs + eMRTD |
| **FINEID Org (v5.0)** | Present (RSA) | Present (RSA, E.SIGN) | Absent | mTLS + Web eID + Signing + PINs |
| **EstEID 2025** | Present (ECDSA P-384) | Present (ECDSA P-384) | Absent | Web eID + Signing + PINs |
| **Finnish Passport** | **Absent (`nil`)** | **Absent (`nil`)** | Present (DG1/2/7/14) | **eMRTD only** — invisible to browsers & signing |
| **Unactivated / Sealed NFC** | Not yet readable | Not yet readable | Pending CAN | Held back until `lifecycle == .ready` |

Browsers never talk to `ReaderSlot` or `CardChannel` directly; they use two authentication bridges backed by `DocumentReader`:

1. **Path A — TLS Client Auth (mTLS) via OS Token Bridge**:
   - Apple (`RefineIDTokenExtension` / CryptoTokenKit, plus `PersistentTokenExtension` for RAPP) and Unix (`librefineid_pkcs11.so` / PKCS#11) publish `doc.certificates.auth` into Keychain / NSS when `lifecycle == .ready`.
   - When Safari, Chrome, or Firefox connects to an mTLS site (e.g. `dvv.fineid.fi`, Suomi.fi), the bridge asks `DocumentReader.authenticate(with:hash:pin1:)` to sign the TLS `CertificateVerify` hash on the chip.
   - Documents with `certificates == nil` (passports) are never published.
2. **Path B — Web eID Browser Extension**:
   - Website JS (`web-eid.js`) -> Safari Web eID Extension / Chrome & Firefox Native Host -> `DocumentRegistry` / `DocumentReader`.
   - Lists only ready documents carrying `certificates.auth` (for authentication) or `certificates.sign` (for web signing), and delegates cryptographic signing to `DocumentReader`.

---

## 4. Clean Split of Hardware State vs. Document State

Hardware slot states live inside private `ReaderSlot.state`, while protocol states live inside `IdentityDocument.lifecycle`:

```mermaid
stateDiagram-v2
    state "ReaderSlot.state (hardware)" as slot {
        [*] --> empty
        empty --> connecting : paired phone waking (rapp)
        empty --> probing : card inserted / placed on NFC
        connecting --> empty : phone idle without card
        probing --> mute : SCARD_STATE_MUTE / empty ATR
        probing --> occupied : valid ATR received
        mute --> empty : card removed
        occupied --> empty : card removed (volatile data wiped)
    }

    state "IdentityDocument.lifecycle (protocol, while occupied)" as doc {
        [*] --> ready : contact mint OK / stored CAN OK
        [*] --> awaitingCan : 6982 / CAN required (citizen or passport)
        [*] --> awaitingCardSlot : 6985 / unprimed org card on NFC
        [*] --> awaitingActivation : factory PINs detected
        awaitingCan --> ready : passport read or token minted
        awaitingActivation --> ready : activation completed
    }
```

---

## 5. Multi-Card Sequence (3rd Card Placed on NFC Alongside 2 Ready Contact Cards)

```mermaid
sequenceDiagram
    participant HW as PC/SC + CTK
    participant Reg as DocumentRegistry
    participant Rdr as DocumentReader (Dual Reader)
    participant Slot as ReaderSlot (private NFC)
    participant UI as StatusView / TravelDocView

    Note over Reg: Already tracks Doc1 (Org 600000001, ready)<br/>and Doc2 (EstEID TEST00002, ready)

    HW->>Rdr: NFC slot arrived (ATR = FINEID v4.0)
    Rdr->>Slot: state = .probing
    HW-->>Rdr: TokenExtension reports cardAsk(.cardAccessNumber)
    Rdr->>Slot: state = .occupied(Doc3[lifecycle = .awaitingCan])
    Reg-->>UI: documents updated (Doc1 ready, Doc2 ready, Doc3 awaitingCan)

    Note over UI: StatusView keeps Doc1 & Doc2 intact,<br/>shows inline CAN row for Doc3 only.<br/>TravelDocView adds 3rd tab automatically.

    UI->>Rdr: submitCan(for: Doc3, digits)
    HW-->>Rdr: Token minted (refineid-card-500000003)
    Rdr->>Slot: Doc3.printedNumber = "500000003", lifecycle = .ready
    Reg-->>UI: Doc3 joins vertical ready stack; tab header updates to "500000003"
```

---

## 6. Swift (`apple`) ↔ Rust (`core` / `unix`) Parity Mapping

Keeping the domain model grounded in **composition + interfaces + rich enums** maps 1-to-1 across both implementations (`Documentation/architecture/two-implementations.md`):

| UML Concept | Swift (`apple` / `CardCore`) | Rust (`core` / `unix`) |
| --- | --- | --- |
| `<<gateway / facade>>` `DocumentReader` | `@Observable` / actor facade owning private `[ReaderSlot]` | `pub struct DocumentReader<T: CardTransport>` owning private `Vec<ReaderSlot>` |
| `<<private entity>>` `ReaderSlot` | `private` / `internal struct ReaderSlot` | Private `struct ReaderSlot` inside reader module |
| `<<aggregate root>>` `IdentityDocument` | `public struct IdentityDocument: Sendable, Equatable` | `pub struct IdentityDocument` |
| `<<value object>>` `DocumentCapabilities`, `DocumentCertificates`, `PinStatus` | `public struct ...: Sendable, Equatable` | `pub struct ...` (with refinement types like `PrintedSerial`, `CardAccessNumber`) |
| `<<volatile>>` `TravelDocument` | `public struct TravelDocumentData: Sendable` (RAM only, zeroized on clear) | `pub struct TravelDocument` (RAM only, zeroized on drop) |
| `<<enum / ADT>>` `DocumentLifecycle`, `ReaderSlotState` | `enum` with associated values | `enum` with variant payloads |
| `<<interface>>` `CardChannel / CardTransport` | `public protocol CardChannel` | `pub trait CardTransport` |

---

## 7. Incremental Refactor Plan

1. **PR 1 (Core value types)**: Introduce `DocumentKind`, `DocumentCapabilities`, `DocumentCertificates`, `PinStatus`, and `IdentityDocument` as pure, zero-I/O value types in `CardCore` (and mirror in `refineid/core`).
2. **PR 2 (`DocumentReader` & `DocumentRegistry`)**: Introduce `DocumentRegistry`, `DocumentReader`, and private `ReaderSlot` in `Sources/App` fed by existing `CardPresence`, `LoginIdentityModel`, and `CardAskWatch` events; migrate `CardChoiceList`, `PinCodesWindow`, and `TravelDocumentView` onto them (retiring `SelectableCard` and `TravelDocumentSlot`).
3. **PR 3 (Per-document PIN status & activation)**: Move `CredentialRetryHealth` and `ActivationWatch` state inside each `IdentityDocument` entry so retry counters and activation belong to the specific card instead of global singletons.
4. **PR 4 (Unify RAPP & Browser bridges)**: Present paired RAPP phones as remote `DocumentReader` instances and route Web eID / token publication checks through `DocumentRegistry` / `DocumentCapabilities`.
