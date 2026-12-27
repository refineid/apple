<!-- Copyright 2026 Petri Koistinen -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# iPhone NFC exchanges

## Which work needs the card

| Request | Data source | Live work |
|---|---|---|
| Show a saved identity | The selected Keychain generation | None |
| RAPP identity and certificate discovery | DocumentRegistry resolves the selected source | An external reader also checks publication on the current insertion |
| Set up a personal card | One new secure channel | Read identity, activation evidence, serials, missing issuer and eligible signing leaf |
| Web eID login | Selected authentication fingerprint | Compare the live authentication leaf before PIN 1, check activation and retries, then verify and sign |
| RAPP document signing | Current signing offer | Check the selected signing leaf, live eligibility and retry policy before PIN 2 |
| Another document on the same personal card channel | Leaves read in that session | Recheck policy and authorize each signature separately |

The identity stored on the phone survives field loss. The authenticated
channel, its evidence and its sequence counters do not. Losing the field
requires a new PACE exchange. A PIN change, blocked PIN, certificate
expiry or withdrawal of signing eligibility changes what the card can
do even if the certificate bytes stay identical.

See [document sources](document-sources.md), [RAPP](rapp.md) and
[the wire contract](../protocol/rapp-v26.12.26.md) sections 8.4 and 9.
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
4. With a Finnish citizen card, read EF.4332 if the same activation
   check established signing eligibility. Then read EF.TokenInfo (5032)
   for the full chip serial and printed number. Read EF.4336 on an
   issuer cache miss. Defer the root to document signing.
5. Store the identity and collect recovery status. Register the token.
   No PIN is presented in personal setup. A VERIFY status query has no
   PIN data. GET DATA reads credential attributes without sending a PIN.

## Reading two certificates

The CAN channel opens once. The initial SELECT confirms the application
before the first certificate read. Only a successful selection followed
by known reads on that same secure channel permits skipping an implicit
application select. Changing directories, a raw command, a channel error
or a key change clears that evidence. Each certificate needs its own
file selection. Keep the two PIN status checks between certificates so
a card ineligible for signing never pays for a signing certificate read.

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
  authentication and signing leaves on one new channel. It stops before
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
