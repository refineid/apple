# Remote Access (RAPP) on Apple platforms

Apple-platform architecture for the Remote Authorization Proxy Protocol
(RAPP). This document owns the Swift implementation, platform transports,
CryptoTokenKit topology, keychain custody, and UI/runtime invariants on
iPhone, iPad, and macOS. Wire formats, cryptography, and protocol rules
live in the vendored specs—do not duplicate them here:

- Wire & lifecycle spec: [rapp-v26.12.29.md](../protocol/rapp-v26.12.29.md)
- Transport & discovery hierarchy: [rapp-transport-and-discovery-hierarchy.md](../protocol/rapp-transport-and-discovery-hierarchy.md)
- Formal state machine: [rapp-state-machine.md](../protocol/rapp-state-machine.md) and `Documentation/protocol/rapp-state-machine-v26.12.29.yaml`

## Protocol authority and conformance gate

`CardCore/Sources/RappEngine` is the pure-Swift reference engine (Foundation
and CryptoKit only, no Rust FFI or generated artifacts). Tests hold it
directly to the vendored protocol documents and all seven conformance vector
files under `Documentation/rapp-conformance/`:

- `rapp-v26.12.29.json` (CPace KC2, Noise XXpsk3/KK, pairing offers, busy responses and malformed envelopes)
- `rapp-operation-v26.12.29.json` (pairing, session, liveness, card status, operations, batch signing, progress, results and errors)
- `rapp-routing-v26.12.29.json` (session routing preambles, discovery hints and rejection of withdrawal hints during discovery)
- `rapp-withdrawal-v26.12.29.json` (service withdrawal)
- `rapp-ble-sar-v26.12.29.json` (BLE GATT 6-byte SAR framing)
- `rapp-travel-v26.12.29.json` (field selection, consent, transfer and validation of travel details)
- `rapp-lifecycle-v26.12.29.json` (requester/custodian lifecycle transitions against `rapp-state-machine-v26.12.29.yaml`)

Workflow for any protocol change: update the spec and YAML state model in
`refineid/core`, regenerate the vectors, re-vendor the full set here, and
make `RappEngine` pass every bidirectional state-table and byte-for-byte
encoding test (`StateConformanceTests`, `RappConformanceCorpusTests`,
`OperationBodyTests`, `BleSarTests`, `LifecycleTests`).

## Swift module layout

| Layer | Location | Responsibility |
|---|---|---|
| Protocol engine | `CardCore/Sources/RappEngine/` (`API/`, `Ble/`, `Engine/`, `Flow/`, `Noise/`, `Operation/`, `Rapp/`, `Runtime/`, `State/`, `Storage/`, `Wire/`) | Pure-Swift protocol state machines, Noise/CPace, deterministic CBOR, BLE SAR, pair-record encoding. Zero UI or OS-transport code. |
| Requester decisions | `CardCore/Sources/RappRequester/` | Platform-neutral requester UI state and forgetting logic (`IdentityLine`, `RemoteUseSwitch`, `RemoteUseForgetting`, `RequesterTransportPolicy`). **Must depend on `RappEngine` alone—never `CardCore`**—so Xcode keeps `CardCore_CardCore` (`TrustedListSigners`) resolvable in `CardCoreTests`. App bridges `CardCore` via `RemoteUseSetting` (`RemoteUseGateSetting`) and `PairingVault` (`VaultPairingVault`). |
| Platform transports & vault | `CardCore/Sources/CardCore/` | `RappDeviceVault*`, `RappPairCatalog`, `RappPairRevocation`, `RappPairingCoordinator*`, `RappPairingSearch*`, `RappConnectionCoordinator*`, `RappSessionDriver`, `RappOperationDriver*`, `RappHeldRequesterSession*`, `RappHeldSessionHandoff*`, `RappPersistentRequesterClient*`, `StreamRelay*`, `StreamSessionListener`, `RappBleGattPeripheral*`, `RappBleGattCentral*`, `RappBleGattLink`, `RappBleAppearanceWatcher`, `RappLocalName`. |
| Custodian (iPhone) | `Sources/App/` | `PhonePersistentTokenRelay*`, `RappPhoneProxyDispatcher*`, `RappAuthorizationInbox`, `RappCardExecutor*`, `RappNearFieldSessionHolder*`, `WarmNearField`, `RappReaderSessionHolder`, `CustodianUnlockGate`, `ProtectedDataLockState`, `PairingConnectionClaim`, `RappPairingModel*`, `RappPairingView*`. |
| Requester (iPad & Mac) | `Sources/App/` & `Sources/RappTokenExtension/` | `PersistentTokenRegistry*`, `RemoteIdentityOffer`, `RemoteUseSwitch+Shared`, `RemoteUseButton`, `RappTokenExtension/PersistentTokenDriver.swift`. |

