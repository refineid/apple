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
- `NSCameraUsageDescription` for on-device scanning of the CAN QR code.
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

On iPhone and iPad, the home screen shows the verified portrait, handwritten
signature when present, holder name and travel fields together. On a wide
display, place the fields beside the portrait. The bottom actions stay
available. There is no second details screen. An identity without travel
data keeps the same centered name heading. Keep the certificate spelling
when separate given names and surname are available, even if the travel
document transliterates them. Only debug builds have a home toolbar item.

Keep the name free of controls. **Remove identity** appears last under
**Card**. Check the source again before removing the identity.

- For a saved NFC identity, return to setup immediately. Unregister the
  token, remove stored certificates and CAN, clear the preview and revoke
  the phone's RAPP pairings (`CardIdentityRemoval` → `CardStateReset`).
  The token extension may retain PIN 1 in volatile memory until iOS
  terminates it. The unregistered token can no longer serve requests.
- For a shared identity, revoke only the pairing that supplied it.
  The identity on the other phone stays intact.
- For a card in an attached reader, omit the button. Removing the card
  ends that identity.

## Reading identity details and images

On iPhone, personal card setup ends at registration. It skips the travel
files and images. Use **Read Identity Card** on home to load them once.
The app caches a verified Finnish personal card preview for that exact
registration. It clears the live copy on backgrounding and can restore
the preview while unlocked. Store it under Application Support with
complete file protection and exclude its directory from backup. App
updates and offloading keep the preview. Deleting the app, replacing
the registration or forgetting the identity discards the
preview. The preview contains no credentials. It cannot authorize card
operations or supply RAPP responses. A missing preview never starts NFC
automatically.

An attached reader can fill the preview when it has a verified CAN for
that insertion. Otherwise, show an optional CAN field on home under the
eligible holder's name. Leave the keyboard closed until the holder taps
the field. Signing and browser authentication remain available.
Use the same secure glass field as personal card setup, including the
reveal control and local QR scanner. Submit on the last digit. When a
reader rejects a manually entered CAN, show **Incorrect CAN.** as a red
footnote directly below the empty glass field. Announce the error and
focus the field for correction. Hide the footnote as typing begins.
Keep a rejected cached number silent. A connection loss has its own message. A single
read includes DG1, DG2 and DG7 if listed. A card without DG7 has no
signature control. Login and signing requests never fetch pictures.

