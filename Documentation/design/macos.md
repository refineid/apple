# The Mac app

UI text is quoted in its English source form; translations live in
`Sources/App/Localizable.xcstrings`. Shared UI rules are in [ui.md](ui.md),
credential custody in [pin-and-credentials.md](pin-and-credentials.md),
electronic signing and verification in
[electronic-signatures.md](electronic-signatures.md), and post-MVP Remote
Access (RAPP) in [rapp.md](rapp.md).

The Mac app is one window (`StatusView`). It shows whose card can log in and
signs documents with it. There is no Help menu; the app menu holds About and
Settings (when at least one pane is compiled in), and the View menu holds
Demo Mode.

## Scope and macOS MVP architecture

The macOS App Store MVP delivers local contact smart-card reader support
only:

- **Contact card reader only:** Communicates with smart cards in connected
  USB/CCID contact readers via CryptoTokenKit (`RefineIDTokenExtension.appex`).
  Contactless readers (`FEATURE_CONTACTLESS`) are compiled out across all
  macOS configurations (design in
  [contactless-macos.md](../contactless-macos.md)).
- **Browser Web eID:** Embeds `RefineIDSafariExtension.appex` for Safari Web
  eID authentication. Development installs (`install-macos`) also register
  native messaging (`eu.webeid`) for Firefox and Google Chrome.
- **Remote Access (RAPP) compiled out:** `REFINEID_REMOTE_CARD` is off
  across all macOS configurations (`Config/Features.xcconfig`). The Mac
  embeds no RAPP token extension and declares no Bluetooth or Bonjour
  permissions. Post-MVP Mac requester design lives in [rapp.md](rapp.md),
  and platform-neutral decisions live in `RappRequester` (built and tested
  on both platforms).
- **Signature Creation Service (SCS) compiled out:** `FEATURE_SCS` is off
  (no loopback server or `com.apple.security.network.server`; see
  [feature-gates.md](../feature-gates.md)).
- **Document verification UI compiled out:** `FEATURE_DOCUMENT_VERIFICATION`
  is off on macOS MVP; the verifier and `TrustedListStore` remain built and
  tested on macOS because archival signing uses EU Trusted Lists to validate
  timestamp tokens. `Config/RefineID-Store-Info.plist` omits
  `CFBundleDocumentTypes` and `ee.ria.bdoc`, retaining `org.etsi.asic-e` in
  `UTImportedTypeDeclarations` for saving `.asice` containers.
- **Outbound network contract:** Zero listeners; outbound traffic goes only
  through `SigningNetwork` to public IPs for RFC 3161 TSA, OCSP/CRL/AIA, and
  EU Trusted Lists ([network-contract.md](network-contract.md)).
- **Single Info.plist:** `Config/RefineID-Store-Info.plist` across all macOS
  configurations (`CFBundleLocalizations`: `en`, `et`, `fi`, `sv`).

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

The window is sized to its content. In the macOS MVP the title bar has no
toolbar controls (post-MVP remote use adds the toolbar switch described in
[rapp.md](rapp.md)). Top to bottom:

1. **Status row:** Shows the identity line (`"Connect a card reader."` when
   no reader/card is present) and, while a local card is ready, the PIN
   codes key on the right. During signing it shows the active step with a
   spinner (`"Signing document…"`, `"Timestamping…"`). Errors replace the
   step immediately, announce to VoiceOver, and hold `"OK"` as the default
   action (disabling `"Sign…"`) so Return cannot re-sign unread. Completion
   shows `"Signed and saved."` (or count for a pile) briefly before
   returning to the identity row.
2. **Document drop area:** In the MVP (`FEATURE_DOCUMENT_VERIFICATION` off),
   reads `"Drop documents here to sign them."` and appears only while a card
   can sign or documents are queued. When verification is enabled, stays
   visible without a card (`"Drop documents here to sign or verify them."` /
   `"Drop documents here to verify them."`).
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

### Missing system token

A driver replacement can leave a valid card without a token. A successful
PC/SC reset or power down does not establish token publication. Only
[TKTokenWatcher](https://developer.apple.com/documentation/cryptotokenkit/tktokenwatcher)
establishes system availability. After four seconds without a token, the
window attempts one local read in an exclusive CryptoTokenKit session.
It requires one occupied slot, an unclaimed contact card from a recognized
FINEID family, a readable authentication certificate and an activation check.
The local holder enables app operations only. The system login identity
remains unavailable until publication. A failed read leaves the existing
ten-second reinsertion warning in place.

STPA controls for wrong-card use and interference with other clients
include skipping ambiguous slots and using the original
[TKSmartCard](https://developer.apple.com/documentation/cryptotokenkit/tksmartcard)
as the insertion witness. Each operation opens its own card object and
checks the original is still valid. A pending request loses permission
when its recovered selection changes, including between batch documents.
Publication and timeout cancel pending reads before the next command.
A successful read stops the warning timer. A fast swap starts a new wait.
Removal, activation and system publication retire the recovered holder.
Recovery never submits a credential, restarts a service or replays work.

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
  belongs strictly to post-MVP remote use ([rapp.md](rapp.md)).
- **Settings:** The Settings window exists only while at least one pane is
  compiled in (omitted in the macOS MVP).
