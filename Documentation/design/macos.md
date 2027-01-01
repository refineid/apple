# The Mac app

UI text is quoted in its English source form; translations live in
`Sources/App/Localizable.xcstrings`. Shared UI rules are in [ui.md](ui.md),
credential custody in [pin-and-credentials.md](pin-and-credentials.md),
electronic signing and verification in
[electronic-signatures.md](electronic-signatures.md), and Remote
Access (RAPP) in [rapp.md](rapp.md).

The main window shows the identity available for login and the document
actions the selected card supports.

The identity line, the document list, and the notices use the same
Liquid Glass panel. The key is a separate panel of that same height,
with the symbol centred and room around it. Sign uses the prominent
glass button. The window's ready spacing keeps the identity and the key
apart.

## Mac features

- **Local card readers** support both contact and [contactless](../contactless-macos.md)
  cards through CryptoTokenKit.
- **Browser Web eID:** Embeds `RefineIDSafariExtension.appex` for Safari Web
  eID authentication. Development installs (`install-macos`) also register
  native messaging (`eu.webeid`) for Firefox and Google Chrome.
- **Remote Access** connects to a paired phone using [RAPP](rapp.md).
  The app embeds a separate persistent token driver for the phone.
- **Signature Creation Service** is off by default. Choose RefineID → Settings
  and turn on Signature Creation Service to accept local signing requests.
  This choice is independent of Remote Access.
- **Document verification UI compiled out:** `FEATURE_DOCUMENT_VERIFICATION`
  is off on macOS; the verifier and `TrustedListStore` remain built and
  tested on macOS because archival signing uses EU Trusted Lists to validate
  timestamp tokens. `Config/RefineID-Store-Info.plist` omits
  `CFBundleDocumentTypes` and `ee.ria.bdoc`, retaining `org.etsi.asic-e` in
  `UTImportedTypeDeclarations` for saving `.asice` containers.
- The [network contract](network-contract.md) covers outbound signing
  traffic, phone discovery and the local SCS listener.
- **Single Info.plist:** `Config/RefineID-Store-Info.plist` across all macOS
  configurations (`CFBundleLocalizations`: `en`, `et`, `fi`, `sv`).

## Travel documents

Demo Mode hides physical reader prompts and disables the travel menu.
Leaving Demo Mode restores the current reader inventory.

The menu and reader tabs exclude recognized organization cards. A passport
in a second slot remains available. Unrecognized documents still allow a
manual read without trying stored access numbers.

