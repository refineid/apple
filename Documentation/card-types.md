# FINEID card types, by answer to reset

The tables combine DVV's *Technology note - ATR/ATS bytes* v1.0,
12 August 2024, with [FINEID S4-1 v4.2 sections 3.3.1 and 3.3.2](https://dvv.fi/documents/16079645/17324992/S4-1v42.pdf/fa2ea46c-4161-9b93-628e-5328a9cd043f#page=10)
and reader observations. An exact historical match names a variant.
When only the generation is known, the label stops at that generation.

## Citizen eID cards

| Card | In production | Contact ATR |
|---|---|---|
| Thales MultiApp v5.1 (FINEID S4-1 v4.2) | Listed in the 2025 profile | `3B 7F 96 00 00 80 31 B8 65 B0 85 05 10 24 12 24 60 82 90 00` |
| Thales MultiApp v5.0 (FINEID S4-1 v4.0) | 2023-03-13 -> | `3B 7F 96 00 00 80 31 B8 65 B0 85 05 00 11 12 24 60 82 90 00` |
| Gemalto MultiApp v4.2 (FINEID S4-1 v3.1) | 2021-01-11 - 2023-03-12 | `3B 7F 96 00 00 80 31 B8 65 B0 85 04 02 1B 12 00 F6 82 90 00` |
| Gemalto MultiApp v3.0 (FINEID S4-1 v3.0) | 2017-01-01 - 2021-01-10 | `3B 7F 96 00 00 80 31 B8 65 B0 85 03 00 EF 12 00 F6 82 90 00` |
| Setec SetCOS 5.1.X | legacy | `3B 7B 00 00 00 80 62 00 51 56 46 69 6E 45 49 44` |

The MultiApp cards publish a contactless ATS of
`14 78 77 95 02` followed by the same historical bytes as their contact
ATR. Setec has no contactless interface.

## Social welfare, health care and organizational cards

| Card | In production | Contact ATR |
|---|---|---|
| Idemia Cosmo X (FINEID S1 v5.0) | ~2025 -> | `3B DD 96 00 80 31 FE 45 00 31 B8 64 04 29 EC C1 73 94 01 80 83 49` |
| Idemia ID.me IDeal Citiz 2.17-i (FINEID S1 v4.0) | 2019-12-17 -> | `3B DD 96 00 80 31 FE 45 00 31 B8 64 04 29 EC C1 73 94 01 80 82 48` |
| Oberthur Cosmo v7 IAS-ECC | ~2010 - 2019-12-16 | `3B DF 96 00 80 31 FE 45 00 31 B8 64 04 29 EC C1 73 94 01 80 82 90 00 00` |
| Segenmark FINEID | legacy | `3B 7B 18 00 00 80 62 01 54 56 46 69 6E 45 49 44` |

Two printed examples need care when reading this table.

- The contact Oberthur row above ends in `00` as published. ISO/IEC
  7816-3 section 8.2.5 gives `DA` for TCK over that body. The printed
  frame fails validation. A synthetic frame with that check byte
  exercises the historical match in tests.
- The note lists `3B 89 80 01 00 31 B8 64 04 29 EC C1 73 94 01 80 83`
  as contactless Cosmo X data. Its first byte cannot be the ATS length
  and the declared ATR historical count disagrees with the frame.

The [FINEID S1 v4.0 organizational profile, sections 1 and 2.1](https://dvv.fi/documents/16079645/17324992/S1v40.pdf/371dd739-0962-c6a5-04d9-288ad5183cae#page=4)
gives the ID.me contactless ATR `3B 89 80 01 80 57 43 49 54 49 5A 32 31 91`.
Its complete history encodes the issuer data `CITIZ21`. Both documented
interfaces identify an organizational card and rule out travel CAN entry.

A Cosmo X organization card read here on 2026-08-07 confirmed the row:
the PC/SC-synthesized contactless answer was

    contactless   3B 8D 80 01 00 31 B8 64 04 29 EC C1 73 94 01 80 83 04

whose historical bytes are exactly the ones the note documents, so the
exact-match path names it. The certificate layout these cards publish is
FINEID S4-2 v4.0: the same EF.4331 authentication leaf and EF.4334 root
as S4-1, the issuing CA in EF.4333 rather than EF.4336, and the
signature leaf under DF.ESIGN (5016) rather than flat under the
application. The certificate slots list both homes and the card's
SELECT answer decides, so no table lookup gates the read.

## The v5.1 observation

Read on 2026-07-27 from an ACS ACR1581U, both interfaces of the same
card:

    contact       3B 7F 96 00 00 80 31 B8 65 B0 85 05 10 24 12 24 60 82 90 00
    contactless   3B 8F 80 01 80 31 B8 65 B0 85 05 10 24 12 24 60 82 90 00 22

Against the note's Thales MultiApp v5.0 row, two bytes differ:

    v5.0          80 31 B8 65 B0 85 05 00 11 12 24 60
    measured      80 31 B8 65 B0 85 05 10 24 12 24 60
                                       ^^ ^^

The 2025 profile identifies the second row as MAV5.1. The program
version and chip ID are `10 24`. Both platforms report OS version `05`
and share the `FineidCardModel.thalesMultiAppV5` capability profile.

## Matching and travel access

The ISO/IEC 7816-3 parser checks TS, each announced interface group,
the historical count and the check byte when required. An `80` in an
interface group has no bearing on the start of the historical bytes.
A [PC/SC Part 3](https://pcscworkgroup.com/Download/Specifications/pcsc3_v2.01.09.pdf#page=26)
prefix is a transport hint only.

The card name comes from the validated history. A stored credential
requires a recognized travel-capable model in the selected slot. The
parser walks the complete COMPACT-TLV history before combining service
data with the pre-issuing fields. Missing or conflicting fields cannot
authorize an automatic attempt. A known non-travel card or a malformed
reported ATR blocks even a manual attempt. With no ATR or an unknown
model, manual entry remains available. Automatic reads retain the selected
slot, insertion ID and original history. The reader checks the live history
again inside the session after any reset and before sending a command.
Selection changes cancel pending automatic work. An image read that uses
a remembered credential keeps the authorization of the details read.
Retiring the insertion revokes that authorization even when its replacement
has the same history.

Setup uses application discovery for an absent ATR or a well-formed
unknown model. A malformed reported frame cannot select a setup credential.
A live framing error is a reader failure, distinct from a positive
identification of a card without travel data.

## Other field observations

- **Finnish passport** — The 2026-12-19 contactless observation
  `3B 8C 80 01 80 31 D8 65 B0 85 05 00 11 82 90 00 32` has
  a v5 identifier and no EF.DIR. On iOS passports require manual entry.
- **EstEID 2025:** On contactless NFC, `DF.DD / EF.5007` is read inside
  CAN-PACE secure messaging after selecting the PKCS#15 application, using
  confirmed-EOF binary reads. Qualified signature certificates live under
  `ADF2/3421` (with `"QSCD Application"` AID fallback), and `SELECT eMRTD`
  answers `6A 82` or `6A 86`, which `CardCore` surfaces as
  `CardOperationError.travelDocumentNotPresent`.
- **Mute / unseated cards:** Readers reporting `TKSmartCardSlot.State.muteCard`
  (`SCARD_STATE_MUTE`) or an empty ATR on a present slot are surfaced via
  `ReaderSlotDiagnosis.cardMute` distinctly from responsive non-FINEID cards or
  empty readers.
