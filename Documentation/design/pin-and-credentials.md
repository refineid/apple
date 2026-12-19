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

## Retry floors and PUK handling

- **Hardware source of truth.** Under FINEID S1 v4.0 section 2.1, the physical
  smart card's internal security environment maintains the authoritative retry
  counters. Software never fakes or predicts retry exhaustion locally.
- **Safety floors.** A command that could spend a verification attempt (VERIFY)
  is refused locally when the counter is at 1 try remaining (the last attempt) or
  unreadable, protecting the cardholder from accidentally locking any card while
  still allowing a retry on 3-try cards (such as Estonian eID).
- **Blocked PINs and PUK submission.** At 0 tries remaining (blocked), the
  command is sent to the card so the card answers truthfully for itself (and
  spends nothing); software cannot know whether the code in the holder's hand
  is a PUK or an activation code, so it must not pre-emptively close a recovery
  the card would allow. On PACE channels floored on `MSE:Set AT`, `69 83` is
  itself the answer, while `63 C0` continues to the card.
- **Desktop NFC (PC/SC contactless) PIN management.** On macOS dual-interface
  and contactless PC/SC readers (such as ACS ACR1581), citizen cards and
  EstEID 2025 open CAN-PACE via `ContactlessInspection` and
  `ContactlessPinManagement`, enforcing the card's retry floor and PIN length
  bounds before any credential-bearing APDU and resetting the contactless slot
  (`SlotCardReset.resetCard`) on exit. Organizational cards (Idemia Cosmo X /
  FINEID S1 v5.0) have no CAN; `OrganizationPinManagement` runs `PACE(PUK)`
  with new-only `RESET RETRY COUNTER` (`DF.ESIGN` for PIN 2) and
  `PACE(PIN1)`/`PACE(PIN2)` with `PresentAgain` `CHANGE REFERENCE DATA`.

## Card Access Number (CAN) and card families

- **Holder-visible access number.** The Card Access Number (CAN) is printed on
  the physical card. On iOS, the camera scanner reads it via OCR so the user
  does not have to type it manually, with manual typing entry always available.
- **Retention and keychain accessibility.** Once PACE establishes a secure
  messaging channel with the CAN, `CardCredentialStore` stores it in the
  shared keychain group `fi.refineid.ReFineID` under service
  `fi.refineid.credentials` (account `can`), even if the card is awaiting
  activation. Items use `AfterFirstUnlockThisDeviceOnly`, non-synchronizable,
  with **no** `SecAccessControl` biometric gate because `TokenExtension`
  reads them during background Safari requests where no UI is available for a
  biometric prompt. Writes update-or-add (handling `errSecDuplicateItem`),
  and `delete` never sets `kSecUseAuthenticationUISkip` (skipping UI lets
  protected items survive deletion and causes duplicate-item errors).
- **Candidate management and PACE refusal.** A contactless card reveals no
  chip serial or identifier before PACE, so software cannot determine which card
  is present on the antenna prior to establishing secure messaging. When a card
  is tapped, the driver tries candidate numbers (the unbound CAN in keychain
  service `fi.refineid.credentials` / account `can`, plus any per-card candidate
  managed by `CardCanOffer` on macOS). If PACE rejects the offered number, all
  candidate numbers in memory and keychain are wiped immediately
  (`CardCredentialStore.forgetEveryCardAccessNumber`) to stop repeated failed
  attempts from locking the card.
- **Activation guard.** A stored CAN does not mean a published identity. Storing
  the CAN allows re-trying PACE across NFC reconnects during setup and
  activation without re-prompting. However, authentication certificates,
  registered identities, and TokenExtension / Safari token publication remain
  strictly withheld until activation succeeds; an unactivated card is never
  offered to a browser or over RAPP.
- **Personal cards only.** Organization cards (FINEID Organization Card,
  AIDs `A0000000181002030000000000000000` and `A000000018434D00`) are
  explicitly gated off in all builds (`FEATURE_ORGANIZATION_CARD`). Both the
  app and `TokenExtension` compile `OrganizationCardSupport` under this
  single flag so targets cannot disagree; any previously stored organization
  settings/primes are left untouched and never reinterpreted as personal.
  *(Known RAPP limitation: `read_identity` in RAPP v26.11.8 §9.1 carries no
  `card_kind` field, so an Apple requester cannot reliably distinguish a
  remote organization card served by a non-Apple custodian; an Apple
  custodian never serves one while gated off.)*