## Platform and shipping topology

- **Build gate (`REFINEID_REMOTE_CARD` in `Config/Features.xcconfig`):**
  Enabled on macOS, iOS and iPadOS in every configuration.
- **Role split:**
  - **iPhone:** Custodian (serves attached USB/Lightning CCID reader or
    built-in NFC card; attached contact reader always takes priority over
    NFC).
  - **iPad:** Requester only (`dialsOverBluetooth == false` on iOS—stream
    only for both pairing and sessions; never shows a pairing code or serves
    a card).
  - **macOS** requests the paired phone over a stream or Bluetooth.
    The separate SCS setting only controls the loopback signing server.
- **CryptoTokenKit extension separation:**
  - `RefineIDTokenExtension.appex` (`fi.refineid.ReFineID.token`) drives
    local readers/NFC only and holds no RAPP network entitlement.
  - `RefineIDRappTokenExtension.appex` (`fi.refineid.ReFineID.rapp-token`,
    `PersistentTokenDriver`) owns persistent remote-token CTK operations.
    Both platforms embed it. Archive inspection checks the distinct
    driver class and the Mac pairing keychain group.

### Safari issuer matching

Safari can filter a paired identity out before asking the token to
sign if the server requests a root and Safari only sees the leaf.
The requester publishes the authentication leaf immediately. It can
append one verified intermediate to that same CryptoTokenKit
configuration. A replacement or withdrawal cancels the lookup. The
pair and exact leaf must still match when the lookup finishes.

A local cached issuer is a candidate. For DVV G5R and G5E test leaves,
two exact CA Issuers addresses can also select fixed HTTPS downloads
from DVV through `SigningNetwork`. No leaf, pairing data or credentials
go to the directory. An unavailable issuer leaves the original offer
intact. RefineID checks the issuer's CA constraints, dates, name and
signature relationship. The intermediate has no signing key on the
token and grants no trust. This requires no RAPP wire change.

## Security and credential boundaries

- **No credential transport:** PIN 1, PIN 2, PUK, and CAN never cross RAPP
  ([pin-and-credentials.md](pin-and-credentials.md)). The phone holds CAN
  and asks for PIN 1 / PIN 2 natively on its own screen. PIN 1 is held in
  volatile memory only. PIN 2 is asked for every
  signature or batch and never retained.
- **Supported remote operations:** Card status/reads (`inspect_card`,
  `read_identity`, `read_certificate`—no prompt), consented travel reads,
  browser authentication, Web eID authentication and qualified document
  signing. Card activation and PIN management are never exposed over RAPP.
- **PIN 1 on the paired phone.** An unlocked phone may reuse PIN 1 for
  both `browser_authenticate` and `web_eid_authenticate` across sites.
  The authenticated pairing, authentication certificate fingerprint and
  physical insertion or live NFC connection must all match. Each command
  checks activation and retry status. Reuse requires a full counter
  (five on FINEID, three on Estonian eID) or verification in this session.
  A saved identity can stay visible after removal. It cannot authorize
  reuse. Losing the card, reader or NFC session immediately revokes the
  hold and outstanding approvals, even if the same card returns.
  A refused PIN or uncertain presence also revokes the hold. A late
  success cannot restore it. Never retry a credential command.
