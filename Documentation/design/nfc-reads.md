<!-- Copyright 2026 Petri Koistinen -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# iPhone NFC exchanges

## Which work needs the card

| Request | Data source | Live work |
|---|---|---|
| Show a saved identity | The selected Keychain generation | None |
| RAPP identity and certificate discovery | DocumentRegistry resolves the selected source | An external reader also checks publication on the current insertion |
| Set up a personal card | One new secure channel | Read identity, activation evidence, serials and a missing issuer |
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
2. Select the master file and EF.CardAccess. Read its advertised suite.
   MSE:Set AT selects the PACE parameters. Four GENERAL AUTHENTICATE
   commands exchange the encrypted nonce, mapping data, ephemeral keys
   and confirmation tokens. The secure channel selects the eID application.
3. For setup, read EF.4331. Use the authentication certificate date and
   the card's credential status and change records to decide activation.
   An unavailable identity is never treated as a successful read.
4. Read EF.TokenInfo (5032) to bind the full chip serial. The printed
   number is for display. Read EF.4336 on an issuer cache miss. Leave the
   signing leaf and root for the first document. Positive PIN 2 evidence
   allows later discovery without claiming that the leaf exists.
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
card on 2026-12-27 timed the following phases in order. All rows after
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
in [issue #138](https://github.com/refineid/apple/issues/138). Combining the opening phase with the
independent short read gives **11 exchanges and 3,167.7 ms** as an
estimate. The short read ran after the login match. A separate fresh
run is needed to measure recognition alone. This estimate excludes
acquisition and phone processing. It cannot predict a full login.

On citizen setup the authentication leaf, confirmed activation and
selected application must already belong to this CAN channel. Calls
20 through 25 then become a selection and a single 32-byte read on
the measured layout. A serial that crosses the boundary requires
continuation and complete validation. Only a serial wholly inside
the first window enables the later shortcut. Invalid versions and
truncated fields fail setup.

With a cached issuer and healthy PINs, call 26 can also be omitted.
That gives **21 expected exchanges** on this layout, or 22 when
recovery status is needed. The 26-command table remains the measured
baseline. No timing for the changed setup is inferred from that table.

## Reader measurements for the shorter setup

On 2026-12-27 an ACR1581 NFC pad on an M1 Mac read the same Finnish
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
status and cannot authorize login or signing. Measure the same path
on the phone before comparing it with the iPhone baseline above.

## When the signing certificate is needed

Three measured personal setups on one iPhone took 26 exchanges each
with a cached issuer, a 1,066-byte authentication certificate and a
905-byte TokenInfo.

| Calls | Purpose |
|---|---|
| 1 through 9 | Select MF and CardAccess, read parameters, start PACE, exchange four messages and select the eID application |
| 10 through 15 | Select EF.4331 and read all five chunks |
| 16 through 19 | Read the status and change record for each PIN. Both contribute to activation even for PIN 1 login |
| 20 through 25 | Select EF.5032 and read TokenInfo |
| 26 | Read PUK attributes for recovery. No PUK is submitted |

This is a budget for one layout. File selection fallbacks, different file
lengths or a missing issuer change the count. One development trace spent
about 950 ms on a reselect, two signing file selections and six chunks
of EF.4332. Deferring the entire group includes the reselect. Counting the
reselect as an additional saving would count one exchange twice.

| Median over three repeat setups on the same card | Earlier | Deferred signing |
|---|---:|---:|
| Exchanges | 37 | 26 |
| Bytes sent and received | 5,170 | 3,527 |
| Acquire the card | 349 ms | 1,459 ms |
| PACE and protected reads | 5,911 ms | 4,735 ms |
| Request through registration | 6,355 ms | 6,259 ms |

The new runs also used the larger first chunk and reused the verified
application selection. Waiting for the card took longer in two of them.
Keep acquisition separate when comparing changes to the card commands.
The medians describe one setup and do not predict website login time.

A paired request for the first document can need a card tap. The phone
checks the registered authentication leaf and PIN 2 eligibility, then
reads the signing leaf on that same channel. Only a successful selection
and known reads permit skipping another application select. A directory
change, raw command, error or key change invalidates that evidence.
Expiry, a different registration or a lost continuous offer invalidates
the selected leaf. The signature operation checks the live card again.

## One personal card setup, command by command

This is the second of the three setup runs above. It took **4,563.8 ms
inside the transport**. One row is one exchange. Offsets and lengths
are decimal file bytes after unwrapping. File and credential references
are hexadecimal. The table omits response contents and handshake data.

| # | Command | Wait (ms) | Why the phone sent it |
|---:|---|---:|---|
| 1 | SELECT MF | 18.0 | Start at the master file so the next selection has a known parent. |
| 2 | SELECT EF.CardAccess (011C) | 16.4 | Select the file advertising the card's PACE parameters. Selection alone returns no file contents. |
| 3 | READ BINARY 0, up to 128 | 18.8 | Read 42 bytes and choose a supported suite and domain. The ATR alone cannot supply this decision. |
| 4 | MSE:Set AT | 31.2 | Tell the card which suite, credential reference and domain to use for this session. |
| 5 | GENERAL AUTHENTICATE, nonce | 55.0 | Obtain the fresh encrypted nonce for this run. |
| 6 | GENERAL AUTHENTICATE, mapping | 1,302.7 | Establish the session-specific group generator using the nonce. |
| 7 | GENERAL AUTHENTICATE, agreement | 1,114.0 | Exchange fresh public keys using that generator and establish the shared secret. |
| 8 | GENERAL AUTHENTICATE, confirmation | 56.7 | Confirm the exchange before relying on protected messages. |
| 9 | SELECT eID application | 71.6 | Enter the application under secure messaging. Its selection survives the following file reads. |
| 10 | SELECT EF.4331 | 73.4 | Select the authentication certificate. The signing certificate and issuing CA have separate files. |
| 11 | READ BINARY 0, 223 | 125.6 | Read the DER header and first part of the certificate together. Its declared length is 1,066 bytes. |
| 12 | READ BINARY 223, 223 | 129.2 | Continue at the first unread byte, covering bytes 223 through 445. |
| 13 | READ BINARY 446, 223 | 125.7 | Fetch bytes 446 through 668 under the same file selection. |
| 14 | READ BINARY 669, 223 | 126.4 | Fetch bytes 669 through 891. The next offset is 892. |
| 15 | READ BINARY 892, 174 | 119.7 | Finish the one DER object exactly. No extra end-of-file probe is needed. |
| 16 | VERIFY status, PIN 1 (11) | 108.9 | Resolve the credential numbering and observe PIN 1 status without presenting a PIN. |
| 17 | GET DATA, PIN 1 (11) | 99.5 | Inspect the factory change record. A retry count alone cannot show whether setup completed. |
| 18 | VERIFY status, PIN 2 (82) | 97.3 | Observe the other credential's independent state. This does not read a signing certificate. |
| 19 | GET DATA, PIN 2 (82) | 98.9 | Detect a partially activated card before allowing publication. |
| 20 | SELECT EF.5032 | 69.7 | Switch to TokenInfo within the selected application. No further application selection is needed here. |
| 21 | READ BINARY 0, 128 | 119.9 | Start the generic DER reader. The version and complete serial already fit within the first 32 bytes on this card. |
| 22 | READ BINARY 128, 223 | 125.9 | Continue the current full-object parser at byte 128. A bounded serial match can stop before this read. |
| 23 | READ BINARY 351, 223 | 126.0 | Read the next distinct range of the same object. It contributes no extra serial bytes here. |
| 24 | READ BINARY 574, 223 | 125.4 | Continue through byte 796 for the full parser. A serial lookup has no consumer for this range. |
| 25 | READ BINARY 797, 108 | 115.6 | Finish the 905-byte object. The last four reads are avoidable when only the complete serial is required. |
| 26 | GET DATA, PUK (83) | 92.3 | Complete the recovery report after storing the identity. Both PIN results were already available in this session. |

[ICAO Doc 9303 Part 11, section 4.4](https://www.icao.int/publications/documents/9303_p11_cons_en.pdf#page=31)
describes the four PACE messages. Mapping and agreement occupied
2,416.7 ms in this run. They use the same instruction for different
steps. A registered identity cannot replace any of those messages when
opening a fresh channel.

[DVV S4-1, section 8.1.11](https://dvv.fi/documents/16079645/17324992/S4-1v42.pdf/fa2ea46c-4161-9b93-628e-5328a9cd043f?t=1769167213958#page=46)
defines the authentication file as one DER-encoded certificate. Secure
messaging, padding and status bytes add transport cost outside that
object. The issuer cache hit saved a further file read in this run.

Across the three setups the median combined wait for calls 16 through
19 and 26 was **501.7 ms**. Only call 26 was solely for the recovery
report. [FINEID activation policy](pin-and-credentials.md#fineid-activation-before-pin-use)
uses evidence for both PINs before publishing a new identity. No PIN
or PUK value was sent.

## Why protected FINEID reads stop at 223 bytes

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

These measurements establish that 223 bytes work on the tested card.
The [Swift certificate path][channel] splits larger short reads and rejects
extended certificate commands locally. Testing a larger logical read through that
path cannot establish whether a current card accepts a single extended
read. [Issue #136](https://github.com/refineid/apple/issues/136) tracks
the read-only hardware comparison, including transport exchange counts
and where a refusal occurs.

[chip]: https://dvv.fi/documents/16079645/17324992/S4-1v42.pdf/fa2ea46c-4161-9b93-628e-5328a9cd043f?t=1769167213958#page=23
[read]: https://dvv.fi/documents/16079645/17324992/S1v42_v1.2.pdf/8d7fec4e-dbde-ca4e-46e7-0ecda1a95b3b?t=1778587648052#page=13
[retrieval]: https://dvv.fi/documents/16079645/17324992/S1v42_v1.2.pdf/8d7fec4e-dbde-ca4e-46e7-0ecda1a95b3b?t=1778587648052#page=75
[apple-length]: https://developer.apple.com/documentation/cryptotokenkit/tksmartcard/useextendedlength
[chunk]: ../../CardCore/Sources/CardCore/ReadChunkLength.swift
[channel]: ../../CardCore/Sources/CardCore/SecureMessagingChannel+Command.swift

## Measuring a development phone

Use the release manager's development build and an unlocked test phone
with a known personal card. Run one foreground mode at a time through
devicectl with console output. Leave credentials on the phone.

- `--prime` repeats setup including storage and registration.
- `--nfc-recognize` uses the selected citizen registration and a fresh
  channel. Count the `pace` and `recognition` phases independently.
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

The [Core reporting plan](https://github.com/refineid/core/issues/141)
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
ends the read. FINEID certificates and attached readers keep short reads.

Measure the real route with `--nfc-image-check` after registering a
personal Finnish card. The development probe logs exchange sizes and
timings. Add `--preview-only` to check restoration of the verified portrait
without opening NFC. Keep all document content on the device.

## The 41-reply preview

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

The first SELECT comes from the travel request and the second from
the general EF.CardAccess reader. Consolidating them here would save
one short exchange. EF.SOD accounts for eleven exchanges but less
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
