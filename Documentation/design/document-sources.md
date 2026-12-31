<!-- Copyright 2026 Petri Koistinen -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# How documents and readers work together

This guide applies the [shared document model](https://github.com/refineid/core/blob/main/Documentation/architecture/document-sources.md)
to the [Apple target architecture](identity-document-architecture.md#2-target-architecture-and-document-sources).

A holder can move the same card from a paired phone to a reader on the
Mac. The Mac withdraws the phone offer when it detects the local card.
The pairing survives. A signature started on one device cannot continue
on the other under the original authorization.

## Certificate lifetime on a serving phone

[DocumentRegistry](../../Sources/App/DocumentRegistry+Certificates.swift)
resolves one certificate inventory for a RAPP read, status or signing offer.
A selected phone card reads through its device-only Keychain record. An
attached reader owns its inventory only for the current unambiguous
insertion. A reader miss never selects the stored phone card. A late read
from a previous insertion cannot repopulate the inventory, even if the
same card returns. See [NFC exchanges](nfc-reads.md).

The inventory carries the authentication and signing leaves separately.
A missing, invalid or duplicate signing leaf leaves authentication intact.
The relay owns offer withdrawal and expiry. The operation must still
obtain the live evidence required by its profile before using any PIN.

### What a saved iPhone identity establishes

The selected Keychain registration can supply a name and a certificate
without opening an NFC session. It records that activation passed at
setup. The live reader owns credential status and projects readiness
for the current operation. Another device can change a retry counter
while the saved certificate remains identical.

The [registered Web eID check](nfc-reads.md#recognizing-a-returning-card-for-web-eid)
matches the presented card to the selected registration on a fresh CAN
channel. The match alone cannot publish a new token or authorize key
use. Loss of the field ends the live evidence. Ordinary field loss
leaves the saved registration intact.

The credentials view and local Web eID context ask
`DocumentRegistry.savedPersonalRegistration` for the protected
selection. Paired Web eID requires an `AntennaRegistration` for the
current route. It holds the store generation and a reader monitor.
A changed reader route ends that selection even if the personal
certificate stays the same. The NFC worker checks the selection again
at the credential boundary. A reader miss never selects a stored card.

[Personal setup](../../Sources/App/CardPriming+Read.swift) can retain an
existing system token after a [live serial match](nfc-reads.md#recognizing-a-registered-card).
The selected registration, access number and serial must belong together.
Recovery, a missing token or restricted signing requires fresh checks.
[Registration](../../Sources/App/CardPriming+Register.swift) rechecks
ownership of the field and the current token before reporting success.
The setup reader and token extension still use their own protected stores.

A [travel request](../../Sources/App/TravelDocumentReader+Request.swift)
captures the registry selection before opening the field. Its serial
shortcut also requires a recognized Finnish personal card on the live
antenna. Other eligible bound reads compare the exact authentication
leaf. The caller checks that the selection is current again after the
read. The [wider registry migration](https://github.com/refineid/apple/issues/66)
covers remaining source decisions across processes.

## What CardCore implements

[`IdentityDocument`](../../CardCore/Sources/CardCore/IdentityDocument.swift)
is an immutable value. Its effective [`DocumentSource`](../../CardCore/Sources/CardCore/DocumentSource.swift)
supplies the entire certificate inventory, lifecycle and readiness.
Additional readers must report the same profile and exact authentication
leaf. A reader without that evidence gets its own entry. The printed
number and holder line are display labels. Source IDs live in memory.

The travel reader and its tabs use `DocumentKind.capabilities`. The app
uses [`PinStatus`](../../CardCore/Sources/CardCore/PinStatus.swift) for
retry health. A complete report is needed for a health badge. An
operation checks its own credential independently. For example, an
unreadable PUK suppresses the badge while a usable PIN 1 can still
allow authentication. A blocked credential cannot make a key available,
even when the command layer permits asking a blocked card for its status.
The report carries the resolved credential numbering. Two profiles can
share a retry limit and still use different rules. EstEID 2025 requires
positive evidence of a PIN 2 change for signing. An unreadable change
record leaves signing unavailable without asserting a first-use warning.

Each `CertBundle` derives its key profile from its own leaf. An inventory
can contain several signing keys. Readiness at the observation time
requires a current leaf for the requested role. The reader must still
verify the chosen certificate, intended algorithm and live binding at
use time. Inventory parsing alone establishes no trust.

## Local reader implementation

The registry starts without evidence that the readers are empty.
`SmartCardAdapter.Inventory` compares the full list of external slot names
with the observations before opening handles. A duplicate name, a missing
observation or an unavailable inventory cannot establish absence. A probing,
mute or unidentified card takes priority even when there is no usable
handle. The built-in phone NFC slot does not participate.

An uncertain or occupied scan withdraws the phone document, including a
retained offer. A complete empty scan permits discovery again. Only a new
confirmation can supply another identity. This keeps the requester from
selecting the wrong source while a card is still being identified (CC-102).
The reader status shown to the holder still reports physical presence.

Compare `RemoteDocumentReaderTests` with the
[Core registry tests](https://github.com/refineid/core/blob/main/crates/card-ops/src/document/tests/remote.rs).
These checks cover catalog membership and selection. The standalone Safari
and token extension processes have their own session checks.

On Apple, `CardPresence` feeds the slot observations to `DocumentRegistry`.
The registry owns a `LocalDocumentReader` with a private `SmartCardAdapter`.
Each valid insertion gets a fresh document ID and a reader handle. The
adapter checks the original handle after opening a session object. A
replacement with the same ATR, slot name, or published token ID cannot
reuse an earlier selection. Each local insertion currently has its own
catalog entry. Joining sources needs stronger evidence than a holder name.

On iOS the home lookup may leave an exclusive reader session open even
when no computer is paired. The same queue in `RappReaderSessionHolder`
serves that lookup, phone requests and local operations. The name describes
the session holder. Local operations use CryptoTokenKit directly.

PIN management, setup and travel reads use `withLocalReader`. Each waits
for the current operation, ends the idle hold and keeps its turn through
the end of the local session. Releasing a hold before joining the queue
would allow a competing lookup to take the slot again. The PIN form
captures its `CardRequest` before waiting and resolves the original
insertion through `LocalDocumentReader` after the wait. Replacement or a
new publication invalidates the form. A cancelled wait cannot start a
credential operation. Never retry a write to recover from contention.

CryptoTokenKit supplies the reader slot for each setup token. A fresh
instance ID distinguishes one request from the next. The app samples
the live slots before applying a watcher snapshot, retires old requests,
and waits for the withdrawal of a displaced publication before reusing its
identifier. A setup or activation token has no keys and grants no login
readiness. A publication alone cannot authorize a PIN operation.

The driver mints a fresh activation token for each activation event.
The registry binds its identifier to one live insertion and suppresses
conflicting login publications for that slot. An absent slot has no
activation target. After a protocol reset only the same valid card handle
can recover the binding. A different handle requires a fresh mint. The
Mac replaces the activation form when bindings change and waits for a
unique target before reading its setup state.

### Activation on iPhone and iPad

`DocumentRegistry.activationTarget` says which local document needs
activation. A reader requires the activation event for the sole current
insertion. An NFC setup read records the scheme, remaining steps and
credential lengths against the antenna selection captured before the
read. A change of source invalidates that evidence. The antenna selection
identifies a route, so the card still has to be checked on the next tap.
Credentials stay outside the registry.

The FINEID activation event establishes that setup is incomplete. It
does not identify the unfinished PIN. The reader probes the two change
records under the same rules as certificate publication. The registry
keeps the result against the live activation token. NFC supplies the
same pair of flags from setup. An inconclusive read supplies no form.
After a partial success the remaining flag survives dismissal. Neither
login nor signing becomes available until **both** PINs are set and
the document passes the normal publication checks.

EstEID has no activation scheme. A first-use PIN 2 change on EstEID
2025 belongs to signing readiness and uses the ordinary PIN change
form. It leaves PIN 1 authentication available.

The setup state machine decides whether the form is open. Both transports
use its activation destination. Back dismisses the form and discards the
draft. It leaves the registry decision intact. **Card** sends
`activation.open.known` to reopen the form. A reader replacement requires
a new event. A successful NFC activation retires the pending evidence.

### Local maintenance on Mac

The Mac captures the local registry binding when a PIN form opens.
Activation requires a unique activation event. Changes and recovery
require a published card or a recovered local handle. A new publication
or a changed selection retires the request before another step can
begin. A bound request never searches another slot if acquisition fails.
Demo requests belong to one virtual card and cannot acquire a reader.
The PIN and PUK stay outside the registry.

Card choice, the PIN window and travel tabs use the insertion ID.
Travel data stays in the travel workflow. Dismissal invalidates pending
results even when no reader was attached at the start of an NFC scan.

The local reader owns the retry report and initial PIN 2 warning for
each live identity publication. On macOS it also owns the automatic
window state. Switching
cards changes the displayed report. A withdrawal, activation event or new
insertion retires that association. A recovered local handle has separate
state. Probe replies and management outcomes are bound before suspension.
If an operation can have changed the counters without a current snapshot,
the old reading is invalidated even if another card is selected.

Only the reader projects the counters into document readiness. For a card
without a recognized Finnish model, the eID application resolved by the
same publication's probe can establish EstEID 2018 or 2025. The app
reads the exact token's public leaves, discards duplicate bytes and
requires a unique authentication leaf for the inventory. Discovery alone
provides no trust decision. The Mac Web eID prompt and its execution use
the same insertion and publication, with the live chip, leaf, activation
and retry checks still enforced in the card session.

The Mac asks the selected local source whether it can start a signing
request before opening PIN 2 and again before dispatch. The source needs
a ready signing profile and a usable PIN 2 reading for this insertion.
CryptoTokenKit publishes the authentication leaf alone. An absent
qualified leaf leaves the signing certificate check pending. A known
inventory of expired signing leaves blocks the request. Only the live
signing session can establish the signing key and authorize its use.
A retry refresh keeps the document queue intact.

The Mac SCS server binds each signing exchange to the selected local
publication or recovered handle. The certificate, algorithm and signature
use the same request. The server checks the selection at the prompt,
before credential use and before releasing the result. It refuses an
unbound or virtual selection without searching other slots. A two-step
transaction keeps only the local selection and source generations beside
its agreement. Changing either consumes the pending transaction on
execution. A fresh selection can start a new agreement immediately.
Neither generation goes on the wire. See DVV SCS 1.3 sections
2.6 and 2.7 in the [references](../references.md).

### SCS over RAPP

[Core's SCS design](https://github.com/refineid/core/blob/main/Documentation/architecture/scs-over-rapp.md)
defines the shared contract. Swift implements it independently. The Mac
has a local SCS backend. RAPP v26.12.29 §9.5 defines `scs_sign`. A working
paired TLS login or Web eID extension does not provide SCS.

**Mac requester.** Keep the [opt-in localhost server](network-contract.md)
and agreement on the Mac. Resolve the role through DocumentRegistry
before opening a credential prompt. The certificate choice displays the
reported HTTPS origin. Prefer the eligible local reader for the same
identity before selection. A paired identity needs a current grant and
confirmed offer. Only a qualified request can trigger a deferred
signing-certificate read.

**One exchange.** Model the selection in
[ScsCardExchange](../../Sources/App/ScsCardExchange.swift) as either the
existing local `CardRequest.scsBinding` or a phone selection from
`DocumentRegistry.remoteSelection(for:)`. Bind the exact leaf and role
to the insertion or to the authenticated pair, session and continuous
offer. Keep the current [ScsCardBackend](../../Sources/App/ScsCardBackend.swift)
and its PIN prompt on the local branch. The paired branch sends only
the typed operation through RappEngine. It never uses the persistent
CryptoTokenKit identity as a generic signer.

**iPad requester.** The same selection and verification belong behind
an iPad browser entry point. `FEATURE_SCS` is Mac-only.
[Safari extension messaging](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension)
alone does not serve a site's loopback fetch. Prove an unmodified site
can complete preflight, version, direct and transaction requests while
Safari stays foreground, with correct Origin and cancellation. Account
for [app suspension](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time).
Keep iPad SCS unavailable until that entry point works. No extra scan
button, always-running app server or LAN listener is part of the design.

The [iPad simulator fixture](../virtual-id-card.md#ipad-scs-loopback)
exercises the Swift host and two encrypted RAPP peers with synthetic keys.
Direct and two-step requests retain the exact selected leaf. The Swift
request distinguishes an authentication challenge, signed begin
response, raw document and detached CMS. The begin request carries the
signed service JWS and public response input for independent verification. Execute takes its public server
key from that agreement. The shared agreement secret stays on the browser host. A changed leaf or
key algorithm invalidates the agreement even on the same insertion.

**Phone custodian.** iPhone and Android check the selected live key
and the SCS operation before authorizing card access. Authentication
uses PIN 1 and qualified signing uses PIN 2. Begin signs the response
JWT with the selected role. It grants no approval for execute. CMS
consent concerns the document digest and the card signs the bound DER
attributes. Keep all credentials on the device reading the card.

**Completion.** Both peers retain the binding for a verified begin
and consume it on execute. Phone lock pauses credential use until
unlock, subject to cancellation, expiry and revalidation. A changed
source, cancellation, timeout, requester lock, withdrawal or disconnect
ends the operation even if the same identity returns. Match the live
session and operation ID, discard stale replies, verify the signature
against the exact input and selected leaf in Swift, and assemble the
SCS response locally. Never retry on a different reader or clear the
document queue. Exercise the [shared acceptance cases](https://github.com/refineid/core/blob/main/Documentation/architecture/scs-over-rapp.md#acceptance-checks)
with virtual readers, then a browser and both phone platforms.

### Certificate eligibility

Some FINEID authentication leaves encode the default Basic Constraints
value explicitly. As in the signing parser, the compatibility case is a
sequence containing only the single FALSE boolean. A duplicate extension,
path length or malformed boolean cannot qualify. Authentication key usage
and extended key usage still apply. The timestamp signer profile stays
strict. See [RFC 5280 section 4.2.1.9](https://www.rfc-editor.org/rfc/rfc5280#section-4.2.1.9).

## Paired phone implementation

On the iPad requester, a held RAPP session can contribute one
authentication document to the registry. The app checks the active
pairing and the fingerprint from the phone's authenticated status.
It reads back the published CryptoTokenKit pairing and certificate
before confirming the offer. A one-time certificate read cannot
confirm a document. The phone keeps all credentials and retry counters.

The offer describes only the current authentication certificate. Status
does not identify the card generation or establish signing readiness.
Losing the session or seeing an absent card immediately clears readiness.
The existing 120-second departure timer bounds retention. Repeated absence
reports keep the original deadline. The same pairing and leaf can restore
the offer during that interval. A replacement gets a new document ID.
Withdrawal, revocation or a local insertion retires the offer.

The iPad identity view observes this offer without opening a second
connection. For each operation the registry checks the initial local scan,
local card absence, selected pairing, document ID, current authentication
leaf and a continuous card presence on one session. A retained entry alone
cannot authorize a request. The app checks again after waiting for a turn
and before accepting the response.

RAPP v26.12.29 reports signing separately from authentication. Only
`available` permits a qualified certificate request or a signature.
`pin2_change_required` and `unavailable` both withdraw signing immediately.
The phone keeps retry counts private. Login and document verification
remain available. Reopening signing creates a new selection even if the
authentication certificate stayed the same.

PDF and ASiC-E signing share this signing selection. A batch or a visible PDF stamp
cannot silently move to another card. The requester caches the qualified
leaf only for the uninterrupted signing offer, checks the expected signer and trust
before dispatch, and verifies the returned signature. Failure ends the
operation without an automatic retry. The phone owns PIN 2 and its policy.

The macOS requester is built in every configuration. When Remote Access
is on, a paired phone becomes eligible only after a complete local scan
finds no card. A busy or unreadable local insertion blocks phone use.
See the [hardware verification record](rapp.md#hardware-verification-on-2026-12-26).
The Mac token extension requires a verified app handoff.
On iPad the containing app may be suspended while Safari runs. Its token
extension owns a single stream session for the request. Both platforms
use `RappHeldRequesterSession.performBound` and the same authentication
leaf check. The extension requires the selected pairing, the token's
current authentication certificate and its exact key profile. Discovery
can initially report absence while the phone reads its card. The first
confirmed leaf must match. Withdrawal after confirmation or a different
leaf ends the request even if the original card returns. The request
deadline includes discovery. A peer revocation takes effect before the
waiting caller receives its session failure.

On iPad, Safari can stay in front for Web eID authentication with a
single published phone token. The Safari extension has no access to the
pairing keys. It uses the [shared container](https://developer.apple.com/documentation/xcode/configuring-app-groups)
to send a one-use HTTPS origin, nonce hash and authentication leaf
fingerprint alongside its fresh PIN lease. The RAPP token checks these
against the digest and its certificate before dialing the selected phone.
Only a matching card status can start `web_eid_authenticate`. When
[RAPP custody](rapp.md#security-and-credential-boundaries) requires entry,
the phone shows the site and asks for PIN 1. The token verifies the signature
and writes a receipt for Safari. Cancellation, changed pairing, card
departure and missing proof end the attempt. A failed phone operation
cannot start a second attempt through the app or the mTLS cache.

When Safari cannot select a unique key, it may need the app before any
signature attempt. The following describes that handoff.

Safari may wake a paired iPad before its phone session reconnects. With no
local card, the iPad waits up to three seconds within the request deadline
for that phone to confirm its card. Safari can cancel during the wait.
A changed pairing, different cached leaf or local insertion blocks the
request. Discovery never initiates authentication or requests credentials.
If the phone is unavailable, Safari receives the failure without a second
warning in RefineID. The app shows a notice if delivery itself fails.

Before showing the origin, the iPad snapshots the confirmed reader,
pairing, card binding and challenge. The sheet
has no credential fields. After confirmation the remote reader rechecks
that selection and dispatches a single `web_eid_authenticate` operation
on the same idle session. Absence ends the binding even if the same
certificate returns during grace. The requester verifies the response
with the selected leaf and checks that the selection still holds. An
unpaired device continues to use the local flow. An unavailable paired
source cannot trigger local fallback.

The following sections describe the target for verified source matching,
remote readers and browser integration.

[![Registry, identity documents and their local and remote sources](diagrams/full-architecture-uml.svg)](diagrams/full-architecture-uml.svg)

## Certificate publication

The app may read an authentication leaf to identify the activation scheme
and guide setup. A browser must never see a certificate for an unactivated
card. `CardOperations.certificatePublication` makes this decision in the
live session using counter-safe probes. Discovery never sends a PIN.

| Evidence on the insertion | What the caller can offer |
|---|---|
| Either FINEID PIN still in factory state | Setup for the remaining PINs. No certificate or private key items |
| Unknown citizen issuance scheme, interrupted probe or missing preset-PIN change flag | No certificate. Retry the read before suggesting activation |
| Older FINEID activation-code scheme or organization card | Use the change record when present. Only this scheme permits a counter fallback when the optional record is absent |
| Both FINEID PINs activated | Offer only a key with a usable credential above the retry floor or already verified in this session |
| EstEID | Check each key independently. The 2025 signing key also requires proof of a first-use PIN 2 change |

CryptoTokenKit checks the authentication identity before creating keychain
items and checks the optional signing key separately. Web eID checks
certificate discovery and execution. When enabled, SCS checks even a cached
leaf against the current card. RAPP checks live certificate reads on the
phone and resolves an attached reader again for each identity request.
The phone cannot reuse a contactless identity for the attached reader.
These checks use the existing unavailable response and require no wire change.

Contactless setup stores a publication marker only after the check passes.
Earlier personal and organization records cannot establish that check.
Repeat setup on the phone or insert the organization card in a contact
reader to refresh its record. Cached identity data never replaces the live
retry check before a credential is used.

## Why the registry owns the document

A reader can present several documents, and several readers can present
one document. If each reader owned a separate catalog entry, a second
path to the same card would look like a second card. Removing either path
could also remove a document that remains available through the other.

`DocumentRegistry` combines reports only when it can verify that they
describe the same document. Two cards issued to the same holder can have
different certificates and capabilities. A matching holder name alone
cannot establish that they are the same card.

An `IdentityDocument` records its local and remote sources by typed reader
ID. The IDs let the registry resolve a live reader without putting a card
session or a phone connection inside a document value. Either collection
can be empty. Once the last source is withdrawn, the registry removes the
entry. The [RAPP offer rules](rapp.md) determine when a phone withdraws an
offer. Retaining an offer during a disconnect never authorizes a new operation.

## Why source selection belongs to the registry

Imagine that the phone offers card B. Looking at B alone cannot tell a
view that somebody has inserted card A into the Mac. The registry sees
both reports, so it can enforce [local precedence](rapp.md) consistently
for the app, browser and OS.

| At the Mac | Prior phone offer | What the holder can use |
|---|---|---|
| Empty reader | B | B through the phone |
| A | A | One entry for A, through the local reader |
| A | B | A locally, with B withdrawn |
| A and B | A | Both local cards, subject to each card's readiness |
| A with one PIN 1 attempt left | A | Authentication is unavailable. The phone cannot bypass the retry limit. |

Each workflow keeps its own selection. The registry resolves an eligible
source for the chosen document and operation. If that source disappears,
the workflow ends the operation. When the last local card leaves,
the Mac resumes discovery if remote use is enabled. It waits for a new
offer before presenting a phone identity again. The
[transport hierarchy](../protocol/rapp-transport-and-discovery-hierarchy.md)
distinguishes local suspension from a temporary loss of connectivity. A new card in the same slot cannot inherit
the previous card's selection or pending credential request.

## What the document knows

A card can support signing, require activation, and have a readable signing
certificate at the same time. These facts answer different questions.

| Document property | Question | Example |
|---|---|---|
| `DocumentCapabilities` | What does this kind of document support? | Digital signatures |
| `DocumentLifecycle` | Which setup step remains? | Awaiting activation |
| `DocumentReadiness` | What can the selected source do now? | Activation may be available while signing is unavailable |

Each source reports its certificate inventory separately from the leaves
eligible now. A source can offer no operations, activation alone, or a
nonempty set of eligible certificates.
CardCore filters each leaf by role, validity and the corresponding
credential check. Activation and key use cannot coexist in that result.

An unactivated card exposes no certificates for use. A retained phone
identity has no eligible leaves. RAPP presence can
confirm only its authentication certificate. Remote document signing
fetches the signing certificate separately from the bound phone.
Web eID takes the authentication leaf from the live selection and uses
that same leaf for the request and response. The reader still checks
the selection at dispatch and completion. A snapshot grants no authority
after the card leaves or the session changes.

CardCore interprets the card profile and [retry limits](pin-and-credentials.md#retry-floors-and-puk-handling).
PIN 1 protects authentication. PIN 2 protects document signing. A final
remaining attempt makes the operation requiring that verification
unavailable. Activation has its own prerequisites. The document exposes
`canAuthenticate`, `canSign` and `canActivate`. The reader checks the
card again before an operation can spend an attempt.

### Unpublished iOS reader cards

Both platforms associate token publications with the slot reported by
CryptoTokenKit. The iPhone and iPad require one unambiguous reader
selection for a reader form. A new publication gets a new retry owner
even on an unchanged insertion. PIN management, signing and Web eID
discard credential input when the selection changes. A result from the
built-in antenna cannot replace an attached reader's retry report.

The fallback holder lookup uses the same publication check as RAPP.
Two generations of Thales citizen cards share an ATR. The reader needs
the authentication certificate date to distinguish their activation
schemes. It checks the card in that session before extracting a name.
An incomplete activation, uncertain status or changed reader selection
leaves the holder line empty.

## Why the readers have different APIs

Both readers report availability, but the caller supplies different
information to each. The registry already provides common discovery.
Separate reader types let the compiler enforce which operations accept
credentials.

For example, `PinCodesWindow` asks the registry which documents have an
eligible local source for PIN management. It obtains detailed `PinStatus`
and submits changes directly through that `LocalDocumentReader`. This lets
the holder manage a PIN even when authentication is unavailable. The
reader refreshes readiness after the operation. The registry never needs
the PIN, PUK or retry counters.

For a remote signature, `RemoteDocumentReader` sends the signing request
and document context to the paired phone. The holder reviews the request
and enters PIN 2 there. The phone uses its own local reader. Its remote
API has no parameter for a PIN, PUK or CAN.

## Why the slot opens the channel

A `SmartCardAdapter` enumerates slots. A dual-interface reader may report
both a contact slot and a contactless slot. Choosing the adapter alone
cannot identify which card should receive a command.

Each `SmartCardAdapterSlot` tracks its current insertion and opens at most
one active `CardChannel` for it. Removal or replacement invalidates the
channel. The local reader matches results to the insertion before it
updates a document. The slot does not need to understand certificates,
activation or holder identity.

## Why a scan result belongs to the workflow

An iPhone can offer a standalone scan before the first tap, including
while an organization identity is selected. That scan has no login
binding. For a read opened from a name, the registry resolves the
authentication leaf and registered card profile together. Only a
supported profile on a usable reader qualifies. An occupied reader
takes precedence over the saved phone identity.

The phone checks the selected source at approval, during the read and
through delivery. Losing the source discards the pending result. The
requester keeps independent selections for standalone scans and reads
bound to an identity. A change to one leaves the other intact.
See [paired travel reads](ios.md#paired-travel-reads-on-ipad).

The NFC session can close while the holder is still looking at the result.
The travel view keeps the result in memory until dismissal or loss of app
activity. A continuous local reader also clears the result on removal.
Neither a catalog entry nor a retained phone offer extends that lifetime.

For an open iPhone passport the travel workflow remembers the registry’s
antenna selection at capture. An approved standalone RAPP read can use
that passport’s local CAN only on the same live selection. Closing the
view cancels acquisition and further chip commands. A new read must
match the open EF.SOD before any image is requested. The registry never
stores the CAN, the security object or the returned travel fields.

## RAPP revision dependencies

Proposed discovery changes need agreement in the
[shared protocol](rapp.md#protocol-authority-and-conformance-gate)
before a platform advertises them.

| Proposal | Apple behavior to verify with both reference engines |
|---|---|
| [Rotating BLE hints](https://github.com/refineid/core/issues/48) | Use a hint to find a candidate. Authenticate the peer before accepting its offer. Test collisions, stale advertisements and multiple paired phones. |

RAPP 26.12.29 presence alone cannot assert signing readiness. Retained
offers cannot start operations. The separate [Web eID action](rapp.md#security-and-credential-boundaries) authorizes authentication only.
