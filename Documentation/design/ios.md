# iPhone and iPad

Product scope, configuration, and UI design for RefineID on iOS and iPadOS.
Shared UI rules are in [ui.md](ui.md), credential custody in
[pin-and-credentials.md](pin-and-credentials.md), electronic signing and
verification in [electronic-signatures.md](electronic-signatures.md), and
Remote Access (RAPP) in [rapp.md](rapp.md).

## Product scope and device roles

- **Universal build (`TARGETED_DEVICE_FAMILY = 1,2`):** One universal iOS/iPadOS
  binary (`Version.xcconfig`, iOS/iPadOS 26.0 floor). Near-field availability
  is detected at runtime via `TKSmartCardSlotManager.isNFCSupported()`, never
  at compile time, because iPadOS imports `CoreNFC` on hardware with no NFC
  antenna ([card-transports.md](../card-transports.md)).
- **iPhone (lead product):** Supports built-in NFC and attached USB-C /
  Lightning CCID readers for CryptoTokenKit authentication, Safari Web eID
  (`RefineIDSafariExtension.appex`), card activation, PIN management,
  qualified document signing (PAdES/XAdES-B-LTA with visible PDF stamps and
  configurable TSA), signed document verification, and RAPP custodian
  serving.
- **iPad:** Supports attached USB-C CCID readers, Safari Web eID, card
  activation, PIN management, document signing, document verification, and
  RAPP **requester** role only (stream-only, never serves a card or shows a
  pairing code; see [rapp.md](rapp.md)).

## Application configuration

All iOS/iPadOS build configurations share one Info.plist:
`Config/RefineID-iOS-Info.plist`. It declares:

- `CFBundleLocalizations`: `en`, `et`, `fi`, `sv`.
- `NFCReaderUsageDescription` and
  `com.apple.developer.nfc.readersession.iso7816.select-identifiers` (FINEID
  personal + organization AIDs, EstEID AIDs, ICAO eMRTD LDS) for PACE and
  card communication.
- `NSCameraUsageDescription` for on-device CAN OCR recognition.
- `CFBundleURLTypes`: `refineid` URL scheme (`fi.refineid.ReFineID.web-eid`)
  bridging Safari Web eID (`RefineIDSafariExtension.appex` +
  `IOSWebEidCoordinator.swift`).
- `CFBundleDocumentTypes` and `UTImportedTypeDeclarations`: Viewer roles
  (`LSSupportsOpeningDocumentsInPlace = false`) for `com.adobe.pdf`,
  `org.etsi.asic-e` (`.asice`, `.sce`), and `ee.ria.bdoc` (`.bdoc`).
- `UIApplicationShortcutItems`: Home Screen quick action for Demo Mode
  (`fi.refineid.shortcut.demonstration`).
- `NSBonjourServices` (`_refineid-stream._tcp`),
  `NSLocalNetworkUsageDescription`, `NSBluetoothAlwaysUsageDescription`, and
  `UIBackgroundModes` (`bluetooth-peripheral`) for RAPP ([rapp.md](rapp.md)).
- Outbound ATS (`NSAllowsArbitraryLoads` + `timestamp.sectigo.com`
  exception; see [network-contract.md](network-contract.md)).

## The identity row

The main screen's "Identity" section shows the holder as one row: the
`person` symbol, then the holder's name. The row opens no other page.

- **Identity on the phone.** The row ends in a red `minus.circle` button,
  "Remove identity from phone". It removes the identity at once, with no
  confirmation, and setup returns. Removing the identity unregisters the
  card's token, deletes stored certificates (`PrimeStore`), and revokes the
  phone's RAPP pairings (`CardIdentityRemoval` → `CardStateReset`). The
  stored CAN is removed too. Setup starts with an empty entry. The
  token extension may keep PIN 1 in volatile memory until iOS terminates
  it; with no token registered that memory serves nothing.
- **Card in an attached reader.** Each card in the reader has the same row
  with no remove button; the name comes directly from the reader card.

The identity row never reads or displays the holder's photo.

## Reading identity images

Tap a holder name to open the identity. A travel-capable card in a
reader stays bound to its insertion. For a registered citizen card on
iPhone, tap the contactless symbol on the portrait outline to start NFC.
A card without a travel application shows only the name. Setup, web
login and signing never start this read.