For a named identity, first match the card on the same secure channel.
A registered Finnish personal card on the built-in antenna can use the
full chip serial saved with the exact selected certificate. A different
or incomplete serial stops the request. When that binding is absent,
compare the complete live certificate before selecting the travel application. A standalone passport needs no login
certificate. Local follow-up reads compare EF.SOD with the first read
before requesting image bytes. The app also checks the data group hashes
and matches DG1's machine-readable text before displaying an image.
See [file progress](nfc-reads.md#travel-document-progress).

The [details view](../../Sources/App/TravelDocumentDetails.swift) centers
the portrait, handwritten signature and holder's name. Given names come
first. Uppercase name words use title case on screen. The rows show
nationality and issuer, the card or passport number and expiry date.
Birth date and personal number stay out of the display in every language.
Matching country codes share a row.
Finnish omits a shared FIN row and uses day.month.year dates.

On iPhone Duo, opening the phone places the portrait, signature line and
name in one pane and the document fields in the other. The panes scroll
independently. The outer display uses a single list. Both layouts show
the same document, whether read locally or received over RAPP. Changing
the fold does not authorize another read. See Apple's
[ArrangementView](https://developer.apple.com/documentation/swiftui/arrangementview).

The portrait preview follows Core's eMRTD preview algorithm. Sample the
upper margins, remove paper colour from mixed edge pixels and keep fine
diagonal strands. Discard detached specks only when the margins agree
and the centre is solid foreground. Only the display copy changes. The
signature uses the current text color over a line. Tap or hold either
image for **Copy** and **Save**. Both use the original encoded image from
the selected group, without preview effects. The device-local pasteboard
expires after two minutes. Save suggests the original surname and given
names followed by ` - Portrait` or ` - Signature` and the image extension.

## iPad reader travel data

A [passport alone](ui.md#when-the-document-tells-us-the-task) opens travel
data directly. The reader must recognise a supported Finnish passport.
Ask for its CAN once per uninterrupted insertion. Never try saved
identity-card credentials. Show a single eligible identity card on home.
When several documents qualify, choose a reader slot before entering the CAN.

The [reader view](../../Sources/App/ReaderTravelView.swift) belongs to one
insertion. Dismissal clears input and view state. The live
[reader attachment](pin-and-credentials.md#reader-insertion-controls)
holds the verified CAN and images in RAM while that card remains inserted.
A named view requires the authentication certificate from the same
verified read. Removal cancels pending uses and drops the attachment.
A late result cannot populate a new view, even on a retap in the same slot.
Saving either image requires an explicit export.

## Paired travel reads on iPad

The phone can offer a standalone NFC scan for a passport even when
an organization identity is selected. Only a registered Finnish citizen
card can offer an NFC read for its registered identity. An occupied reader takes
priority. A Finnish passport in the reader offers a standalone scan.
A supported citizen card with a known authentication leaf offers a read
bound to that card. An organization card in the reader offers neither.
The phone checks the selected source before approval, before reading
and before releasing any data.

With no local card, **Card → Travel Document** can use a paired scanner.
A scanner offer does not prove that a document is present. Opening the
task requests the details, portrait and optional signature together in
one RAPP operation. A named identity requires its authentication
certificate fingerprint. The raw machine-readable zone and CAN stay
on the reading device. The result appears on home. Opening the card menu
and returning to the document reuse that result.

An authenticated paired computer with the card-status grant can
request travel fields while the phone is unlocked and active. If the
phone has local access to that document, the request proceeds
automatically. When a tap is needed, the system NFC sheet appears.
If the CAN is missing, the phone shows the requesting device, selected
fields and the local CAN field. The last digit starts the read. Swipe down
to decline.

A USB reader shows progress and a cancel action during the read.
After the network stream confirms delivery of all ten text fields,
an image request can reuse access on the same connection, pairing,
insertion and certificate binding. The phone checks the original
EF.SOD again before releasing the image. Losing the reader or session,
locking the phone, leaving the foreground, cancellation or failure
ends this access. Bluetooth only confirms queueing, so it cannot
establish this reader binding.

[ICAO Doc 9303 Part 5, note j](https://www.icao.int/sites/default/files/publications/DocSeries/9303_p5_cons_en.pdf#page=25)
places a continued TD1 document number and its check digit in the first
optional field. Exclude both from personal-number processing.
Only a Finnish-issued document can supply a Finnish personal number.
Match its birth date, century marker, individual number and check character
under [decree 690/2022, section 2](https://www.finlex.fi/api/media/statute/17253/mainPdf/main.pdf).
Omit an ambiguous or invalid value. A German MRZ country code of `D`
becomes `DEU` for display and transfer.

A session change, a changed card status, a local insertion or cancellation
invalidates a pending request. Closing the document or leaving the foreground
clears the paired result.

## Setting a card up

Keep **Sign**, **Verify** and **Card** in the same order on iPhone and iPad.
The [toolbar](https://developer.apple.com/design/human-interface-guidelines/toolbars)
stays in place when an identity arrives. Each command has a short label
and an SF Symbol. Dim commands that cannot start.

- **Sign** requires a local identity or a current signing offer from the
  paired phone. Keep a required PIN 2 change visible.
- **Verify** opens Files even without a card.
- **Card** opens setup directly on an NFC phone without an identity.
  Ask for the personal CAN or the organization credential. A passport
  opens its details during the same read. Websites start login in the browser.
- With a known identity, **Card** shows centered glass controls.
  **Remote Access** requires a phone that serves cards. **PINs** stays
  on the device holding the card. Offer **Travel Document** only for
  eligible reader choices or a paired scanner. Use the travelling person
  symbol (`figure.walk.suitcase.rolling`, iOS 26). Tap **Card** again to return.
- The plain card symbol breathes when it opens setup or resumes activation.
  Respect Reduce Motion. The label stays **Card**.
- **Activation** names the card type in the navigation title. Keep the
  activation PIN in one glass field and group each new PIN with its
  repeat under a single heading. Show only the groups the card needs.
  The activation button scrolls with the fields above the keyboard.
- **PINs** groups the available change and reset actions in two columns.
  Use the system glass style and mark the selected action as prominent.
  Keep the secure fields in the native form. The action below stays
  disabled until all entries and the card state permit the operation.

On a requester without NFC, center **Pair a phone** above the bar.
An iPhone simulator without an NFC slot labels this action **RAPP (debug)**
so the test route is clear. The iPad simulator keeps the iPad label.
An attached reader takes the place of pairing. Show the insertion prompt
when the reader is empty. A lone passport on its pad opens in place, even
on a phone with built-in NFC. Verification stays available. Enable the
card menu only when it has an action. Removal clears the view. A connected phone can offer a scanner
before it has a document, so opening the travel task starts the read.

The [setup actions](../../Sources/App/SetupActionsView.swift) share a
Liquid Glass background in a bottom safe area bar. The labels stay visible
when the system moves the navigation menu to the side. If the row no longer
fits at the preferred text size, SwiftUI stacks the buttons. On iPhone Duo,
keep the group on one side of an active vertical fold and center it again
when the display opens flat. Use the [system's reserved regions](https://developer.apple.com/documentation/technologyoverviews/preparing-your-app-for-iphone-duo)
and the space the scene gives the view. Keep the iOS 26 deployment target.

For a travel read, the system sheet starts at 0% and points to the top
edge of the iPhone. The first valid contact triggers a tap and click.
Setup opens with “Reading” and 0% complete. After contact the sheet
names a recognised identity card, organization card or passport using the
slot's answer to reset. Unknown documents keep the neutral title. A passport
goes directly to travel progress without starting the identity meter.
The percentage reaches 100% only after the document checks pass.

When the phone recognises a Finnish passport during personal card setup,
it reads travel details in the same NFC session with the entered CAN.
The setup state machine returns home with the document on screen.
On iPhone a standalone read uses the home screen for both the local antenna
and a paired reader. The portrait and optional signature appear with the
name and the document fields. Close a
standalone scan from **Card**. Leaving the app clears the standalone
result and CAN. A passport never creates a
login or signing identity.
An organization PIN cannot enter this path.

While verified passport details are open, the phone can answer a
standalone RAPP request on that same antenna from the original read.
It returns only the selected fields. A missing image needs a new tap
with the local CAN. The phone checks the chip's EF.SOD against the
open passport before fetching the image. Closing or replacing the
document revokes pending access. The CAN stays on the phone.
With no active document, the phone uses the same secure CAN entry as
setup. Completing the six digits authorises the displayed request.

Signing uses the selected reader, NFC or paired phone. Verification needs
no card. Each action opens its own screen and presents Files. Sign accepts
one or more documents for review and explicit signing.
Verify opens Files for one signed document and starts verification on
selection. Canceling the initial picker returns home. Canceling a later
picker preserves the current selection or report.

Setup shows no CAN field
until a flow needs it: authentication prompts for the 6-digit CAN (typed or
read from the card’s QR code) and dismisses as scanning starts; signing
collects documents first, then asks for the CAN beside PIN 2. Once an
identity exists, the regular sections take over.

- **Camera and cancellation.** A scan can start authentication, so a
  result from a closed scanner must never fill the setup field. The
  controller gives each appearance its own identity, checks it after
  [camera permission](https://developer.apple.com/documentation/avfoundation/avcapturedevice/requestaccess(for:completionhandler:))
  returns and accepts at most one result for the current capture. The
  sheet also checks for cancellation before filling the field. Leaving
  the screen revokes queued starts, focus and torch changes before
  requesting a stop. The session queue stops the camera, turns off
  the torch and removes the frame delegate. If the screen reappears
  after an interrupted dismissal, the same queue installs a fresh
  [frame delegate](https://developer.apple.com/documentation/avfoundation/avcapturevideodataoutput/setsamplebufferdelegate(_:queue:))
  so a delayed stop cannot leave the preview without recognition.
- **Personal and organization cards.** Organization cards are enabled across
  macOS and iOS builds (`FEATURE_ORGANIZATION_CARD`; see
  [pin-and-credentials.md](pin-and-credentials.md)). On iOS, Settings
  exposes the Organization Card toggle so NFC setup and signing prompt for
  PIN 1 and PIN 2 respectively. After organization setup, PIN management
  on iPhone uses NFC without a CAN. The selected PIN opens PACE for a
  change and the PUK opens PACE for a reset. The form starts with FINEID
  bounds. The authenticated session checks the card's own limits before
  a change. Switching card families dismisses the previous management
  form. The home screen and an open setup prompt observe one selection.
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
  a number to the activation or recovery form. Back clears the draft
  activation codes and PINs. The setup CAN remains in memory for the
  same pending activation. Changing source, switching card kind or
  backgrounding the app ends that NFC setup. Recovery releases its setup
  number on Back.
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

The opening NFC message includes card placement instructions. iOS controls
the sheet position and may cover the illustration, so guidance must remain
readable inside the sheet. The illustration respects the status bar and
shows the selected personal or organization card without a CAN highlight.
The home action bar fills the bottom of the available area even when
the inactive scene hides the identity during NFC completion.

CryptoTokenKit slot changes wake the waiter immediately. A 100 ms poll
covers missed notifications and the existing 20 second timeout bounds
the wait. Only a valid card in a new session triggers one short click and
a haptic tap. A reused RAPP session never repeats the detection cue.
Setup and RAPP keep separate success and failure sounds.

The session marks the registration field once before requesting the slot.
The mark stays in place through token publication. A pending Safari
signature cannot claim a field opened by the app. A foreground NFC sheet
can temporarily make the scene inactive. Hide identity data then, keep
the current antenna read alive and check its registration again before
display. Backgrounding or leaving that identity cancels the read.

Use one status line and leave one empty line above the progress row.
Every app-owned NFC operation shows a single percentage below the status.
Development builds use the space for received bytes and elapsed seconds
from the opening of the sheet. These are local measurements of the current field.
See [NFC diagnostics](../process/nfc-signing-diagnostics.md).

For local Safari client certificates the system opens its own NFC field.
The [registration API](https://developer.apple.com/documentation/cryptotokenkit/tksmartcardtokenregistrationmanager/registersmartcard(tokenid:promptmessage:))
takes a fixed placement message. Only an app that opens its own
[NFC session](https://developer.apple.com/documentation/cryptotokenkit/tksmartcardslotnfcsession)
can update its message during the read.

Other card reads show the hold instruction after detection. PIN and PUK
operations keep their title visible. The opening message includes **0 %**, including
when a document read starts or a paired computer reuses a warm field.
A new tap starts its own count. **100 %** requires a successful operation.
For travel documents see [file progress](nfc-reads.md#travel-document-progress).

For other operations each completed step below contributes an equal
share. Within the channel step the four PACE exchanges count as each
finishes. A FINEID certificate advances its step by the fraction of its
declared DER length received. Repeated reads cannot advance the same
fraction twice. A batch advances its final step for each recorded
signature. Progress can pause or jump when the total length is unknown.
The meter sends no card commands and makes no time estimates.

| Operation | Name | Steps |
|---|---|---|
| Identity card setup | `"Reading Identity Card"` | card found, secure channel, certificate, stored, registered |
| Browser authentication for a computer | `"Authenticating"` | card found, secure channel, certificate, PIN, signature |
| Signature with PIN 2, local or for a computer | `"Signing"` | card found, secure channel, certificate, PIN, signature |
| Certificate read / counters / activation state | `"Reading Identity Card"` | card found, secure channel, certificate |
| Activation | `"Activating Card"` | card found, secure channel, PIN |
| PIN change | `"Changing PIN 1"`, `"Changing PIN 2"` | card found, secure channel, PIN |
| PUK reset | `"Resetting PIN 1"`, `"Resetting PIN 2"` | card found, secure channel, PIN |

- **Errors & security delay:** An error message replaces the progress
  row on failure. During a security delay, show the countdown beside
  the percentage.
- **Warm field:** Between RAPP operations the sheet keeps the last meter
  until the next operation draws its own ([rapp.md](rapp.md)).

## NFC setup reads

On a recognized Finnish personal card, setup opens CAN-PACE and reads
the serial from TokenInfo. For an existing bound registration, try direct
EF.CardAccess selection and short file addressing for TokenInfo. Fall back
to explicit file selection on an unsupported address. A complete match
can retain the existing token, selected credential and preview in
[nine replies](nfc-reads.md#recognizing-a-registered-card) on the
measured card. Displaying the saved identity needs no tap. Recognition never approves
a new registration. A missing token, a restricted signing record or recovery
requires the full path. A new card needs its own certificate.

For full setup, collect both PIN status and change records, read the
authentication leaf and apply the activation scheme selected by its date.
The serial, certificate and observations must come from the same channel.
An unknown profile keeps the certificate-first path. The app keeps the issuer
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
On repeat setup, check the live authentication certificate, chip serial,
activation and PIN 2 readiness. Reuse an unexpired qualified signing
certificate only for the same serial and identical authentication DER.
The antenna answer alone identifies a model. A blocked or uncertain PIN 2
withholds the signing leaf even for a matching registration. A saved
issuer must directly issue the live authentication leaf to fill an
issuer cache miss. As with the existing antenna registration, this assumes
the qualified key stays with that chip and authentication certificate.
If only the signing key is replaced, forget the identity and set it up
again. Signature verification still checks the selected key.

A matching issuer in the process cache saves one file read. Setup leaves
the optional root to document signing, which fetches it on a cache miss
before authorizing the signature. A card root supplies chain material only.
The trusted list still determines signer trust. A missing issuer or a
card without a root file saves no root payload. Organization setup already
omits the root.

An initial protected FINEID certificate read requests up to 223 bytes from offset
zero. The DER header bounds the final read. A 1,066-byte certificate
takes five reads and a 1,122-byte certificate takes six. A size refusal
limits the rest of the file to 128-byte chunks. Plain reads, unframed
files and the first read of other DER objects keep the 128-byte limit.
A bound preview can use [one exact extended certificate read](nfc-reads.md#short-and-extended-certificate-reads)
on a recognized Finnish personal card when its registration lacks a
bounded serial. An existing serial mismatch ends the request. Image
transfers have [separate limits](nfc-reads.md#contact-reader-after-login-discovery).

In development builds, each NFC exchange records its existing redacted
diagnostic line in memory. A phase message or the end of the hold flushes
pending lines to the shared Keychain item. This keeps a Keychain read and
rewrite out of each exchange. Release builds omit the trace.

## Activation screen and Settings

A newly identified unactivated card opens activation automatically.
If another operation is open, wait until home is available. Open
automatically only once for a given reader insertion.
Use the custom Back button to return home. The edge swipe is disabled
to protect a partially filled form. **Card** opens a fresh form for the
same [pending activation](document-sources.md#activation-on-iphone-and-ipad).
**Verify** remains available. Signing and PIN management stay unavailable.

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
To verify personal mode, turn Organization Card off and tap **Card**
in RefineID. Check for an empty CAN field without entering any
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