- **Web eID on a paired iPad** uses `web_eid_authenticate` (§9.2).
  Both peers check the digest against the complete HTTPS origin and
  challenge hash on each request. When PIN 1 is needed, the phone shows
  the origin supplied by the paired computer. The phone matches the live
  authentication leaf or [the exact registered chip](nfc-reads.md#recognizing-a-returning-card-for-web-eid)
  before VERIFY. An NFC organization card that needs PIN-PACE before
  the leaf is readable cannot satisfy this check and is refused.
  Each request gets its own signature. Local Web eID still requires a
  fresh entry. Revoke a pairing if the requester is compromised.
  The Apple implementation requires matching wire versions on both peers.
- **Known protocol gap (`organization` cards):** RAPP v26.12.29 §9.1
  `read_identity` carries no `card_kind` field, so an Apple requester cannot
  distinguish a remote organization card from a personal card by metadata
  alone.
- **`read_identity` derivation on iPhone:** `RappPhoneProxyDispatcher+Card`
  and `RappOperationDriver.Identity` derive `card_holder_name`, `card_id`,
  `issuance_date`, and `expiration_date` (UTC `YYYY-MM-DD`) directly from
  the authentication certificate without reading a separate card file.

## Vault storage, revocation, and IPC

- **Saved pairings** carry the current RAPP stamp in `format_version`,
  `[26, 12, 29]` from `RappNoise.wireVersion`. A different or missing stamp
  invalidates the pairing before its keys are used. Pair devices again after
  a RAPP stamp change. Per RAPP v26.12.29 §4.6 item 2, revoking a pairing
  with no open session destroys the
  pair record and its static private key immediately—no tombstone or
  revocation backlog is kept. When a session is open, best-effort
  `pairing_revoked` closes it before destroying the record.
- **Shared data-protection keychain:** `RappDeviceVault` stores device and
  pair keys in the shared keychain access group `fi.refineid.ReFineID`
  (data-protection keychain on both platforms; `RappDeviceVault+Keychain.swift`
  handles macOS file-keychain single-item `loadAll` quirks, and
  `RappVaultFileKeychainSweep` cleans up legacy login-keychain vault entries
  on launch).
- **Minimal CTK token configuration:** The CTK persistent-token
  configuration holds only the 16-byte `pairID` and nothing else, because
  `ctkd` writes token configuration in plaintext to
  `~/Library/Preferences/com.apple.security.ctkd-db.plist` (included in Time
  Machine backups). The extension refuses any other payload and reads keys
  from the shared keychain vault only when dialing directly.
- **No `DistributedNotificationCenter`:** Any local process can forge a
  distributed notification, so SwiftLint forbids `DistributedNotificationCenter`
  repo-wide. Pairing ends only from an authenticated Noise session or
  in-process notice verified against the vault (`pairIsGone`, failing closed
  if the vault is locked/unreadable).

## Custodian runtime (iPhone)

### Multi-session listeners, pairing lock, and Bluetooth background serving

- **Concurrent sessions (`StreamSessionListener` + `RappBleGattPeripheral`):**
  The iPhone serves every routed connection as its own session across TCP
  (`_refineid-stream._tcp`, plain `NWParameters.tcp`, no AWDL listener) and
  BLE GATT (`fi.refineid.rapp.ble`). `StreamSessionListener` enforces a
  5-second first-frame timeout (`firstFrameTimeoutSeconds = 5`) and caps
  unframed awaiting connections at 8 (`maximumAwaitingFirstFrame = 8`).
  One FIFO `CustodianCardQueue` serializes card access across all sessions
  (reporting `queued` once while another session holds the card).
- **Single pairing ceremony (`PairingConnectionClaim`):** While showing a
  pairing code, the iPhone serves the offer on both TCP and the BLE
  Bootstrap Characteristic, admitting one ceremony at a time across both
  transports (concurrent stream receives `pairing-busy`; concurrent BLE
  CPace step 1 receives ATT Insufficient Resources).
- **CoreBluetooth peripheral teardown:** iOS CoreBluetooth cannot disconnect
  a central, so `RappBleGattPeripheral` answers writes on a closed or
  unrouted link with ATT `writeNotPermitted` until the central disconnects.
  No GATT response requests link-layer security or bonding.
- **Background lifecycle:** `UIBackgroundModes: bluetooth-peripheral` with a
  state-restoration identifier lets iOS wake or relaunch the app for BLE
  writes. Entering background tears down `StreamSessionListener` (closing
  idle stream sessions immediately and busy ones on completion) while BLE
  keeps serving; returning to foreground restores the stream listener.
  Neither transition sends `service_withdrawn`.
- **iPad requester:** When all scenes enter the background the app releases
  its idle session and blocks discovery redials. A bound document operation
  finishes first. The existing identity follows the usual departure grace.
  Safari's token extension opens its own session and checks the live card.
  Returning to the foreground resumes discovery without a new pairing.
- **Background NFC summons:** An NFC operation arriving while backgrounded
  posts a time-sensitive notification naming the computer, sends
  `waiting_for_card`, and waits up to 90 seconds for foreground arrival
  before ending with `card_error`. Attached reader cards need no screen.

### Card session holds: `WarmNearField` and `RappReaderSessionHolder`

- **Near field (`WarmNearField`):** Keeps the CTK NFC slot
  (`TKSmartCardSlotManager.createNFCSlot`), card session, and PACE channel
  open across a burst of operations (`idleLimitSeconds: nil`, 50-second
  session limit). Upkeep inspects the slot every second and sends one
  `SELECT` after 2 seconds idle. Ends on slot loss, unanswered command,
  50-second limit, backgrounding, stopping remote access, last session
  close, or before a PIN prompt (which the NFC sheet would cover). Platform
  limits measured on iPhone 15 Pro Max: 6–8 s idle / 11–22 s kept-alive
  field, followed by an 8–11 s `nfcd` code 47 cooldown.
- **Attached contact reader (`RappReaderSessionHolder`):** Pre-opens the
  reader card and selects the applet once a requester is connected, and
  holds the exclusive session for `CardSessionHold.readerIdleLimitSeconds`
  (10 seconds) after each answered operation. Preparation, remote
  operations, and the app's own local reader claims share one serialized
  chain so none interrupts another. Debug/Profile builds record per-phase
  millisecond timings via `OperationPhaseTrace`.
  Each operation captures the sole reader insertion, or a continuous
  interval with all external slots empty, before joining the card queue.
  A replacement, ambiguous inventory or loss of the original handle
  invalidates the selection through approval, retry and session reuse.
  A reader operation cannot fall back to NFC. A change during a reader
  command leaves completion ambiguous and ends the channel without a retry.
  Reader certificates and signing evidence belong to the same insertion.
  These checks are local to the phone and leave the wire format unchanged.

### PIN prompts and locked phone (`CustodianUnlockGate`)

- **PIN prompt:** One system alert titled `"Authentication"` or
  `"Signature"`, naming the computer by its `display_name` (for signatures,
  naming the document or batch file list in signing order), with `"Cancel"`
  and `"OK"`, plus a matching time-sensitive notification.
- **Locked phone (`ProtectedDataLockState` + `CustodianUnlockGate`):**
  Locked means `!UIApplication.shared.isProtectedDataAvailable` (a phone
  without a passcode never reads locked; iOS offers public apps no earlier
  signal between screen lock and protected-data unavailability).
  `CustodianUnlockGate` sits in the dispatcher before taking a held PIN 1
  and before every PIN prompt (including retries after card refusal):
  - Sends `waiting_for_unlock` to the requester (`"Unlock your phone, please."`)
    and posts a time-sensitive notification naming the computer and PIN role
    (never document names).
  - Keeps its queue turn until unlocked (continuing automatically with held
    PIN 1 or opening the PIN prompt) or until the operation deadline expires.
  - Commands already sent to the card and already-approved batches complete;
    session admission, `card.status`, and reads are not credential use.

### Private card departure signaling (`card.status`)

Per RAPP v26.12.29 §8.4 and hierarchy spec §4, card insertion/removal never
changes mDNS advertisements or BLE broadcast payloads:

- **Ephemeral discovery** uses a random `refineid-<8 hex>` Bonjour instance
  name per start. Pairing, session and withdrawal TXT records all require
  the exact same `YY.MM.DD` stamp from `RappNoise.wireVersion` (`v=26.12.29`).
  An incompatible pairing announcement can trigger the update hint only
  when no compatible phone was tried. Session `hints=` rotate every 15
  minutes and are keyed from static X25519 agreement. No device name,
  holder name, SATU, or card attribute is published.
- **In-band `card.status`:** `HolderCardServing` →
  `PhonePersistentTokenRelay.reportCardStatus` sends `card.status`
  on session establishment and whenever the card, reader, signing or
  either travel capability changes across all open sessions. While locked,
  `primedFingerprintWhileLocked` preserves the last primed NFC card's
  fingerprint.
- An available signing leaf can be selected on a confirmed session.
  An activated personal NFC registration with usable PIN 2 evidence can
  instead report `on_demand`. The requester may check that leaf only
  after a document has been chosen for signing. The phone matches the
  registered authentication leaf and profile, checks eligibility, and
  reads the qualified file without submitting a PIN. A cancelled read
  grants nothing. An unavailable or duplicate leaf withdraws signing.
  Selection belongs to the requesting session. It cannot authorize
  another pairing or survive a change of offer, card or session.
- A confirmed `pin2_change_required` shows the existing PIN 2 change
  instruction. Other restrictions hide signing quietly. The qualified
  leaf expires independently of the identity and never receives a grace
  period. The phone matches the selected leaf again before signing.
- **Requester handling:** `RappHeldRequesterSession` →
  `RappConnectionCoordinator.Event.cardStatus(RappCardStatus)` →
  `PersistentTokenRegistry` / `RemoteIdentityOffer` offers a confirmed
  identity across brief drops for **120 seconds** (`RemoteIdentityOffer`),
  withdrawing immediately on forget/revoke, `service_withdrawn`, or a
  different card fingerprint.
- **Invariants:**
  - **INV-CARD-DEPART-1:** Card arrival/departure changes no plaintext
    mDNS or BLE advertisement.
  - **INV-CARD-DEPART-2:** Authenticated `card.status` absent starts the
    120-second grace; a different card withdraws immediately.
  - **INV-CARD-DEPART-3:** Absence leaves `RappDeviceVault` and the session
    intact; re-arrival re-offers without re-pairing.
  - **INV-CARD-DEPART-4:** Only a session-confirmed fingerprint is offered,
    and never beyond 120 seconds without a present report.

### Paired travel selection

Under [RAPP §9.4](../protocol/rapp-v26.12.29.md#94-consented-travel-read-under-firefineidcard-status),
`RemoteTravelScanner` requires the card-status grant and an uninterrupted
offer on the current session. The iPad toolbar and Mac menu select
`travel`. A named identity selects `card_travel` with its exact
authentication fingerprint. `RappHeldRequesterSession` tracks their
lifetimes separately. Neither receives the identity grace period.

For an authenticated request with the card-status grant, an unlocked
foreground iPhone or iPad proceeds automatically when the selected
document is already accessible. A paired computer can obtain the
requested details and images without a separate confirmation.
`consent_shown` marks this decision once before card progress. If local
access is missing, the event marks the appearance of an empty CAN
field with the paired device and exact selection. The last digit starts
the read. Dismissal cancels it. Only the device reading the card handles
the CAN.

| Source | Access and continuity checks |
|---|---|
| Registered citizen card | Match the current authentication fingerprint, selected registration generation and route before using its saved CAN. On an attached reader also require the same eligible insertion and ATR. Check the live leaf on the travel channel. |
| Open standalone passport | Use only the requested fields verified together in the open NFC read. Send that read's final count once. Missing fields or a missing count require a tap and a match to the open EF.SOD. Dismissal ends the selection. |
| Continuous reader | After a stream confirms delivery of all text fields, the same pairing, connection, insertion and certificate binding can use local access for the corresponding image requests. Recheck EF.SOD before release. A queued Bluetooth write cannot establish continuity. |

The phone checks the live offer, pairing and selected source again
before approval, at execution and through final delivery. Standalone
scans never use a registered card's CAN. Lock, backgrounding,
withdrawal, cancellation or disconnection revokes outstanding use.
The active reader shows progress and supports cancellation. An NFC
tap uses the system sheet. A complete open-passport reply needs neither.

After checking DG1, `TravelTransfer` uses that read's EF.SOD inventory
to report signature availability with the full text details. Local and
paired views offer **Load signature** only if the inventory lists DG7.
This check requires no image probe or extra approval. The flag grants
no access to the image. An interrupted read leaves the action available
for a new request.
See [CC-128 and CC-129](https://github.com/refineid/core/blob/main/Documentation/security/stpa-rapp.md).

[CC-129](https://github.com/refineid/core/blob/main/Documentation/security/stpa-rapp.md)
prevents showing another document's picture beside the selected name.
The phone resolves [each source](document-sources.md#why-a-scan-result-belongs-to-the-workflow)
from the registry. A replacement ends the previous selection even if
the same fingerprint returns. On withdrawal the engine discards pending
images and requires the matching rejection within the original deadline.
Before the first progress event, further reports may cross the request.
If the offer returns before rejection, the requester closes the session
without resuming the read.

### Withdrawal, forgetting, and idle expiry on iPhone

- A computer withdrawing (`service_withdrawn`, e.g., local card inserted or
  quit) closes only that session and cancels its active prompt/summons; the
  pairing stays and no error is shown.
- `"Paired computers"` shows `display_name` only (no per-computer connection
  indicator; `"Connected"` reflects whether any session is open).
- Pairings with no established session for 30 days expire silently (checked
  at launch and hourly; an open session never expires).

## Requester runtime (iPad and macOS)

### Transport selection, discovery, and handoff

- **3-second pairing gather (`RappPairingSearch`):** After submitting a
  6-character Crockford Base32 code, macOS gathers network `mode=pairing`
  records and BLE peripherals for 3 seconds before dialing (stream first,
  then BLE, each `offer_id` once), so a fast refusal from another phone on
  LAN cannot terminate the search before a BLE-only phone appears. Busy
  phones (`pairing-busy`) are retried after their stated wait within the
  8-connection cap per typed code.
- **Held session and extension handoff (`RappHeldSessionHandoff`):**
  Every process on a Mac shares one BLE link to a phone. The Mac app holds
  the standing session (`RappHeldRequesterSession`) and exposes a
  peer-verified local Unix stream socket in the shared app-group container.
  `RappTokenExtension` hands CTK client-auth operations (explicit 16-byte
  `pairID`, authentication leaf fingerprint, key profile and fixed
  `"macOS CryptoTokenKit"` context) to the running app. These local fields
  do not change RAPP. A missing or busy listener, mismatched token or
  timeout ends the request. Only the Mac app dials the phone (CC-78).
  A retained offer may trigger reconnection (CC-64). The app checks the
  confirmed reader again when a queued operation takes its turn. A new
  local card or a withdrawn selection must prevent dispatch even when
  the session still reports the same leaf.
- **Backoff & presence hold:** Failed dials or dropped sessions back off
  exponentially from 2 s to 32 s (`CertificateFetchBackoff`), reset when a
  session connects or the phone reappears on Bonjour.
  `PersistentTokenRegistry+Presence.advertisementLossHoldSeconds` is **30 s**
  so mobile Wi-Fi power-saving mDNS jitter does not prematurely stop
  dialing (losing an ad only stops dialing; open sessions and the 120 s
  offer grace continue).
- **BLE central rules (macOS):** Dials the last-routed peripheral first,
  else the strongest peripheral that did not refuse within 30 s; drops links
  with ATT MTU < 512; applies no RSSI proximity gate.
- **Device naming (`RappLocalName`):** Peers are shown strictly by their
  wire `display_name` (blank names fail pairing; unnamed stored pairings
  are swept). iPhone/iPad send their model name until granted Apple's
  `com.apple.developer.device-information.user-assigned-device-name`
  entitlement (`RappLocalName.readsUserAssignedDeviceName`).

### macOS requester UI and lifecycle

The [Mac window](macos.md) offers the switch when a local card is absent.

- **Identity row switch (`RemoteUseSwitch` / `RemoteUseButton`):** Off
  runs zero discovery/BLE/network prompts and refuses handoffs; turning on
  requests Bluetooth and Local Network permissions and shows the pairing
  prompt when unpaired; turning off persists the intent first
  (`RemoteUseForgetting`), sends best-effort `pairing_revoked`, and destroys
  all pairings off the main thread with no confirmation dialog.
- **Quit (`QuitWithdrawal`):** Sends `service_withdrawn`, waits up to 1 s
  for stream write / BLE ack (or waits for in-flight forgetting), and keeps
  the pairing.
- **Launch:** Finishes any interrupted forgetting, expires 30-day idle
  pairings, then restores remote use if an active pairing remains (waiting
  up to 3 s for local reader enumeration). Turning remote use on registers a
  login item (window stays closed on login launch; closing the window keeps
  the app in the Dock to hold the BLE link).
- **Local card suspends remote use:** Inserting a card into a local Mac
  reader (`CardPresence` → `PersistentTokenRegistry` /
  `RequesterTransportPolicy`) immediately sends `service_withdrawn`,
  withdraws the remote CTK identity, stops browsing/scanning, drops any
  pairing search, and routes signing/PIN UI to the local card. Removing the
  local card restores remote use automatically.
- **Identity line precedence (`IdentityLine.derive`):** Local card always
  outranks remote. While remote use is on without a local card: (1) phone
  reports attached reader empty → `"Insert the card into the phone's card
  reader."`; (2) phone identity offered → `"<HOLDER NAME> (via phone)"`;
  (3) otherwise pairing prompt (never exposing redialing/phone state;
  `"<phone> forgot this computer."` after `pairing_revoked`; local-network
  denial shows immediately with `"Open Settings"`).

## Verification suites

- `StateConformanceTests` — bidirectional check against `rapp-state-machine-v26.12.29.yaml`.
- `RappConformanceCorpusTests`, `OperationBodyTests`, `BleSarTests`, `LifecycleTests` and `TravelCorpusTests` replay the seven JSON vector files.
- `RappIntegrationTests*` (including `+Revocation`), `RemoteIdentityOfferTests`, `CardStatusReportsTests`, `IdentityLineTests`, `RappShippingConfigurationTests`, `NetworkContractTests`.

### Hardware verification on 2026-12-26

The project owner completed [DVV FineID authentication](https://dvv.fineid.fi/en/authentication)
on an M1 Mac with an organization card through each paired phone.

| RAPP requester | Card provider | Authentication |
| --- | --- | --- |
| macOS on Apple M1 | iPhone | Passed |
| macOS on Apple M1 | Android phone | Passed |

The report covers authentication only. It leaves automatic card type
detection, document signing and PIN or PUK management unverified.
The report did not identify exact builds or the card interface on either
phone. The [release checklist](../release-runbook.md) still applies to
the uploaded build.