On a named read the live authentication certificate must equal the
selected leaf on the same secure channel before the app selects the
travel application. A replacement cannot contribute a portrait, even
if the holder names match. An independent passport read requires no
login certificate. See [file progress](nfc-reads.md#travel-document-progress).

Tap or hold a decoded portrait or signature to copy just its pixels.
The device-local pasteboard expires the copy after two minutes. On
Mac, the app clears it only if the pasteboard is unchanged and the app
is still running. Save exports the selected original encoded image.

## iPad reader travel data

A [passport alone](ui.md#when-the-document-tells-us-the-task) opens travel
data directly. The reader must recognise a supported Finnish passport.
Use a fresh CAN for it. Never try saved identity-card credentials. A
travel-capable identity card keeps the card menu. When several documents
qualify, choose a reader slot before entering the CAN.

The [reader view](../../Sources/App/ReaderTravelView.swift) belongs to one
insertion. Removing or replacing the document or leaving the view clears
input and results. The same applies when the app becomes inactive. A late
result cannot populate a new view, even on a retap in the same slot.
Travel data may include a portrait and signature image. Saving either
requires an explicit export.

## Paired travel reads on iPad

With no local card, open **Travel Document** in the toolbar when the
paired device offers a scanner. Choose **Scan** to request the holder's
name, document number, portrait and optional signature. A tap on an
existing remote identity instead opens a sheet for images only. The
request includes that identity's authentication certificate fingerprint.

The device holding the document names the requester and shows the
fields before seeking approval for this read. It checks the document
locally and keeps the CAN. A session change, a changed card status,
a local insertion or cancellation invalidates the request. The iPad
displays the fields together once the response and images validate.
Closing the sheet or leaving the foreground clears them.

## Setting a card up

On an iPhone with NFC, a fresh install offers "Sign document",
"Verify document", and "Log in to website" in that order.
The **…** menu opens Travel Document both here and after setup.
Signing and logging in read the card over NFC. Verification needs no card. Sign opens Files for one or more
documents and then shows the selection for review and explicit signing.
Verify opens Files for one signed document and starts verification on
selection. Canceling the initial picker returns home. Canceling a later
picker preserves the current selection or report.

Setup shows no CAN field
until a flow needs it: authentication prompts for the 6-digit CAN (typed or
scanned via on-device camera OCR) and dismisses as scanning starts; signing
collects documents first, then asks for the CAN beside PIN 2. Once an
identity exists, the regular sections take over.

- **Personal and organization cards.** Organization cards are enabled across
  macOS and iOS builds (`FEATURE_ORGANIZATION_CARD`; see
  [pin-and-credentials.md](pin-and-credentials.md)). On iOS, Settings
  exposes the Organization Card toggle so NFC setup and signing prompt for
  PIN 1 and PIN 2 respectively. After organization setup, PIN management
  on iPhone uses NFC without a CAN. The selected PIN opens PACE for a
  change and the PUK opens PACE for a reset. The form starts with FINEID
  bounds. The authenticated session checks the card's own limits before
  a change. Switching card families dismisses the previous management
  form. The home screen and an open login prompt observe one selection.
  They refresh on return to the app and when Settings delivers a later
  write through [key-value observation](https://developer.apple.com/documentation/foundation/userdefaults/didchangenotification).
  Changing the selection discards the previous input and scanner. Personal
  setup shows the highlighted CAN and offers the camera. Organization setup
  shows a generic chip card labeled in the app language and asks for PIN 1.
  Its drawing takes the shape, chip and arrow from the
  [DVV spare card on page 5](https://dvv.fi/documents/16079645/17326042/DVV%20Varmennepalveluhinnasto%202026.pdf/402d4c8d-34ca-bc6f-24df-11978f01e365?t=1773154017694#page=5)
  and omits the issuer and serial. The empty field and VoiceOver use the
  same credential name. Only the kind shown at entry can start the hold.
  The prompt clears its text and passes one `CardPriming.SetupEntry`
  containing either a validated CAN or a PIN 1 entry. A change of card
  kind invalidates the submission. Only the personal case can provide
  a number to the activation or recovery form. Dismissing that form
  releases its setup number.
- **Card access number (CAN).** Personal setup binds the number to the
  chip identified on the secure channel. After upgrading from an unbound
  credential, repeat setup once. See [CAN custody](pin-and-credentials.md#card-access-number-can-and-card-families).
- **Interrupted setup.** A missed card, busy reader, lost connection, or
  timed-out exchange keeps setup running with the entered CAN in memory
  (ending each field before starting the next) until registration succeeds
  or the holder cancels. Personal setup uses the extended response budget
  from the first attempt. A card rejecting the CAN clears it and reopens CAN
  entry. Reopening after cancellation starts with an empty field.

## The NFC sheet

The iPhone shows where to place the card before detection. Setup keeps
the picture and placement text above the sheet. The active setup supplies
the card kind. A PIN 1 hold keeps the organization card drawing from
the entry screen. A CAN hold shows the personal card without the CAN
highlight. Other card operations put the instruction on the sheet itself.

CryptoTokenKit slot changes wake the waiter immediately. A 100 ms poll
covers missed notifications and the existing 20 second timeout bounds
the wait. Only a valid card in a new session triggers one short click and
a haptic tap. A reused RAPP session never repeats the detection cue.
Setup and RAPP keep separate success and failure sounds.

The session marks the registration field once before requesting the slot.
The mark stays in place through token publication so the extension can
observe setup approval before the app releases the card.

Use one status line and leave one empty line above the progress row.
A second status line can hide the dots on the system sheet. Card reads
show the hold instruction after detection. PIN and PUK operations keep
their title visible. Markers turn blue as each step starts and red on
failure.

| Operation | Name | Steps |
|---|---|---|
| First setup | `"Reading Identity Card"` | card found, secure channel, certificate, stored, registered |
| Browser authentication for a computer | `"Authenticating"` | card found, secure channel, certificate, PIN, signature |
| Signature with PIN 2, local or for a computer | `"Signing"` | card found, secure channel, certificate, PIN, signature |
| Certificate read / counters / activation state | `"Reading Identity Card"` | card found, secure channel, certificate |
| Activation | `"Activating Card"` | card found, secure channel, PIN |
| PIN change | `"Changing PIN 1"`, `"Changing PIN 2"` | card found, secure channel, PIN |
| PUK reset | `"Resetting PIN 1"`, `"Resetting PIN 2"` | card found, secure channel, PIN |

- **Errors & security delay:** A failed step turns red (replaced by the
  error sentence where one exists); anti-tamper delay seconds follow the
  markers on the same row during setup.
- **Warm field:** Between RAPP operations the sheet keeps the last meter
  until the next operation draws its own ([rapp.md](rapp.md)).

## NFC setup reads

Personal setup opens PACE, reads the authentication leaf, checks live
activation and usability, and binds the card serials. It keeps the issuer
for the system token. It reads no qualified certificate. A known usable
PIN 2 lets a paired device check the signing certificate when the holder
selects a document. Local signing reads the qualified certificate in its
signing session. Both paths check trust before authorizing a signature.

The [NFC exchange timeline](nfc-reads.md#display-recognition-and-authorization)
distinguishes saved display, a read-only match and a new registration.
On a supported citizen card setup requests the serial window first.
With both PINs above the low-attempt threshold, the PUK remains unknown
until a status or recovery request. It must never appear as healthy
merely because setup succeeded.

An organization card needs PIN-based PACE. Its registration retains the
signing leaf for discovery because an extra PIN-free read is impossible.

A matching issuer in the process cache saves one file read. Setup leaves
the optional root to document signing, which fetches it on a cache miss
before authorizing the signature. A card root supplies chain material only.
The trusted list still determines signer trust. A missing issuer or a
card without a root file saves no root payload. Organization setup already
omits the root.

A protected FINEID certificate read requests up to 223 bytes from offset
zero. The DER header bounds the final read. A 1,066-byte certificate
takes five reads and a 1,122-byte certificate takes six. A size refusal
limits the rest of the file to 128-byte chunks. Plain reads, unframed
files and the first read of other DER objects keep the 128-byte limit.
See [the NFC exchange guide](nfc-reads.md)
for the commands, measurements and cache lifetimes.

In development builds, each NFC exchange records its existing redacted
diagnostic line in memory. A phase message or the end of the hold flushes
pending lines to the shared Keychain item. This keeps a Keychain read and
rewrite out of each exchange. Release builds omit the trace.

## Activation screen and Settings

- **Activation navigation:** Activation is exited only through the custom
  bar back button (the system back button and edge swipe are disabled so a
  scroll gesture cannot dismiss half-entered codes).

### Settings on iPhone

iOS adds the RefineID Settings heading above the three groups in
[`Root.plist`](../../Sources/Settings.bundle/Root.plist).

| Group | Setting |
|---|---|
| Qualified Time Stamping Authority | Defaults to `timestamp.sectigo.com/qualified`. A bare address uses HTTP. An explicit `https://` stays HTTPS. |
| Card | Organization Card selects PIN 1 for organization card setup. With the switch off, personal card setup asks for the CAN. |
| Signature | Stamp document adds a visible stamp to signed PDFs. The Finnish labels are “Allekirjoitus” and “Leima asiakirjaan”. |

After an in-place development update, Settings can keep showing old
labels and a switch position that disagrees with the saved preference.
If that happens, close Settings from the app switcher and reopen
Settings → Apps → RefineID. Check the labels before changing the switch.
To verify personal mode, turn Organization Card off and open Log in to
website in RefineID. Check for an empty CAN field without entering any
digits or presenting a card.

## Electronic signatures and Remote Access

- **Document signing & verification:** Export-after-signing, best signature
  time naming, `SignatureLevelPolicy`, PDF advice stamps, EU Trusted Lists,
  and the Verify screen card/row layout (including `.p7m`/`.p7s` CAdES,
  plain-language `"Long-term validity"`, `"Changed after signing"`, and
  archive-row visibility) are specified in
  [electronic-signatures.md](electronic-signatures.md).
- **Remote Access (RAPP):** `WarmNearField`, `RappReaderSessionHolder`,
  multi-session TCP/BLE serving, background lifecycle, PIN prompts, locked
  phone (`CustodianUnlockGate`), private card-departure signaling, and
  30-day idle expiry are specified in [rapp.md](rapp.md).
