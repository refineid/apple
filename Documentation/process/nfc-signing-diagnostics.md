# NFC signing diagnostics

The token extension retains one powered field per hold. PACE keys and secure
messaging counters never cross field loss. A replacement field establishes PACE
again. Registration and ordinary discovery stay passive. With a pending
signature or a live PIN 1 authorization, a personal card can prepare its
CAN channel before the system calls sign. Token creation waits up to 1.5
seconds for that same worker. Signing claims its result and still checks
the live card and authorization before any PIN command. An unclaimed
discovery hold expires promptly. Organization cards never use this CAN path.

Run `Scripts/test.py nfc-signing` for the deterministic retained-field and PACE
suite. The tests cover slot loss during early and sign-triggered preparation,
waiter notification before transport completion, exactly-once cleanup, late
worker completion, fresh preparation on replacement, stale timers, and rejection
of commands from an invalidated active lease. They do not simulate Apple's NFC
sheet, radio, Safari, or CryptoTokenKit scheduling.

Setup holds (`CardPriming`) stamp their own phases into the same development
trace with elapsed milliseconds from the hold's start:
`priming-session-acquired` (or `-failed`), `priming-pace-begin`, `-done` or
`-timed-out`, `priming-secured-read-done`, `priming-stored`, and
`priming-registered` (or `-register-failed`); a failed read stamps
`priming-read-failed`. The phases name discovery and session acquisition,
PACE, the certificate and metadata reads behind it, the local store, and
registration. A scan that stays at zero with no valid slot has not yet
reached the secure channel. Check the stage markers to distinguish
waiting for a card from an interrupted read.

### Measure one NFC field

Open Diagnostics after the task. In development builds the extension trace
includes `nfc-app` when an app-owned field ends and `nfc-token` when a token
sign call returns or throws. The latter is a snapshot for that token. Do
not add together multiple snapshots of one field.

- `received` counts bytes returned by CryptoTokenKit, including response
  framing and status. `replies` counts the returned responses. Missing or
  late replies contribute nothing. No outgoing length is measured here.
- `ms` measures elapsed time from slot opening in the app or token
  creation in the extension. It includes local work and unanswered waits.
  Subtract the app's `contactMs` to separate positioning from the read.
- `waitMs` sums waits for returned replies. `maxMs` is the longest such
  wait. Compare these with the PACE and signing stages before attributing
  time to either the phone or the card.

On the app's sheet the timer advances during a long exchange. The byte
count advances on replies. Only completed work advances the percentage.
Safari controls its own sheet. A successful local signature still needs
the server to accept the login.

### Where `ExtensionTrace` lives and redaction rules

Because iOS 26 removed `log stream --device`, `log collect` fails, and
extension containers are unreadable cross-process, `ExtensionTrace` writes
to one bounded (20,000-byte, oldest-half-dropped) data-protection keychain
item (`fi.refineid.trace`, `WhenUnlockedThisDeviceOnly`, non-synchronizable)
in the shared access group `fi.refineid.ReFineID`. `record` buffers in
memory during a live NFC field and `append`/`flush` writes to Keychain only
at boundaries so per-APDU keychain round trips never consume the ~2-second
field. `Config/DiscoveryExtension-iOS.entitlements` carries the shared
keychain group solely so `DiscoveryTokenDriver` can write one deduplicated
line proving `ctkd` polled our AID. Strict redaction: only sizes, INS bytes,
status words, timings, typed reasons, and SHA-256 digests are written—never
PINs, CANs, serials, holder names, or `VERIFY` lengths.

### Measured Safari `ctkd` NFC field budget

Safari populates its client-certificate picker by enumerating live
`SecIdentity` objects (which exist only while the token is minted on a live
card—registered token attributes alone are ignored by Safari). A first-time
site login therefore uses two fields: a ~2.1 s selection field that expires
while the holder reads Safari's consent sheet (returning `TKError(.tokenNotFound)`
`-7`), followed by a replacement signing field (~1.8–2.45 s observed; PACE
alone takes ~1.3 s on brainpoolP384r1 + ~390 ms for PSO:CDS). Once Safari
remembers the site choice, repeat logins sign inside the first field.

Token-to-hold-to-channel links use ephemeral random
identifiers. Held events carry monotonic age; PACE phase events carry elapsed
time from establishment. Release events distinguish activity timeout, slot
missing, card removal, sign failure, revocation, and token destruction. Pending
recovery events show recording, expiry, and clearing. APDU completion lines name
the channel, so an old timeout cannot be mistaken for a successful replacement.
These added events stay in the in-memory trace during field work. They contain
no credential values, candidate lengths, access numbers, or card identifiers.

Interpret the sequence before assigning a cause:

- `activityTimeout` preceding slot loss means the app released an unclaimed hold.
- `slotMissing` or `cardRemoved` during PACE invalidates preparation immediately;
  transport cleanup may follow later, after an outstanding command finishes.
- `PACE discarded` means an old worker completed after invalidation or replacement.
- An absent-field sign returns token-not-found and records pending recovery.
- A gap before the next mint has no demonstrated in-extension wait unless a
  correlated operation remains outstanding. Record when the scan sheet appeared
  and when the card was presented to distinguish system scheduling from user time.

Physical acceptance requires Safari certificate authentication with the real
card on the target iOS build: normal and private browsing, immediate signing,
certificate approval after the discovery hold ends, card removal during PACE,
and a fresh scan afterward. Confirm fresh PACE, successful verification and
signature output, prompt failure on loss, and absence of old-channel commands
after invalidation. Do not call radio behavior or Safari recovery verified from
synthetic tests alone. A slow exchange does not by itself prove a card penalty
delay or an OS-imposed field deadline. Controller temperature is not a lead:
analyse idle gaps in the APDU timeline and session lifetime instead.

Protected maximum-response RSA signatures use CryptoTokenKit's structured send
operation. Its protocol handling collects continuation before completing the
operation. The development trace records `mode=ctkContinuation` before that send;
the final APDU line reports the assembled response and total elapsed time. PACE
and exact-length ECDSA commands use raw transmission. Assume only two seconds of
usable NFC field; a longer observed hold is not a promised budget.

The focused suite also exercises the actual transmission dispatcher with a
modulus-wide response, transport failure, and byte-exact PACE/ECDSA routing,
alongside secure-messaging and command-framing tests. Physical RSA acceptance
must collect the complete signature without an extension-level GET RESPONSE
between the protected signature send and its completion. This does not prove
that CryptoTokenKit can complete every card calculation within the field budget.

`publish` records the experiment setting, stored-credential presence, and actual
password constraint for each minted identity. With a stored credential,
contactless publication has no native password constraint in either mode.
`sign: authorization elapsedMs` measures credential resolution before PACE or
signature work. Compare those events alongside credential-source events when
experiment settings appear to change site behavior; the setting alone does not
identify whether a native prompt occurred or whether Safari reused an identity.