**View → Travel Document** uses the selected local reader. With no
local card it can request a [standalone scan](ios.md#paired-travel-reads-on-ipad)
from the paired phone, even alongside an organization identity.
The command is disabled when neither source is available. A local CAN
field requires a live card in that Mac's reader. A paired read always
leaves CAN entry on the device holding the card. Disconnecting never
changes a paired read into a local one.
A paired name in the main window opens travel details only when the
phone offers a read bound to that exact authentication certificate.
The name never opens a standalone scan.
Opening the window or sheet requests the text once from that scanner.
Images load only when selected. A scanner change or leaving the
foreground closes the remote view. Open it again to make a new request.

To offer a Finnish passport on a reader, open **Travel Document**,
select the passport and choose **Passport reader → Offer to…**. Select
a paired requester, or choose **Pair** and enter the displayed code on
the requesting device. This pairing has separate storage from the Mac's
own Remote Access pairing. Use **Forget** in the same menu to remove it.

The [passport reader](../../Sources/App/MacTravelServer.swift) accepts
standalone travel requests over the local network from that one peer.
If the selected insertion has no local CAN, the prompt names the device
and fields. The last digit starts the read. Further requests during that
insertion use the [CAN in memory](pin-and-credentials.md#reader-insertion-controls).
The Mac reads the selected document again and releases only the approved fields. Credential operations and
requests bound to a login certificate are refused. **Stop**, switching
or removing the passport, hiding or closing the window, or deactivating
the app ends the offer. Opening the window again leaves sharing off.

## Browser Web eID authentication

- **Safari:** Embedded `RefineIDSafariExtension.appex`
  (`SafariWebExtensionHandler.swift`) relays Web eID requests through the
  app-group bridge (`group.fi.refineid.RefineID`) to the app's consent flow.
- **Firefox and Chrome (development installs):** `install-macos` registers
  the `eu.webeid` native messaging host (preserving existing third-party
  registrations on conflict). The native host verifies the launch argument
  and calling browser code signature before sending the version handshake,
  forwarding the validated origin and challenge over the App Group bridge
  (waking the GUI app if needed) for holder consent and signing.
- **STPA controls:** Following `refineid/core`'s
  [stpa-rapp.md](https://github.com/refineid/core/blob/main/Documentation/security/stpa-rapp.md#losses)
  (H-1 stale/substituted request, H-2 duplicate delivery, H-5 silent
  failure), each request/response pair binds one generated nonce with a
  deadline; the app checks cancellation and expiry before touching the card
  and aborts active prompts on browser disconnect.

## The window (`StatusView`)

With no local card present, the key at the right end of the identity row
controls Remote Access. Turning it on with no pairing shows the code field
on that row. While a submitted code is in flight, the field keeps the
boxes and shows `Connecting to the phone.` with a progress indicator
after that sentence.
Inserting a local card suspends phone use and replaces the switch with
the PIN Codes key until removal.

1. **Status row:** The identity line gives
   [one instruction at a time](ui.md#one-instruction-at-a-time).
   The [PIN Codes key](ui.md#show-actions-only-when-they-apply) appears
   on the right for a local card. Remote Access returns when the card is removed.
   During signing the row shows the active step
   (`"Signing document…"`, `"Timestamping…"`) with a progress indicator
   after the sentence. The same order holds while the row connects to a
   paired phone. Errors replace the
   step immediately, announce to VoiceOver, and hold `"OK"` as the default
   action (disabling `"Sign…"`) so Return cannot re-sign unread. Completion
   shows `"Signed and saved."` (or count for a pile) briefly before
   returning to the identity row.
2. **Document drop area:** [Name only the available actions](ui.md#document-signing).
   Without a card, show “Drop documents here to verify them.” when
   `FEATURE_DOCUMENT_VERIFICATION` is enabled. Otherwise hide the empty
   drop area. With signing available, invite signing and include verification
   if enabled. Keep selected documents listed when the card is removed.
3. **Signing configuration:** Format selector (`PDF` / `ASiC-E`) and PIN 2
   entry, shown only while a card can sign or signing is in flight.
4. **Button bar:** Appears only once at least one document is listed:
   default `"Sign…"` while a card can sign (preceded by `"Verify…"` when
   `FEATURE_DOCUMENT_VERIFICATION` is enabled).

A card awaiting activation replaces sections 1–4 with the activation form
(sole task in the window). When `FEATURE_CONTACTLESS` is enabled, a
contactless personal card needing its CAN replaces them with the six-box CAN
entry.

## The identity line (local cards)

`IdentityLine.derive` picks the status line from `RequesterFacts` (for
remote-card rows, see [rapp.md](rapp.md)):

| Local card state | Line |
|---|---|
| No reader connected | `"Connect a card reader."` (MVP) |
| Empty reader connected | `"Insert the card into the reader."` |
| Card inserted, token pending | `"Reading information…"` |
| Card ready | `*HOLDER NAME*` (cert CN without identifier; organization appended after `, ` when present) |
| Local certificate recovered without a token | Holder name and a reminder to reinsert for system login |
| Card inserted, no usable identity after timeout | `"Remove the card from the reader for a moment."` (orange) |
| Dual-interface reader sees card only via antenna (contactless off) | `"Push the card fully into the reader's contact slot."` (orange) |

A saved CAN can belong to a different card. Start each reader prompt
with empty, neutral boxes. After the requested retap, show “Reading
the card…” until the reader answers. Keep the lift and return instructions
only while the holder needs to act.

### Missing system token

If a card stays present without a system token for four seconds, the app
tries one direct read of an eligible contact card. A successful read
restores local operations. System login still requires token publication.
See [Local card recovery on macOS](macos-card-recovery.md) for the hardware
results, safety controls and regression checks.

### Two or more cards

Each published local card gets its own row sorted in Finnish collation (`å`,
`ä`, `ö` after `z`; ties keep reader slot order). Once two or more cards are
present, rows become radio buttons (`CardChoiceList`) with none initially
selected: signing, stamp reads, and PIN codes stay disabled until the holder
picks one (`CardSelection`, `ReaderTarget`). Choosing another card clears
typed PIN 2 and closes the PIN codes window; removing the chosen card clears
the choice with no automatic fallback. Safari always lists every published
identity regardless of the window selection.

## The PIN codes window

`PinCodesWindow` (`CardManagementView`) shows attempts left and PIN 1 /
PIN 2 change and PUK reset forms for the active local card. It opens from
the PIN codes key, and opens automatically once per insertion when any code
is below the retry floor (1 attempt left, turning the two keys red with
`"RefineID does not use PIN 1 on the last attempt."` / `"Reset PIN 1 with
the PUK, or use other software."`). A blocked PUK keeps reset forms open so
the card answers for itself. The `"Attempts left:"` footer shows only
counters below full. The window is not restored across launches and closes
when the card leaves, selection changes, or activation takes over.

## The PIN sheet after a refusal

Because the system PIN sheet is the only UI during a Safari login, every
token-extension refusal reports a failed authentication so the sheet
reappears: wrong PIN, previously refused PIN, retry floor at 1 try left, and
blocked PIN alike. A refusal is never reported as cancellation.

Refusing a PIN clears only the token's held PIN memory and keeps the token
live (CryptoTokenKit mints a reader card once per insertion, so tearing down
the token would force unplugging/reinserting the card). Only a PACE failure
terminates the token.

## Document signing, verification, and Settings

- **Document signing & verification:** PAdES/XAdES-B-LTA pipeline,
  `SignatureLevelPolicy`, save-after-sign and immediate discard on Cancel,
  best signature time naming, PDF stamps, and the post-MVP Mac verification
  sheet (`VerifyQueuedDocumentsView`) are specified in
  [electronic-signatures.md](electronic-signatures.md).
- **Running without the window:** A local card needs no running app—CTK
  serves it directly and registers no login item. Dock/login-item lifecycle
  belongs strictly to remote use ([rapp.md](rapp.md)).
- **Settings:** Command-comma opens the signing service switch.
