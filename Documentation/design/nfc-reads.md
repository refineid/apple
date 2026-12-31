<!-- Copyright 2026 Petri Koistinen -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# iPhone NFC exchanges

Start with the operation. These counts come from a Finnish personal
card on the built-in iPhone antenna. Each live row starts a fresh
session. Opening a saved identity never runs all these rows in sequence.

| Operation | Replies | Response bytes | What the result establishes |
|---|---:|---:|---|
| Display a saved identity or restore its verified preview | 0 | 0 | Show local data for the selected registration. |
| [Recognize an eligible returning card](#recognizing-a-registered-card) | 9 | 373 | Keep the current registered token. |
| [Explicit selection reference](#reference-path-with-explicit-selection) | 11 | 391 | Select the root and TokenInfo explicitly before the respective reads. |
| [First setup with a cached issuer](#one-personal-card-setup-command-by-command) | 21 | 1,775 | Check activation and bind a new authentication certificate. |
| [Open a travel preview](#the-41-reply-preview) with a registered serial | 36 | 27,436 | Match the card, check the document and retrieve its images. |

Login and signing have their own live checks. A failed shortcut can add
exchanges to a tap. The explicit reference starts with both selections
and includes no failed attempt.

## Recognizing a registered card

The iPhone recognized a registered Finnish personal card in **9 replies**.
No new certificate, PIN query, picture or signature is needed to keep an
existing usable registration. Displaying an already saved identity takes
zero exchanges. Starting a login is a separate operation.

| # | Command | Response bytes | Wait (ms) | Purpose |
|---:|---|---:|---:|---|
| 1 | SELECT EF.CardAccess | 2 | 15.3 | Try the file directly on the fresh connection. |
| 2 | READ BINARY | 44 | 17.8 | Read the advertised PACE parameters. |
| 3 | MSE:Set AT | 2 | 27.4 | Select the PACE settings. |
| 4 | GENERAL AUTHENTICATE | 22 | 51.9 | Obtain the encrypted nonce. |
| 5 | GENERAL AUTHENTICATE | 103 | 1,423.3 | Map the nonce to the session generator. |
| 6 | GENERAL AUTHENTICATE | 103 | 1,201.2 | Agree on the session keys. |
| 7 | GENERAL AUTHENTICATE | 14 | 63.1 | Confirm both ends have the fresh keys. |
| 8 | SELECT eID | 16 | 71.2 | Enter the application that owns TokenInfo. |
| 9 | READ BINARY, SFI `0x12`, 32 bytes | 67 | 103.9 | Read TokenInfo by short identifier and compare the entire encoded serial. |

### Where the time goes

Two runs through the app each returned 373 bytes. The table above is
the first run. Wait is time inside the transport. The last two columns
use different starting points.

| Run | File access | PACE (3–7) | Select eID and match | Total wait | First command to last reply | Request to recognition, including acquisition |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 33.1 ms | 2,766.9 ms | 175.1 ms | 2,975.1 ms | 3.08 s | 3.55 s |
| 2 | 33.8 ms | 2,763.9 ms | 186.7 ms | 2,984.4 ms | 3.09 s | 3.59 s |

PACE accounted for about 93% of card wait. Mapping and key agreement
alone took 2.62 s in the first run for two 103-byte responses. Each step
needs the preceding result. Larger file transfers cannot combine them.
These measurements include the card, NFC stack and CryptoTokenKit.
They establish neither a minimum duration nor a guarantee for other cards.

### When the two selections can be omitted

1. [Setup](../../CardCore/Sources/CardCore/PersonalCardAccessNumber.swift)
   checks the selected registration, lookup, CAN, certificate and
   complete serial binding. A matching candidate can select EF.CardAccess
   directly on the fresh field. An empty selection refusal with status
   `6A82`, `6A86`, `6B00` or `6985` leads to ordinary navigation via
   the master file before PACE. This is a file-selection fallback.
2. After PACE and eID selection the [returning-card check](../../Sources/App/CardPriming+Read.swift)
   requires a current system token, deferred signing eligibility
   (`onDemand`) and no recovery request. The protected
   [short file read](../../CardCore/Sources/CardCore/CardOperations+RegisteredLogin.swift)
   uses the logical command `00 B0 92 00 20`. Bit 8 in `92` selects
   [short file addressing][read]. The remaining identifier is `0x12`
   for EF.5032 on the measured card. Offset zero and `Le = 0x20`
   request a 32-byte window. Secure messaging protects this command.
3. Compare the entire encoded serial, including the distinction between
   printable and packed bytes. Check that the selected generation and
   system token still exist before keeping them. Recognition preserves
   the preview and grants no new permission.

An empty, protected refusal (`6A82`, `6A86`, `6B00`, `6700` or
`6Cxx`) on the short file read can lead to explicit EF.5032 selection. A different complete serial or a full window that
needs more data also takes the explicit setup reader. Only that reader
can supply serial evidence for a new registration. A failed integrity
check ends the session. A mismatch in a request already bound to a card
ends that request. It cannot switch the requested identity.

Three trials measured 104.6–108.3 ms for the short read compared with
171.5–176.1 ms for explicit selection and reading. Median waits were
105.0 and 172.3 ms. Omitting the initial root selection saved about
18 ms more. Together that is about 85 ms of card wait. Compare these
individual steps on the same hardware because PACE varies across taps.

### Reference path with explicit selection

| # | Command | Response bytes | Wait (ms) | Purpose |
|---:|---|---:|---:|---|
| 1 | SELECT MF | 2 | 17.8 | Leave any previously selected applet and establish the root. |
| 2 | SELECT EF.CardAccess | 2 | 15.0 | Choose the file containing PACE parameters. |
| 3 | READ BINARY | 44 | 21.3 | Read the advertised suites and domain parameters. |
| 4 | MSE:Set AT | 2 | 27.5 | Select the PACE settings. |
| 5 | GENERAL AUTHENTICATE | 22 | 52.0 | Obtain the encrypted nonce. |
| 6 | GENERAL AUTHENTICATE | 103 | 1,334.5 | Map the nonce to the session generator. |
| 7 | GENERAL AUTHENTICATE | 103 | 1,124.7 | Perform key agreement using that generator. |
| 8 | GENERAL AUTHENTICATE | 14 | 56.7 | Confirm the fresh keys. |
| 9 | SELECT eID | 16 | 74.6 | Enter the protected application that owns TokenInfo. |
| 10 | SELECT EF.5032 | 16 | 68.5 | Address TokenInfo, also called EF.CIAInfo. |
| 11 | READ BINARY 0, 32 | 67 | 103.0 | Check the complete encoded serial against the selected registration. |

This recognition probe received **391 bytes** in 2.98 s through the
last response. Commands 6 and 7 accounted for 85% of transport wait.
A separate setup run with explicit selection took 3.41 s from request
to completion, including acquisition. It also used 11 replies.

The shortcut requires a fresh CAN channel, an exact stored serial
binding, a matching selected registration and the existing system token.
It neither issues a new token nor refreshes signing permissions. A
different card follows full setup. A mismatch on an identity-bound
travel read stops the request. Credentials and serials stay local.

## One personal card setup, command by command

**A new registration took 21 replies on this Finnish personal card.** The
iPhone received 1,775 bytes. Reading travel data during setup had taken
158 replies, 32,281 bytes and about 9.5 seconds. The holder can open
the [portrait and signature preview](#the-41-reply-preview) later.
Opening an already saved preview uses no NFC.

The following read-only measurement follows the current setup order.
The interval from the first command to the last reply was **4.01 s**, including **3,932.5 ms**
waiting for the transport. Acquisition, storage and system token
registration are outside this interval. One eID application selection
covers the serial, both credential checks and the certificate.

| # | Command | Wait (ms) | Why the phone sent it |
|---:|---|---:|---|
| 1 | SELECT MF | 17.9 | Start at the master file so the next selection has a known parent. |
| 2 | SELECT EF.CardAccess (011C) | 16.1 | Select the file advertising the card's PACE parameters. Selection alone returns no file contents. |
| 3 | READ BINARY 0, up to 128 | 19.6 | Read 42 bytes and choose a supported suite and domain. The ATR alone cannot supply this decision. |
| 4 | MSE:Set AT | 28.4 | Tell the card which suite, credential reference and domain to use for this session. |
| 5 | GENERAL AUTHENTICATE, nonce | 53.3 | Obtain the fresh encrypted nonce for this run. |
| 6 | GENERAL AUTHENTICATE, mapping | 1,294.1 | Establish the session-specific group generator using the nonce. |
| 7 | GENERAL AUTHENTICATE, agreement | 1,105.1 | Exchange fresh public keys using that generator and establish the shared secret. |
| 8 | GENERAL AUTHENTICATE, confirmation | 55.3 | Confirm the exchange before relying on protected messages. |
| 9 | SELECT eID application | 72.0 | Enter the application under secure messaging. Its selection survives the following file reads. |
| 10 | SELECT EF.5032 | 69.3 | Select TokenInfo in the current eID application. |
| 11 | READ BINARY 0, 32 | 103.7 | Read the complete encoded serial to bind to the certificate later in this session. |
| 12 | VERIFY status, PIN 1 (11) | 108.6 | Resolve the credential numbering and observe PIN 1 status without presenting a PIN. |
| 13 | GET DATA, PIN 1 (11) | 101.7 | Inspect the factory change record. A retry count alone cannot show whether setup completed. |
| 14 | VERIFY status, PIN 2 (82) | 96.6 | Check PIN 2 status for signing eligibility and for recovery if the change record is unavailable. |
| 15 | GET DATA, PIN 2 (82) | 97.7 | Check that PIN 2 was set. An interrupted Finnish activation can leave PIN 1 set and PIN 2 untouched. |
| 16 | SELECT EF.4331 | 73.0 | Select the authentication certificate. The signing certificate and issuing CA have separate files. |
| 17 | READ BINARY 0, 223 | 124.6 | Read the DER header and first part of the certificate together. Its declared length is 1,066 bytes. |
| 18 | READ BINARY 223, 223 | 125.5 | Continue at the first unread byte, covering bytes 223 through 445. |
| 19 | READ BINARY 446, 223 | 125.2 | Fetch bytes 446 through 668 under the same file selection. |
| 20 | READ BINARY 669, 223 | 125.7 | Fetch bytes 669 through 891. The next offset is 892. |
| 21 | READ BINARY 892, 174 | 119.1 | Finish the one DER object exactly. No extra end-of-file probe is needed. |

### What takes the time

- **1–3 · 53.6 ms.** Discover PACE parameters on an unregistered card.
- **4–8 · 2,536.2 ms.** Establish fresh keys. Mapping and agreement
  took 2,399.2 ms in this run.
- **9–11 · 245.0 ms.** Select eID and read the complete chip serial.
  A returning card can finish here when explicit selection is needed.
  A new card must still establish activation and its authentication leaf.
- **12–15 · 404.6 ms.** Check both Finnish PINs without submitting either.
  A factory card can have a readable certificate. A partially activated
  card can have PIN 1 set while PIN 2 remains unset. A blocked PIN 2
  after activation is a separate condition.
- **16–21 · 693.1 ms.** Read the authentication leaf once. Its validity
  start determines which activation rule applies to the observations.
  Its certificate serial and the chip serial are independent identifiers.

<details>
<summary>Comparison run with the authentication certificate first (2.63 s through registration)</summary>

This timing sample used a different command order and includes acquisition
and registration. It shows the effect of a faster PACE handshake. It does
not measure the effect of reordering alone.

The table follows one repeat of setup on the built-in iPhone
antenna with a saved CAN, cached issuer and healthy credentials. It
runs the full registration path, including a fresh certificate read.
The phone acquired the card at 306 ms, finished reading the certificate
at 2.22 s and registered the token at **2.63 s** from the request.
The per-command waits add up to **2,152.3 ms**. They exclude acquisition,
host processing between commands and registration.

| # | Command | Wait (ms) | Why the phone sent it |
|---:|---|---:|---|
| 1 | SELECT MF | 11.7 | Start at the master file so the next selection has a known parent. |
| 2 | SELECT EF.CardAccess (011C) | 10.4 | Select the file advertising the card's PACE parameters. Selection alone returns no file contents. |
| 3 | READ BINARY 0, up to 128 | 15.9 | Read 42 bytes and choose a supported suite and domain. The ATR alone cannot supply this decision. |
| 4 | MSE:Set AT | 17.5 | Tell the card which suite, credential reference and domain to use for this session. |
| 5 | GENERAL AUTHENTICATE, nonce | 32.9 | Obtain the fresh encrypted nonce for this run. |
| 6 | GENERAL AUTHENTICATE, mapping | 664.4 | Establish the session-specific group generator using the nonce. |
| 7 | GENERAL AUTHENTICATE, agreement | 561.7 | Exchange fresh public keys using that generator and establish the shared secret. |
| 8 | GENERAL AUTHENTICATE, confirmation | 35.8 | Confirm the exchange before relying on protected messages. |
| 9 | SELECT eID application | 44.3 | Enter the application under secure messaging. Its selection survives the following file reads. |
| 10 | SELECT EF.4331 | 40.2 | Select the authentication certificate. The signing certificate and issuing CA have separate files. |
| 11 | READ BINARY 0, 223 | 77.8 | Read the DER header and first part of the certificate together. Its declared length is 1,066 bytes. |
| 12 | READ BINARY 223, 223 | 77.6 | Continue at the first unread byte, covering bytes 223 through 445. |
| 13 | READ BINARY 446, 223 | 78.5 | Fetch bytes 446 through 668 under the same file selection. |
| 14 | READ BINARY 669, 223 | 78.2 | Fetch bytes 669 through 891. The next offset is 892. |
| 15 | READ BINARY 892, 174 | 73.3 | Finish the one DER object exactly. No extra end-of-file probe is needed. |
| 16 | VERIFY status, PIN 1 (11) | 60.1 | Resolve the credential numbering and observe PIN 1 status without presenting a PIN. |
| 17 | GET DATA, PIN 1 (11) | 61.0 | Inspect the factory change record. A retry count alone cannot show whether setup completed. |
| 18 | VERIFY status, PIN 2 (82) | 54.1 | Check PIN 2 status for signing eligibility and for recovery if the change record is unavailable. |
| 19 | GET DATA, PIN 2 (82) | 58.1 | Check that PIN 2 was set. An interrupted Finnish activation can leave PIN 1 set and PIN 2 untouched. |
| 20 | SELECT EF.5032 | 39.9 | Select TokenInfo in the current eID application. |
| 21 | READ BINARY 0, 32 | 58.9 | Read the complete chip serial. Derive the token identifier and bind the saved CAN to this card. |

In this comparison, parameter reads took 38.0 ms, PACE 1,312.3 ms,
eID selection and certificate reads 469.9 ms, PIN observations
233.3 ms and the serial check 98.8 ms. The two slowest PACE steps
took 1,226.1 ms together.

</details>

The [setup path](../../Sources/App/CardPriming+SecuredRead.swift) checks
[publication](../../CardCore/Sources/CardCore/CertificatePublication.swift)
before registration. No PIN, PUK, signing certificate, portrait or
handwritten signature is needed for this read. An issuer cache miss,
a longer serial field, recovery or a different card layout can add work.

## Which work needs the card

| Request | Data source | Live work |
|---|---|---|
| Show a saved identity | The selected Keychain generation | None |
| RAPP identity and certificate discovery | DocumentRegistry resolves the selected source | An external reader also checks publication on the current insertion |
| Recognize a returning personal card | Existing token and matching registration | Open CAN-PACE, select eID and compare the complete serial |
| Set up a personal card | One new secure channel | Check both PINs, read the serial, authentication certificate and a missing issuer |
| Open an uncached travel preview | Current registration or a standalone document | Match a bound identity first, verify the document and read the selected files |
| Web eID login | Selected authentication fingerprint | Match the registered chip or live authentication leaf, check activation and retries, then verify and sign |
| First paired document | Personal NFC registration with usable PIN 2 evidence | Match the live authentication leaf. Check the qualified certificate before requesting PIN 2 |
| RAPP document signing | Current signing offer | Check the selected signing leaf, live eligibility and retry policy before PIN 2 |
| Another document on the same personal card channel | Leaves read in that session | Recheck policy and authorize each signature separately |

The identity stored on the phone survives field loss. The authenticated
channel, its evidence and its sequence counters do not. Losing the field
requires a new PACE exchange. A PIN change, blocked PIN, certificate
expiry or withdrawal of signing eligibility changes what the card can
do even if the certificate bytes stay identical.

See [document sources](document-sources.md), [RAPP](rapp.md) and
[the wire contract](../protocol/rapp-v26.12.29.md) sections 8.4 and 9.
The scope below is a Finnish personal card. An organization card uses
the requested credential for PACE. Its authorization cannot be measured
with a personal card read.

## Commands on a fresh field

1. CryptoTokenKit opens the NFC slot, detects a valid card and begins
   an exclusive session. This wait precedes the first APDU.
2. Select EF.CardAccess directly for a matching candidate. Otherwise
   start at the master file. Read the advertised suite.
   MSE:Set AT selects the PACE parameters. Four GENERAL AUTHENTICATE
   commands exchange the encrypted nonce, mapping data, ephemeral keys
   and confirmation tokens. The secure channel selects the eID application.
3. On a recognized personal FINEID, read the full chip serial from
   EF.TokenInfo (5032). If the selected registration and system token
   can be retained, end the read. A signing restriction, recovery or
   missing system token requires a fresh publication check.
4. For a new registration collect both credential states and change
   records, then read EF.4331. Use the certificate date to evaluate
   the observations. Read EF.4336 on an issuer cache miss. Leave the
   signing leaf and root for the first document. Other profiles retain
   their existing certificate and serial order.
5. Store the identity and register the token. On a healthy citizen
   setup, keep the PUK status unknown until recovery or explicit status.
   Low or uncertain PIN counters still require the recovery report.
   No PIN is presented in personal setup. A VERIFY status query has no
   PIN data. GET DATA reads credential attributes without sending a PIN.

## Recognizing a returning card for Web eID

The iPhone can bind a Finnish personal card to the authentication leaf
it read during setup. It retains the exact serial octets in the same
protected Keychain record if the complete field fits in the first 32
bytes of EF.TokenInfo. An ASCII serial and a binary serial can have the
same printed representation. The stored field keeps its original octets.
Decoding checks them again and retains the encoding together with the
validated chip serial. The two encodings stay distinct even when the
display text matches.

The first successful read hands its checked serial directly to setup.
An explicit end-of-file response must include the complete declared
object. If the serial crosses the read boundary, setup continues at the
next offset and checks the complete file. It leaves the one-read login
optimization disabled for that registration.

For each paired Web eID request, capture that registration before
checking PIN 1 custody. On a newly opened CAN channel, select EF.5032 and read
32 bytes at offset zero. Require a complete matching serial inside the
declared sequence and confirm the citizen profile. An incomplete read or
a mismatch stops the operation before credential transmission. A warm
channel or an older registration uses the live certificate path.

The serial detects card substitutions. It cannot prove possession of a
key. The selected authentication fingerprint, expiry, live activation
checks, retry policy and local signature verification still apply. A
change of selection or cancellation invalidates the request. This check
grants no PIN reuse and does not apply to document signing, attached
readers, organization cards or Estonian cards.

## EstEID 2025 directory reads

The [EstEID 2025 profile](../card-types.md#other-field-observations)
shares the PKCS#15 application with FINEID. Once the card has identified
itself through its credential references, follow its directory entries
to find the current certificate, including a replacement after re-keying.

On the iPhone, the card selected the object directory (`5031`) but
returned empty `6282` for both 128 bytes and the full short response
(`Le=00`). The directory contained 40 bytes. A 64-byte request failed,
32 succeeded, 16 at offset 32 failed and 8 succeeded. An empty `6B00`
at offset 40 confirmed the end. The certificate directory needed 80 more
bytes after two full 128-byte reads. The key directory ended exactly
after four full reads. Treating every empty response as the end would
lose the last 80 bytes of the certificate directory.

On empty `6282`, narrow the remaining range at the first unread offset.
Keep accepted bytes. An empty `6B00` can end a nonempty directory only.
A security refusal stops discovery. Never use a partial directory to
choose a default key. Document numbers and DER certificates keep their
own exact-length checks.

## Display, recognition and authorization

Displaying the saved registration requires **zero card exchanges**.
When a workflow needs to match a physical card, the complete serial
can identify a previously selected record. Authorizing an operation
requires additional evidence. Never start a scan just to display a
saved name.

[DVV S4-1, section 8.1.3](https://dvv.fi/documents/16079645/17324992/S4-1v42.pdf/fa2ea46c-4161-9b93-628e-5328a9cd043f?t=1769167213958#page=24)
calls TokenInfo `EF.CIAInfo`. Its version is followed by the serial
number. The manufacturer and optional label such as `HENKILOKORTTI`
are display metadata. The rest of the file also describes capabilities.
Reading a label is unnecessary for a serial match. A consumer that needs
the algorithm information must still obtain it.

One read-only comparison on a development iPhone with a Finnish citizen
card timed the following phases in order. All rows after
the first used the same channel.

| Phase | Exchanges | Transport wait (ms) |
|---|---:|---:|
| Open CAN-PACE and select the eID application | 9 | 2,990.0 |
| Registered Web eID match including the profile probe | 3 | 325.4 |
| Select TokenInfo and read a 32-byte window independently | 2 | 177.7 |
| Select TokenInfo and read all 905 bytes | 6 | 694.3 |
| Select the authentication file and read its 1,066 bytes | 6 | 709.7 |
| Check publication with earlier session evidence | 3 | 310.3 |
| Repeat cached certificate lookup | 0 | 0.0 |

The short TokenInfo read saved four exchanges and 516.6 ms compared
with the full file in this run. The two independent TokenInfo reads
were diagnostic alternatives. Normal Web eID does not run them after
the registered match. Its third exchange probes PIN 1 status to
confirm the citizen profile. The publication phase reused that result.

The `--nfc-recognize` development probe isolates the match described
in [issue #138](https://github.com/refineid/apple/issues/138). Three
fresh iPhone fields each returned **11 replies and 391 bytes**. No
certificate or credential query was sent. The eID application selection
is necessary to address TokenInfo after PACE at the root.

| Wait on the same registered card | Run 1 | Run 2 | Run 3 |
|---|---:|---:|---:|
| Select root and get EF.CardAccess (1–3) | 54.1 ms | 51.3 ms | 54.0 ms |
| PACE (4–8) | 2,595.4 ms | 2,669.7 ms | 2,541.9 ms |
| Select the eID application (9) | 74.6 ms | 71.8 ms | 75.3 ms |
| Select TokenInfo and read its serial (10–11) | 171.5 ms | 176.1 ms | 172.3 ms |
| Through last reply, including host work | 2.98 s | 3.06 s | 2.93 s |

In the 2.63 s comparison run those same eleven commands account
for 1.49 s of transport wait. The difference comes mostly from PACE.
Adding timings from that faster setup cannot predict a fresh tap.
Compare the work *after* PACE on comparable runs. Recognition by
itself neither registers a new token nor authorizes a login.

During setup, read the serial on the same CAN channel as the
authentication leaf and activation checks. A serial that crosses
the first 32 bytes requires continuation and complete validation.
Only a serial wholly inside the first window enables the later
shortcut. Invalid versions and truncated fields fail setup.

## Reader measurements for the shorter setup

An ACR1581 NFC pad on an M1 Mac read the same Finnish
citizen card three times. Each sample opened a fresh channel for setup
and another for recognition. These are elapsed times on the pad. They
exclude acquisition, issuer discovery, storage and user interaction.

| Phase | Exchanges | Median (ms) |
|---|---:|---:|
| Open CAN-PACE and select the application | 9 | 409.8 |
| Read the authentication certificate | 6 | 125.4 |
| Establish activation from PIN status and change records | 4 | 71.6 |
| Select TokenInfo and read the complete serial | 2 | 31.8 |
| Reuse both healthy PIN observations and defer PUK | 0 | 0.0 |
| **Setup through the credential report** | **21** | **638.7** |
| **Recognition alone on a new channel** | **11** | **488.6** |

Setup ranged from 620.1 to 660.9 ms and recognition from 485.4 to
489.7 ms. Totals use the median of complete runs. A separate full
TokenInfo read took six exchanges and a median of 118.0 ms. Its serial
matched the bounded read in all three trials. Neither total includes
that comparison. Recognition did not read certificates or credential
status and cannot authorize login or signing. Use explicit selection
and the same clock boundaries for a comparison across readers.

## When the signing certificate is needed

Earlier iPhone setups used 37 replies with the signing certificate.
Deferring signing, using a larger first chunk and keeping the application
selected reduced that to 26. The bounded TokenInfo read removed four
more replies. Reusing the two healthy PIN observations and deferring
the PUK query removed the last one. This gives the 21 replies above.

A paired request for the first document can need a card tap. The phone
checks the registered authentication leaf and PIN 2 eligibility, then
reads the signing leaf on that same channel. Only a successful selection
and known reads permit skipping another application select. A directory
change, raw command, error or key change invalidates that evidence.
Expiry, a different registration or a lost continuous offer invalidates
the selected leaf. The signature operation checks the live card again.

### Organization cards

The first setup reads the signing certificate while the PIN 1 channel
is open. RAPP needs it before requesting PIN 2. A second NFC session
cannot discover it without another PIN. Repeating setup of the same
card keeps the live authentication, serial and activation checks but
can skip the signing file and issuer reads under the
[organization registration rules](ios.md#nfc-setup-reads).
Compare those reads separately from a first setup. Removing the
identity deliberately makes the next setup a first read.

## Short and extended certificate reads

The first setup uses short reads to discover the exact DER length.
During a later travel preview, prefer the complete serial saved with
the selected certificate. If a Finnish citizen registration has no
bounded serial, its existing certificate supplies the exact size and
bytes to compare. RefineID requests the entire certificate at offset
zero. A mismatched serial never triggers this fallback. Other profiles
and attached readers keep the short certificate path.

Three paired comparisons on the same iPhone and personal card used a
fresh secure channel for each trial. All six full certificates matched.
Each pair started with short reads. File selection and PACE
are excluded from the waits below.

| EF.4331, 1,066 bytes | Replies | Sent | Received | Median wait | Range |
|---|---:|---:|---:|---:|---:|
| Short protected reads | 5 | 95 B | 1,172 B | 625.3 ms | 622.7–625.3 ms |
| One exact protected read | 1 | 23 B | 1,093 B | 236.5 ms | 236.4–240.1 ms |

The median difference was **388.8 ms** for the certificate alone.
The [extended reader][channel] sends the exact length in a two-byte
DO97. An authenticated empty length refusal (6700 or 6Cxx) permits
short reads from offset zero. A truncated success, invalid envelope,
lost channel or different certificate stops the read. The check is
specific to the selected registration and live route.
[Apple #136](https://github.com/refineid/apple/issues/136) tracks the
hardware comparison.

### Why short reads carry at most 223 bytes

The chip and the selected application have separate limits.
[FINEID S4-1 v4.2, section 8.1.1][chip] describes extended APDUs in
`EF.ATR`. Its `7F66` entry advertises a response limit of 65,450 bytes.
CryptoTokenKit also exposes [extended length support][apple-length].
Neither establishes how much data the FINEID application will return.
[FINEID S1 v4.2, section 3.4][read] limits `READ BINARY` to **255 bytes
including secure messaging**. The application also describes [retrieval
over the contactless interface][retrieval] without extended length.

The generic short APDU format allows 256 response data bytes. Applying
the stricter 255-byte FINEID limit gives the same protected payload
ceiling as [the Swift calculation][chunk].

| Response object | Bytes around the ciphertext | Contents |
|---|---:|---|
| `DO87` | 4 | Tag, two length bytes and a padding indicator |
| `DO99` | 4 | Tag, length and two protected status bytes |
| `DO8E` | 10 | Tag, length and an eight-byte authentication code |

After these 18 bytes, 237 bytes remain. Fourteen complete 16-byte AES
blocks fit (224 bytes). The mandatory padding marker leaves **223 bytes**
of file data. Requesting 224 bytes would need a fifteenth block, giving
240 + 18 = 258 response data bytes. A measured 223-byte read returned
244 bytes at the transport boundary, including the 18 bytes above, one
padding byte and two outer status bytes.

The 1,066-byte certificate in the setup trace took four reads of 223
bytes and one of 174. The DER header bounds subsequent requests. A
length refusal retries the same offset at 128 bytes. A positive short
reply advances the offset by the bytes received. A truncated object
is never returned as complete.

The larger read worked on the measured card despite the documented
short limit. A different card, application or reader can refuse it.

[chip]: https://dvv.fi/documents/16079645/17324992/S4-1v42.pdf/fa2ea46c-4161-9b93-628e-5328a9cd043f?t=1769167213958#page=23
[read]: https://dvv.fi/documents/16079645/17324992/S1v42_v1.2.pdf/8d7fec4e-dbde-ca4e-46e7-0ecda1a95b3b?t=1778587648052#page=13
[retrieval]: https://dvv.fi/documents/16079645/17324992/S1v42_v1.2.pdf/8d7fec4e-dbde-ca4e-46e7-0ecda1a95b3b?t=1778587648052#page=75
[apple-length]: https://developer.apple.com/documentation/cryptotokenkit/tksmartcard/useextendedlength
[chunk]: ../../CardCore/Sources/CardCore/ReadChunkLength.swift
[channel]: ../../CardCore/Sources/CardCore/SecureMessagingChannel+Travel.swift

## Measuring a development phone

Use the release manager's development build and an unlocked test phone
with a known personal card. Run one foreground mode at a time through
devicectl with console output. Leave credentials on the phone.

- `--prime` runs normal setup. A `priming-recognized` result retains
  the existing token. A `priming-registered` result writes a registration.
  Record which branch ran. For the nine-reply path the `pace` summary
  includes eight exchanges through eID selection. The `read` summary
  covers one protected serial read. Classify that read as `recognition`
  only when the token was retained.
- `--nfc-recognize` measures the eleven-reply reference path with
  explicit file selections on a fresh channel. Count the `pace` and `recognition` phases independently.
  A match ends the probe. It reads no certificates or credential
  status and does not create, refresh or replace a registration.
- `--nfc-read-check` compares the stored identity with the live card on
  a new channel. For personal FINEID the first phase after PACE, `login`,
  runs the same registration match as Web eID. Its trace distinguishes
  a short TokenInfo read from a live certificate fallback. The probe then
  times the alternative reads separately and checks publication. It stops
  before any PIN, signature or registration. Normal login makes a single
  selection and never runs this comparison.

Each `nfc-frame` line describes one exchange observed at the transport
boundary. Times are monotonic milliseconds. The start is relative to
the opening of the measurement channel. Byte counts include status
bytes and secure messaging where applicable. A following `nfc-read`
line describes the complete logical file or status request, its payload
size and its inner status. A single logical command may need several
transport exchanges. PACE and protected payloads, response values and
retry counts are omitted. Only the development probes install this observer.

The `nfc-io` summaries count exchanges and total time waiting inside
the transport. This includes CryptoTokenKit, NFC and chip processing.
The difference from elapsed time includes local computation, scheduling
and instrumentation. These timings do not measure raw RF bit rate.

## Comparing measurements

The [Core measurement guide](https://github.com/refineid/core/blob/main/Documentation/architecture/nfc-timings.md)
shares a CSV format with the Swift measurements. For the development
probe, map each `nfc-io` summary to its phase. `commands` counts exchanges,
`wait` is the accumulated transport time in milliseconds and `ms` is
elapsed time for that phase. Sum `tx` and `rx` from the corresponding
`nfc-frame` records. Count file payload once from logical reads. Drop
the commands and statuses before exporting the totals.

The observer starts after connection. Leave acquisition and total
tap time empty if those boundaries were not measured. Keep a fresh
`recognition` sample separate from `prefix` after a login check. Compare
median and range over repeated fresh fields and count failures separately.
Never export credentials, serials, retry counts or certificate contents.

For [physical coverage](https://github.com/refineid/apple/issues/195),
record the card family, operating system, reader class, cache state and
result per configuration. Run the normal setup and explicit reference
on separate fresh fields. Test removal, a different card with the same
ATR, and unsupported addressing. Keep untested combinations visible.
Use virtual cards for retry limits and partial activation. A read-only
timing run requires no PIN, signing or card writes.

## Contact reader after login discovery

A Finnish card in the iPhone USB contact slot corrected the length of
the first plain READ BINARY of EF.CardAccess after the app read its
authentication certificate. SELECT succeeded. The empty response with
status 6Cxx asks for a different length at offset zero. Retry that read
once using the suggested short Le (00 means 256). Count only accepted
bytes. Reject a repeated correction, a response containing refused
bytes or a reply exceeding the corrected length. This precedes PACE.
It gives no evidence that the CAN is wrong or that NFC is required.

Core handles this case in its [PC/SC transport](https://github.com/refineid/core/blob/main/crates/pcsc/src/transport.rs).
Its [foreground NFC reader](https://github.com/refineid/core/blob/main/crates/emrtd/src/travel/foreground.rs)
can request 4,096 image bytes when the channel supports extended APDUs.
On iPhone, the built-in NFC path reads the four-byte header of each
listed image first. For a Finnish document, a body larger than 256
bytes uses one extended READ BINARY with the short file identifier
and offset four. The request names the exact remaining length. Each
image is a separate file. Direct offsets have 15 bits, so RefineID
bounds the file at 32,768 bytes and the body at 32,764 bytes. This
file bound says nothing about a particular adapter's response limit.

The secure channel authenticates a two-byte DO97 and sends a case 4E
APDU. The response parser allows room for padding and the DO87
indicator only on protected responses. Require the exact requested
length and verify the completed file against EF.SOD. An authenticated
end-of-file status is acceptable only at the declared end. Only a
protected length refusal (6700 or 6Cxx) without data permits short
reads from the same offset.
Transport loss, a missing envelope, a truncated success or a bad MAC
ends the read. Attached readers keep their own transfer limits.

Measure the real route with `--nfc-image-check` after registering a
personal Finnish card. The development probe logs exchange sizes and
timings. Add `--preview-only` to check restoration of the verified portrait
without opening NFC. Keep all document content on the device.

## The 41-reply preview

**A known-card preview with the serial check took 36 replies and
27,436 response bytes.** The last response arrived at 8.05 s in one
iPhone run. In a separate test the one-read certificate match used
36 replies and 28,462 bytes, through the last response at 7.95 s.
Both verified the images. Selecting the root once and using one match
read saved five replies. PACE and image transfer varied between runs.
The single-run totals do not establish which path is faster.

The 41-reply trace below records the earlier extended-image path.
To follow the current 36-reply preview on the same card, drop the
duplicate root selection and replace the six certificate commands
(11–16) with two commands. Select EF.5032 and read the complete serial
in one window, or select EF.4331 and read the exact known certificate
when the eligible registration lacks that serial binding. Both routes
still select eID. The preview uses explicit file selection. The
nine-reply recognition shortcut is a separate operation.
The 2.53 s setup in this comparison was a separate run from the
2.63 s command trace above.

[Open the illustrated command guide](nfc-preview.html) in a browser
or print it to PDF. Each row represents one completed exchange on
the built-in iPhone antenna. The guide contains no response contents.
The [Core comparison method](https://github.com/refineid/core/blob/main/Documentation/architecture/nfc-timings.md)
keeps the operation, application, reader and cache state explicit.

| Operation on one Finnish personal card | Runs | Replies per run | Received per run | Elapsed |
| --- | ---: | ---: | ---: | ---: |
| Setup with travel data | 1 | 158 | 32,281 B | 9.56 s |
| Login setup alone | 1 | 21 | 1,775 B | 2.53 s |
| Separate preview with short reads | 1 | 146 | 30,752 B | 8.16 s |
| Separate preview with extended images | 2 | 41 | 28,543 B | 5.94–5.96 s |

Deferral removes about 95% of the setup response bytes. The separate
preview uses 72% fewer replies and takes about 27% less time. The
two comparisons measure different operations. Both extended runs spent
about 5.63 s waiting for replies. The response counts include framing.
These are observations from one card, with no speed guarantee for
another card, driver or antenna.

| Exchange numbers | Commands in order | Wait in one run |
| --- | --- | ---: |
| 1–9 | Select the master file twice, read EF.CardAccess and establish PACE | 1,371 ms |
| 10–16 | Select eID and the authentication certificate, read five pieces and match locally | 466 ms |
| 17 | Select eMRTD | 30 ms |
| 18–28 | Read the EF.SOD header and ten body chunks | 455 ms |
| 29–30 | Read the DG1 header and machine-readable zone | 55 ms |
| 31–33 | Retain four-byte headers for DG2, DG7 and DG14 | 76 ms |
| 34 | Read the remaining portrait record in one response | 2,255 ms |
| 35 | Read the remaining signature image record in one response | 440 ms |
| 36–38 | Read three chunks of chip authentication data | 119 ms |
| 39–41 | Select chip authentication, exchange keys and verify the new channel | 359 ms |

The earlier travel request and the EF.CardAccess reader both selected
the root. The current antenna path lets the latter select it once.
EF.SOD accounts for eleven exchanges but less
than half a second. Image transfers and PACE dominate. The final DG1
probe checks the new channel. Reusing the earlier DG1 bytes would
skip that check. The signature image is handwriting. The document
signing certificate and PIN 2 are outside this operation.

To reproduce, use a development build with the same registered card.
Run the setup probe (`--prime`) separately from `--nfc-image-check`.
Start each sample on a fresh field, keep only the timing and size
aggregates, and compare the same verification result. Relaunch with
`--nfc-image-check --preview-only` to check restoration without NFC.
A displayed preview belongs to its registration and conveys no
authority to sign or share.

## Travel document progress

[Travel file reads](../../CardCore/Sources/CardCore/CardOperations+TravelFiles.swift)
use the ICAO Doc 9303 Part 10 data group inventory in EF.SOD. The phone
shows **0 %** with placement guidance from the moment the sheet opens.
It asks the holder to keep still while PACE opens the channel. The
first byte count becomes available after DG1, EF.SOD
and the headers of every selected and listed file have arrived. This
includes DG14 and DG15 when listed. An iPhone or iPad travel read includes DG2 and the listed DG7 in
the same secure session. The short form carries up to 223 plaintext
bytes. Personal setup ends at registration. The holder starts the first
home preview read separately and a missing preview leaves authentication
available. Mac
travel views keep the individual image actions. Paired reads include
only the images selected by the requester and approved by the holder.

The first count includes the complete inventory, DG1 and retained
headers. A READ BINARY with the short file identifier and the next
offset reselects each file while reading its first body chunk. This
costs no extra command compared to reading the files sequentially.
Later reads use direct offsets. Each successful chunk advances by its
payload length. A length correction contributes nothing. The sheet
shows the integer part of 100 times accepted bytes divided by the fixed
total, capped at **99 %** until the read and its checks succeed.
Only then does the phone show **100 %**. No timer advances it.

A malformed MRZ, interruption or mismatch against a listed digest
prevents publication.
The checks establish consistency with EF.SOD. They do not establish
trust in the issuing country’s certificate chain. On an external reader the verified local
capture belongs to one [continuous insertion](pin-and-credentials.md#reader-insertion-controls).
The phone clears its live preview on losing focus. A verified local
preview can be restored for the same personal registration from
protected app storage excluded from backups. Removing or replacing
the identity clears the file. The app checks for revocation on return
to the foreground. Neither copy constitutes a RAPP grant.

The image reader follows the DG2 biometric template to the first
ISO/IEC 19794-5 facial image block and the DG7 template to its first
displayed signature. DG1, DG2 and DG7 share a reader that matches complete
ICAO Doc 9303-10 tags and limits each field to its parent. The viewer and
PDF signature reader require the declared record count to match and check
the first image's framing. A later template or another image never becomes
part of that field. Only JPEG can be embedded as a PDF signature.
Paired transfer also checks that the image decodes within 4,096 pixels on each axis and 1,048,576 encoded bytes.

On 28 December 2026 a Finnish passport on an ACR1581 connected to an
M1 Mac took 2.80 seconds for images and 2.76 seconds for the full read.
Both runs returned both images with matching data group hashes. Each
reported 111 increasing counts from 8% to 100% against a fixed total.
These single observations verify reader compatibility. They do not
predict iPhone NFC timing.
