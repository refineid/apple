# PIN Codes and Credential Management

Rules and architecture governing cardholder PIN codes, card access numbers,
retry counters, and credential storage across macOS and iOS.

## Core rules

The rules below follow [AGENTS.md](../../AGENTS.md) and the shared custody
contract in `refineid/core`
([credential-custody.md](https://github.com/refineid/core/blob/main/Documentation/security/credential-custody.md)).

1. **PIN codes never travel over any network.**
   - PIN 1 and PIN 2 never leave the device where the card or reader is
     physically connected.
   - When accessed via Remote Access (served over RAPP), the remote card
     protocol absolutely denies any attempt to transport PIN codes.
   - PIN 1 is supplied locally to the card on the custodian device; verification
     is performed on-card. PIN 2 prompts for qualified document signatures
     appear strictly on the custodian device's physical screen (the phone
     display during RAPP).
2. **Zero PIN and PIN-length logging across all environments.**
   - Never log, trace, display, or format PIN bytes, candidate PIN lengths
     (e.g. `\(pin.count)`), or development PIN role identifiers in log sinks,
     audit records, test attachments, or error strings. Standard role names
     ("PIN 1", "PIN 2") may appear in UI copy and error events, but never values
     or lengths.
   - Never commit test PINs or card secrets.
3. **Keychain storage namespace.**
   - Every keychain service created by the app or its extensions begins with
     `fi.refineid`.
   - Wiping `fi.refineid` cleanly forgets all software-generated state (pairings,
     stored card access numbers, cached certificates) and leaves human-owned
     state untouched.

## PIN 1: Authentication and login

PIN 1 authorizes client authentication (TLS client certificates via
CryptoTokenKit and Web eID authentication in supported browsers).

- **Process memory only.** PIN 1 is held only in volatile process memory by the
  handling app or token extension while the card stays present. It is never
  written to Keychain, disk, user defaults, or shared extension storage, and
  does not survive process exit, card removal, or device restart.
- **Paired authentication.** [RAPP](rapp.md#security-and-credential-boundaries)
  allows TLS and Web eID across sites to share PIN 1 for the same pairing,
  authentication certificate and uninterrupted card connection. Removing
  the card or ending the NFC session revokes pending uses immediately.
  The saved NFC registration remains available for a later tap.
- **Supplied to card.** PIN 1 is supplied locally to the card on the custodian
  device; verification is performed on-card.
- **Full-retry-limit rule.** PIN 1 is held in memory *only* while the card
  reports its profile's full retry limit (5 tries on FINEID, 3 tries on
  Estonian eID) or verified in session. If the card reports fewer tries
  remaining, held PIN 1 is dropped immediately.
- **Recovery of custody.** A subsequent successful interactive PIN 1
  presentation against the card resets the card's native hardware counter back
  to its full limit, at which point memory caching can resume.
- **CTK exposes PIN 1 authentication only.** `TokenExtension` publishes only
  the PIN 1 authentication identity to CryptoTokenKit and excludes the PIN 2
  qualified signing key. Exposing both causes Safari and WebKit to present
  both certificates or attempt TLS client authentication with PIN 2. PIN 2
  stays strictly inside explicit in-app document signing.

## PIN 2: Qualified electronic signatures

PIN 2 authorizes qualified electronic signatures (PAdES and XAdES QES) with
the card's non-repudiation key.

- **On-device entry only.** A PIN 2 prompt is presented strictly on the
  physical screen of the card-holding custodian device (e.g. the phone's
  display when accessed via RAPP). PIN 2 is never entered on or transmitted
  to a remote computer.
- **Volatile memory caching for document piles.** When a cardholder drops a
  pile of documents to be signed together, PIN 2 is entered once and held
  in volatile memory only for the duration of that signing pile.
- **No persistent storage.** PIN 2 is never written to disk, keychain,
  user defaults, or extension shared storage. As soon as the signing pile
  completes, fails, or is cancelled, or if the app is backgrounded or the
  device locked, PIN 2 bytes are zeroed from memory.

## FINEID activation before PIN use

A previous failed operation can leave a factory PIN 2 below its initial
allowance. Interpreting that as completed setup could let a cached identity
or stale form spend another retry and eventually lock the card.

- Require evidence for **both** PINs on this insertion before publishing
  an identity, verifying either PIN, signing, or changing a PIN. Even a
  half-configured card only supports explicit activation of the remaining
  PIN. Check in CardCore even if discovery or the UI already checked.
- The changed flag governs each PIN. On preset cards (FINEID S4-1 §4.6.2)
  any missing flag stops ordinary use, even with full or reduced retries.
  If the issuance scheme cannot be established, refuse the fallback.
- Only §4.6.1 cards without readable flags use the blocked-at-issuance
  fallback. Each such PIN must have a credible nonblocked state. The PUK
  reset used for setup is also the recovery operation on these cards.
  Allow recovery of the blocked target. A reset of a usable PIN requires
  a configured sibling. Check both PINs before organization PUK-PACE
  and bind the resulting channel to the requested targets. An explicit unchanged
  flag still routes the holder to activation.
- Recheck the requested slot before each activation write. Clear cached
  activation evidence on credential updates. CAN/MRZ access for eMRTD
  and EstEID first-use restrictions are independent of this decision.

Use synthetic channels to prove that no credential or signing command
was sent on refusal. Hardware checks on a factory card are read-only.
Compare both counters before and after discovery without submitting PINs.

## Retry floors and PUK handling

- **Hardware source of truth.** Under FINEID S1 v4.0 section 2.1, the physical
  smart card's internal security environment maintains the authoritative retry
  counters. Software never fakes or predicts retry exhaustion locally.
- **Safety floors.** A command that could spend a verification attempt (VERIFY)
  is refused locally when the counter is at 1 try remaining (the last attempt) or
  unreadable, protecting the cardholder from accidentally locking any card while
  still allowing a retry on 3-try cards (such as Estonian eID).
- **Blocked PINs and PUK submission.** For an admitted operation at 0 tries, the
  command is sent to the card so the card answers truthfully for itself (and
  spends nothing); software cannot know whether the code in the holder's hand
  is a PUK or an activation code, so it must not pre-emptively close a recovery
  the card would allow. A blocked preset activation PIN stops locally.
  Organization PIN-PACE checks both password states with `MSE:Set AT`,
  selecting the intended PIN last. A blocked PIN stops before the first
  `GENERAL AUTHENTICATE`. The PUK retains its own retry policy.
- **Desktop NFC (PC/SC contactless) PIN management.** On macOS dual-interface
  and contactless PC/SC readers (such as ACS ACR1581), citizen cards and
  EstEID 2025 open CAN-PACE via `ContactlessInspection` and
  `ContactlessPinManagement`, enforcing the card's retry floor and PIN length
  bounds before any credential-bearing APDU and resetting the contactless slot
  (`SlotCardReset.resetCard`) on exit. Organizational cards (Idemia Cosmo X /
  FINEID S1 v5.0) have no CAN; `OrganizationPinManagement` runs `PACE(PUK)`
  with new-only `RESET RETRY COUNTER` (`DF.ESIGN` for PIN 2) and
  `PACE(PIN1)`/`PACE(PIN2)` with `PresentAgain` `CHANGE REFERENCE DATA`.

## Reader insertion controls

A stale selection can spend a retry on another card. The macOS request
captures the selection before its first suspension. The reader checks the
live insertion again as it acquires a session. An ambiguous target or an
invalidated handle stops that request. Replacement also closes the PIN
window and discards travel data for the departing insertion.

On iPhone and iPad, PIN management and activation have no reader picker.
The form binds to the sole responsive external card before entry. Every
advertised slot must be accounted for. A second occupied slot, even one
still probing or unable to respond, ends that selection. Returning to the
same card requires a fresh form. The registry checks the original handle
again before opening a session and before accepting results. The built-in
NFC antenna is a separate transport and cannot take over a reader request.
Use the [shared reader queue](document-sources.md#local-reader-implementation)
even when the only other reader client is the home screen. A failed
session on a current insertion cannot establish that the slot is empty.
Keep the same-session retry check and the write together.

On iPhone, iPad and Mac, travel reads from an external reader use one
[reader attachment](../../Sources/App/ReaderAttachment.swift) per insertion.
Only an accepted read on the original live handle can populate its CAN.
The attachment holds a zeroizing card access number in RAM. Travel views
and paired requests borrow it locally. Keep a complete local capture with
its verified image inventory and the authentication leaf checked at that
read. This cache serves local presentations only. A paired read cannot
populate it or reuse it for disclosure. Closing the view clears its input.
Refusing a number revokes its outstanding uses, even for queued card
commands. A desktop reset can bridge a temporary gap only if the original
handle settles with the same card. Removal, reader disconnection or a
replacement retires the attachment and releases all images. A late
result cannot restore it. Other occupied slots keep their own entries.

Reader travel scans neither consult nor update Keychain. Personal setup
on the built-in NFC antenna and the Mac token driver's separate
contactless setup retain their own credential policies.

A driver CAN prompt belongs to one empty driver token. Submission requires that
request to remain current. The holder lifts and returns the card on that
antenna. No other reader is reset. A refusal arrives as a new setup token,
and a publication on another slot cannot complete the wait. Before PACE
the driver cannot tell if the holder returned the same card.

The macOS app queues the unclassified entry in a local named pipe in the
shared app group. Only the name exists on disk. CryptoKit AES-GCM binds
the packet to the reader, timestamp and submission UUID. The device-only
Keychain holds a fresh random key for that submission. The driver accepts
one packet within two minutes and must claim the key before reading it.
The app closes the pipe on withdrawal. Closing the last descriptor drops
any unread packet. If the card needs activation, the driver uses the submission UUID in the empty activation token.
Only a matching token lets the app keep the number in memory for that
insertion. Removal clears it. A reader candidate carries one validated
`CardAccessNumber` and its submission ID. PACE and the short-lived
refusal fingerprint both use that same number. The fingerprint supports
comparison only. Keep it out of logs and persistent storage.

The management form gives each submitted CAN a distinct identity. When a
holder resets both PINs, the second reset requires the original offer
and transport. Replacing the entry invalidates the first offer even if the
holder types the same digits again.

## Card Access Number (CAN) and card families

- **Entry.** A typed or scanned CAN starts as an unclassified
  `CardAccessNumber`. The printed number stays visible while it is typed.
  A saved number never fills an editor. Do not pass credentials through
  arguments, environment variables,
  logs, screenshots or RAPP. Hardware setup tests require local entry.
- **EstEID 2018 routing.** Only a valid ATR containing the complete
  country, issuer and status history hints that the IAS-ECC application
  should be selected before PACE. The card must still answer the SELECT.
  The ID1 Developer Guide 2025 sections 5.2 and 5.3 give separate histories
  for Cosmo v8 and Cosmo X. The printed contactless Cosmo X frame has an
  inconsistent count and checksum. It cannot authorize a routing hint.
  Sections 6.1 and 9.1.1 describe EF.D003 and the alternative personal
  data file. Use the latter only when EF.D003 is absent. A refusal,
  malformed number or incomplete read ends the operation.
- **Proof.** `PersonalCardAccessNumber.Session` opens CAN PACE. Only the
  same secure channel can supply the full chip identity and evidence of
  a personal card. A fallback to citizen numbering is insufficient. The
  driver and phone require a recognized FINEID citizen or EstEID 2025
  response, or the EstEID 2018 IAS-ECC application. A PIN entry and an
  unclassified number cannot be saved. The CAN remains copyable across
  automatic NFC retaps, sharing one zeroizing buffer. The buffer is cleared
  on final release. Swift strings at the UI and Keychain boundaries do
  not provide that guarantee.
- **Selection.** The personal Keychain account uses a digest of the full
  chip identifier and a fresh registration UUID. The fixed selection
  account contains only its name.
  The phone checks the selected chip and credential before serving a
  registration record. An ATR locates a family record but cannot select a
  person. Setup stages both items under fresh names and switches one
  pointer last. A failed selection leaves the previous pair untouched.
  Credential items use `WhenUnlockedThisDeviceOnly` and do not sync.
- **Upgrade.** Never infer a chip from the old unbound `can` entry or a
  printed serial. Repeat personal setup once. Successful replacement or
  explicit removal clears the unbound entry. Clearing the Mac library
  also removes legacy printed-serial entries. A rejected new phone entry
  cannot erase a different registration or its pairings.
- **Activation.** Keep unfinished setup in memory. An unactivated card
  cannot publish an authentication certificate or sign. Travel document
  access remains independent.
- **Organization cards.** Organization cards (FINEID Organization Card,
  AIDs `A0000000181002030000000000000000` and `A000000018434D00`) are
  enabled across macOS and iOS builds (`FEATURE_ORGANIZATION_CARD` together
  with `FEATURE_CONTACTLESS`). Both the app and `TokenExtension` compile
  `OrganizationCardSupport` under the same flag so targets cannot disagree;
  contactless organization cards run `PACE(PIN1)`, `PACE(PIN2)`, or
  `PACE(PUK)` instead of CAN.
  *(Known RAPP limitation: `read_identity` in RAPP v26.12.29 §9.1 carries no
  `card_kind` field, so an Apple requester cannot reliably distinguish a
  remote organization card from a personal card by metadata alone.)*
