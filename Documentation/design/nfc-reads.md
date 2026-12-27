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
[the wire contract](../protocol/rapp-v26.12.27.md) sections 8.4 and 9.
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
5. Store the identity and collect recovery status. Register the token.
   No PIN is presented in personal setup. A VERIFY status query has no
   PIN data. GET DATA reads credential attributes without sending a PIN.

## Recognizing a returning card for Web eID

The iPhone can bind a Finnish personal card to the authentication leaf
it read during setup. It retains the exact serial octets in the same
protected Keychain record if the complete field fits in the first 32
bytes of EF.TokenInfo. An ASCII serial and a binary serial can have the
same printed representation. The comparison uses the original octets.

For a fresh paired Web eID request, capture that registration before the
PIN 1 prompt. On a newly opened CAN channel, select EF.5032 and read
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

## When the signing certificate is needed

With a cached issuer, a 1,066-byte authentication certificate and a
905-byte TokenInfo, the expected setup comprises 26 exchanges.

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

A paired request for the first document can need a card tap. The phone
checks the registered authentication leaf and PIN 2 eligibility, then
reads the signing leaf on that same channel. Only a successful selection
and known reads permit skipping another application select. A directory
change, raw command, error or key change invalidates that evidence.
Expiry, a different registration or a lost continuous offer invalidates
the selected leaf. The signature operation checks the live card again.

For a short protected reply, 256 bytes minus the 18 bytes for the data
objects leave room for fourteen complete 16-byte blocks. One byte is
required for padding. A 223-byte read therefore fits in one response.
A FINEID certificate can start at this size. The DER header bounds all
following requests. A length refusal retries that offset at 128 bytes.
A positive short reply contributes its actual bytes. A truncated object
is never returned as complete.

## Measuring a development phone

Use the release manager's development build and an unlocked test phone
with a known personal card. Run one foreground mode at a time through
devicectl with console output. Leave credentials on the phone.

- `--prime` repeats setup including storage and registration.
- `--nfc-read-check` compares the stored identity, the serial and the
  authentication leaf and any registered signing leaf on one new channel. It stops before
  any PIN, signature or registration. The two serial measurements are
  experiments. Normal login does not perform both.

Each `nfc-frame` line describes one exchange observed at the transport
boundary. Times are monotonic milliseconds. The start is relative to
the opening of the measurement channel. Byte counts include status
bytes and secure messaging where applicable. A following `nfc-read`
line describes the complete logical file or status request, its payload
size and its inner status. A single logical command may need several
transport exchanges. PACE and protected payloads, response values and
retry counts are omitted. Only the two debug probes install this observer.

The `nfc-io` summaries count exchanges and total time waiting inside
the transport. This includes CryptoTokenKit, NFC and chip processing.
The difference from elapsed time includes local computation, scheduling
and instrumentation. These timings do not measure raw RF bit rate.
