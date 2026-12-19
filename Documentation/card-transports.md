# Card transports: contact reader and iPhone NFC

RefineID reaches Finnish (FINEID) and Estonian (EstEID 2018 and 2025)
identity cards over local physical transports (and remotely via RAPP; see
[rapp.md](design/rapp.md)). All transports terminate in a CryptoTokenKit
token extension that publishes the card's PIN 1 authentication identity to
the keychain so Safari, `URLSession`, and other system consumers use the
card as an ordinary client-certificate identity.

| Transport | Platforms | Card interface | Access control |
|---|---|---|---|
| Contact / PC-SC reader | macOS, iPadOS, iOS (USB-C / Lightning) | contact | PIN 1 |
| Phone antenna (NFC) | iOS 26+ (runtime `isNFCSupported()`) | contactless | CAN, then PIN 1 |
| Remote proxy (RAPP) | iPhone custodian ↔ iPad / post-MVP macOS requester | contact or contactless on phone | PIN 1 / PIN 2 strictly on phone ([rapp.md](design/rapp.md)) |

Both local transports are production features on iPhone: TestFlight and App
Store builds must include built-in NFC.

macOS has no NFC smart-card slot (`API_UNAVAILABLE(macos)`), so NFC paths
live behind `#if canImport(CoreNFC)`. Because iPadOS also imports `CoreNFC`
and runs version 26 on hardware without an NFC antenna, near-field
availability is checked at runtime via
`TKSmartCardSlotManager.isNFCSupported()` (`SupportedCardTransports.swift`),
never at compile time alone. Devices without NFC offer USB-C contact
readers (and RAPP requester on iPad) only.

## Why the contactless interface needs a CAN

A contactless citizen card seals its PKCS#15 application until **PACE** has
run (`SW=6982` before PACE). PACE is a password-authenticated key agreement
keyed by the six-digit **CAN** printed on the card that proves proximity
and establishes AES-CBC/CMAC secure messaging for all later APDUs. The
handshake parses `EF.CardAccess` (`CardAccess.swift`) and selects the
preferred standardized domain parameter from `PaceDomain.preference`
(`nistP384`, `brainpoolP384r1`, `nistP256`—citizen FINEID cards advertise
`brainpoolP384r1`; EstEID 2025 and organization cards advertise NIST curves).
An organization card has no printed CAN and requires PIN 1, PIN 2, or PUK as
the PACE password (`FEATURE_ORGANIZATION_CARD` + `FEATURE_CONTACTLESS`,
enabled on both macOS and iOS).

So the contactless flow has one extra step and one extra secret compared
to contact:

    contact:      SELECT -> read -> VERIFY PIN1 -> PSO:CDS
    contactless:  PACE(CAN) -> SELECT -> read -> VERIFY PIN1 -> PSO:CDS

The CAN is not a PIN: it authorizes *reading* the card in a field, not
signing. PIN1 still gates every signature.

## The travel-document application, and what it holds

The card is also an ICAO 9303 travel document. Its eMRTD application
(AID `A0000002471001`) answers a SELECT on **either** interface --
measured over a contact reader on 2026-08-04, not only contactless --
but every file inside it is refused with `SW=6982` until PACE has run,
exactly like the PKCS#15 application contactless. The same CAN and the
same brainpoolP384r1 PACE open both.

`EF.COM` on a 2026 card lists five data groups:

| Data group | Tag | Content |
|---|---|---|
| DG1 | `61` | machine-readable zone |
| DG2 | `75` | facial image |
| DG3 | `63` | fingerprints, sealed behind extended access control |
| DG7 | `67` | **the holder's handwritten signature** |
| DG14 | `6E` | chip authentication public keys |

DG7 carries one instance -- the count is explicit in the template and
the declared length leaves room for no other -- as a baseline JPEG,
528 x 88 pixels, about 3.7 kB. That is the image the holder signed at
the registration desk, and reading it needs nothing the app does not
already do for a login: PACE with the CAN, then a plain READ BINARY
behind the secure channel. No PIN is presented, so no retry counter is
touched.

## The NFC architecture on iOS 26

iOS 26 added `TKSmartCardSlotManager.createNFCSlot(message:)` and
`TKSmartCardTokenRegistrationManager`. The architecture:

1. **Prime, once per card, in one field.** The app opens an NFC slot,
   runs PACE with the CAN, reads the authentication certificate (`EF.4331`)
   and card serial, checks activation state with counter-safe probes, stores
   them plus the CAN in the shared keychain group (`PrimeStore` /
   `CardCredentialStore`) as soon as they are read so the extension's mint
   overlaps the rest of the hold, and registers the token inside the same
   hold. The qualified signature certificate (`EF.4332`) is read on demand
   when first signing and cached in the prime. Issuing/CA certificates are
   kept only in memory (`ChainMaterialCache`, never persisted to Keychain or
   used as trust anchors). Two bridges make the single field work: a
   registration mark written before opening the slot tells the extension to
   publish without taking the card session, and `TokenDriver.awaitPrime`
   waits up to 12 seconds (`48 * 0.25s`) for the prime because `ctkd`
   requests the token while PACE is still running.
2. **Card-family guard before PACE (`PrimeLookupIdentifier`).** Personal
   primes are keyed by `SHA-256(ATR)`. Presenting a different card family
   misses the prime and fails with `tokenNotFound` sending zero APDUs—never
   starting PACE or sending the stored CAN to the wrong family. Because
   same-model cards share an ATR and unique serials are unreadable before
   PACE, this is strictly a **card-family guard**, not proof of a unique
   physical card; code and UI claims must preserve that distinction.
3. **Two-extension split (`RefineIDDiscoveryExtension` vs `RefineIDTokenExtension`).**
   `ctkd` polls contactless cards using `com.apple.ctk.aid` (without it,
   Ready-to-Scan waits forever), but declaring `com.apple.ctk.aid` on the
   minting driver causes `ctkd` to stop invoking it for the registered slot
   (`registerSmartCard` fails). Roles are therefore split on iOS:
   - `RefineIDTokenExtension` (`fi.refineid.ReFineID.token`) — declares no
     `com.apple.ctk.aid` and mints tokens.
   - `RefineIDDiscoveryExtension` (`fi.refineid.ReFineID.discovery`, iOS-only)
     — declares pre-PACE contactless AIDs (ICAO eMRTD LDS `A0000002471001`
     and EstEID AIDs), refuses every `createToken` with `tokenNotFound`,
     and uses separate entitlements (`Config/DiscoveryExtension-iOS.entitlements`).
     `inspect-archive` fails if `com.apple.ctk.aid` appears on the wrong
     extension.
4. **Ended NFC field maps to `TKError(.tokenNotFound)` (`-7`).** In
   `TokenSession+FieldSigning.swift`, absent-field and pre-PIN transport
   failures (`CardOperationError.sessionUnavailable`, pre-PIN
   `responseTimedOut`, generic transport failure) map to
   `TKError(.tokenNotFound)` so `ctkd` retries with a fresh NFC field (for
   example, when Safari's certificate-consent sheet outlasts the first
   ~2-second field). Secure-messaging integrity or protocol errors
   (`SecureMessagingChannel.Failure`) and other `CardOperationError`s fail
   closed (`corruptedData` / `communicationError`) and never trigger a
   fresh-field retry.
5. **Login & handshake.** On a live slot, the driver materializes the token
   from the stored prime (zero card I/O before PACE), then runs PACE,
   verifies PIN 1 (volatile memory only—never stored in Keychain), and
   computes the on-card signature while the slot remains held.

### Four rules that the implementation must not violate

Each of these was learned from a measured failure, and each looks like a
platform limitation when broken.

1. **Always open a card session (`beginSession`) before card I/O, on the
   NFC slot too.** A sessionless `TKSmartCard.transmit` on the built-in
   NFC slot is parked by ctkd indefinitely: no error, no timeout. With a
   session, the same card answers in about 20 ms.
2. **Never release the NFC slot session while a signature is in
   flight.** CryptoTokenKit deletes a token's keychain items when the
   token goes away, and the slot session's lifetime is the slot's
   lifetime. Releasing it mid-handshake destroys the key the handshake
   needs; TLS fails with `errSSLClosedAbort` (-9858).
3. **Keep diagnostics off the handshake path.** A single bounded probe
   APDU at the head of the sign path is enough to miss the TLS deadline.
4. **Register a token only while its card is live in the slot.**
   `TKSmartCardTokenRegistrationManager.registerSmartCard` accepts a
   driver-created live-slot token; a persistent token injected through a
   driver configuration is rejected.

A cross-process token use also raises a one-time system "Token Access
Request" dialog. Until the user grants it, identity queries block for
roughly 25 seconds and then return `errSecItemNotFound`.

## Remote Access (RAPP)

Remote proxy architecture, custodian serving on iPhone, requester behavior
on iPad / post-MVP macOS, and private in-band `card.status` departure
signaling live in [design/rapp.md](design/rapp.md). On iPhone, an attached
physical contact reader always takes operational priority over built-in NFC.

## What is still open

System **Safari** with the card absent is not solved: a registered
token's certificate attributes are visible cold, but the `SecIdentity`
reference is not, because the reference requires a usable private key and
the key requires a live card. Safari enumerates non-interactively, gets
nothing, and never offers the certificate. In-app flows are unaffected --
they hold the card in the field for the whole handshake.

## Automatic transport selection

The physical environment is the preference. A connected reader is used
when the platform offers its slot; otherwise iOS can open the built-in
NFC slot. The app does not expose switches for transports that are either
present or absent independently of those switches.

The token extension makes the same decision from the slot that caused
CryptoTokenKit to invoke it. macOS offers only contact slots; iOS can
offer contact or built-in NFC.

On iOS, inserting a card into a connected reader does **not** revoke stored
contactless NFC identities (`Sources/TokenExtension/Token+ReaderMint.swift`
is an intentional no-op): the reader card takes immediate operational
priority while connected, and stored contactless identities remain valid
when the reader is detached.

When several readers contain supported cards, CryptoTokenKit still mints
and keeps one live token for every card. Every live token publishes its
authentication certificate and key. Safari's native client-certificate
sheet selects the identity; RefineID does not rank the cards or add a
second picker.

Safari renders the signed X.509 subject in that sheet, not the CTK item's
`kSecAttrLabel`. Cards issued to the same subject can therefore appear as
duplicate rows. This is intentional: altering the signed certificate
would make it unusable, while cards issued to different people already
carry distinguishable subjects.

## The reader token lifecycle, and why the screen trusts the slot

CryptoTokenKit asks the token extension to mint a reader card's token
once per physical insertion -- the slot transitions empty to valid, and
`ctkd` invokes `createToken`. It does not invoke it again for a card that
was already in the reader when the extension loads, which is what happens
when the app is reinstalled or updated over a card left in the slot. The
slot then reports a valid card the whole time, yet no RefineID token is
ever published for it, and no session activity from the app re-triggers
the mint. On the next real insertion the card mints normally again.
A restart of the user's own `ctkd`, the token watcher launchd starts on
demand, reads the slots afresh and mints such a card without a
re-insertion (observed, not documented by Apple); the release manager's
Mac install does that when a card is in the reader.

Two rules follow from this, and from the card interfaces above.

- **The slot is the source of truth that a card is present; a published
  token is not.** The reader identity screen shows a card when the slot
  reports one, token or no token. When a token exists it names the holder
  from what the token published. When none does -- the reload case above
  -- the holder name is read straight off the card: a contact reader
  reaches it with no PACE and no CAN, so the read costs a SELECT and one
  certificate read. The read waits out the system's own minting window
  first and takes the token if it arrives, so it never contends with a
  mint in progress. Treating "no token" as "no card" is the same mistake
  as treating a card that could not be read as a card that is absent; the
  screen must distinguish present-but-unreadable-yet from absent.

- **RAPP is a consumer of the reader card, never a competitor for it.**
  The remote-serving holder may open the card to prepare it for a waiting
  requester, but only after the card's token has published. Opening the
  card while `ctkd` is still minting takes the card from under the mint,
  the mint's first command goes unanswered, and -- because the mint is
  one-shot -- the card is left with no token until it is physically
  reinserted. Whether a computer is connected, over BLE or the stream
  transport, therefore has no bearing on whether the phone sees its own
  reader card. A reader with a card always takes priority over a RAPP
  connection; it never wipes one, because serving that reader card to the
  computer is a valid case in itself.

An exchange that ends with neither a reply nor an error -- the card's
session no longer reaching it -- is named `exchangeUnanswered`, distinct
from a malformed reply, and the extension retries it once like any lost
link rather than failing the whole insertion on a transient drop.
