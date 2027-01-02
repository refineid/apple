# Electronic signatures: signing and verification

How the Apple apps create qualified electronic signatures (PAdES-B-LTA and
XAdES-B-LTA), render visible PDF advice stamps, verify signed documents
(PAdES, XAdES, and CAdES), and source trust anchors from the EU Trusted
Lists.

The verifier is the Swift implementation of `refineid/core`'s shared design
([document-verification.md](https://github.com/refineid/core/blob/main/Documentation/architecture/document-verification.md)),
which is canonical for baseline levels, per-signature judgement, and the
failure taxonomy. This document owns the Apple-platform and Swift-engine
design: EU Trusted Lists bootstrap and caching, signing policy and pipeline,
visible PDF stamps, SecTrust path differences, UI presentation, tests, and
STPA controls.

## Where the code lives

| Piece | Code |
|---|---|
| EU Trusted List signers | `CardCore/Sources/CardCore/EuListOfTheListsSigners.swift`, `TrustedListSigners/` |
| Trusted-list parser & pivot resolver | `CardCore/Sources/CardCore/TrustAnchors.swift`, `TrustedLists.swift`, `TrustedLists+Pivots.swift`, `TrustedList*.swift` |
| Trusted-list fetch & cache | `Sources/App/TrustedListStore.swift`, `TrustedListStore+Fetch.swift`, `TrustedListStore+Cache.swift`, `TrustedListReader.swift`, `ShippedSignerTrustedListReader.swift` |
| Document signing pipeline | `Sources/App/DocumentSigner.swift`, `AsicSigner.swift`, `SignatureLevelPolicy.swift`, `SignDocumentModel*.swift`, `SignedDocumentName.swift`, `TimestampClient*.swift` |
| PDF & CMS signing primitives | `CardCore/Sources/CardCore/PdfIncrementalSigner*.swift`, `PdfSignaturePlaceholder.swift`, `PdfDocumentSecurityStore.swift`, `QualifiedDocumentCms*.swift` |
| Visible PDF stamps | `CardCore/Sources/CardCore/PdfStampRenderer.swift`, `StampMark.swift`, `Sources/App/StampStore.swift`, `StampSettingsView.swift`, `StampPlacement.swift`, `StampSpot.swift` |
| Verification entry & report | `CardCore/Sources/CardCore/DocumentVerification.swift`, `DocumentVerification+LongTerm.swift` |
| Format readers (PAdES / ASiC-E / CAdES) | `CardCore/Sources/CardCore/DocumentVerification+Pdf.swift`, `AsicVerification*.swift`, `DocumentVerification+Cades.swift`, `CadesArchiveTimestamp*.swift`, `CmsSignerVerification*.swift`, `TimestampTokenVerifier.swift` |
| Certificate path & evidence | `CardCore/Sources/CardCore/CertificatePath.swift`, `ChainMaterialCache.swift`, `ValidationEvidence.swift` |
| Verification model & screens | `Sources/App/VerifyDocumentModel*.swift`, `VerifyDocumentView.swift`, `VerifyQueuedDocumentsView.swift`, `VerifySignatureSection.swift`, `VerifyTrustedListsSection.swift` (`FEATURE_DOCUMENT_VERIFICATION`: on for macOS, iOS, and iPadOS) |

## Shared trust foundation: EU Trusted Lists

Signing and verification share one anchor source: the EU Trusted Lists
(ETSI TS 119 612).

### Shipped LOTL signers and no hardcoded CA roots

The app ships only the six certificates published in the Official Journal as
entitled to sign the EU List of the Lists (OJ C, C/2026/1944) under
`CardCore/Sources/CardCore/TrustedListSigners/`. `EuListOfTheListsSigners`
checks every DER file against its pinned SHA-256 fingerprint and omits any
that fails. These are end-entity list-signing certificates carried by no OS
root store; they bootstrap the lists and anchor no document signatures
themselves. No CA root is shipped.

The Finnish trusted list names DVV's issuing CAs directly (G4E, G4R, G3,
organizational and service CAs), and the Spanish list names Sectigo (Europe)
SL's qualified time-stamping CA directly; shipping root CAs would anchor
nothing the lists do not already anchor. The shared policy rationale is
recorded in `refineid/core`'s
[`crates/doc-sign/src/trust.rs`](https://github.com/refineid/core/blob/main/crates/doc-sign/src/trust.rs).

A fresh install has no anchor; signing and verifying both require fetching
the lists once so timestamp tokens and signer certificates can chain to
EU-listed services. Thereafter verification works offline from the verified
cache; signing still contacts the TSA and revocation endpoints.

Opening a document for signing starts the same trusted-list refresh as
verification. The review screen stays usable while the store checks its
cache and fetches missing or stale lists. This step sends no document or
card data. Signing still checks freshness before PIN 2 and joins any
refresh in progress.

### Parsing, pivot LOTLs, and freshness

`TrustedLists` and `TrustedList` parse the XML without touching the network:

- **Enveloped XAdES check.** A list is accepted only when `ds:SignedInfo`
  carries exactly two references, the `ds:KeyInfo` certificate named by
  `SigningCertificate` matches an entitled signer byte for byte, and the
  signature over `ds:SignedInfo` verifies before any reference digest is
  recomputed. Signer certificate validity and revocation are not consulted
  (publishing a newer list deprecates the old one).
- **Pivot LOTL walking.** On EU LOTL signer rotation,
  `TrustedLists+Pivots.swift` and `TrustedListStore+Fetch.swift`
  (`resolveListOfTheLists`) walk same-origin HTTPS pivot LOTLs from the
  shipped OJ signers to reach the current LOTL signers.
- **List timestamps.** ETSI TS 119 612 section 5.1.3 specifies UTC to
  whole seconds. The Apple and Core readers also normalize explicitly
  offset timestamps to UTC and drop fractional digits. They reject
  unzoned times because the issue, update and service status dates
  must identify instants independently of the reader's local timezone.
- **One-level pointers.** National lists are verified under the pointer
  certificates carried by the LOTL; pointers inside national lists are never
  fetched. Only EU member-state machine-processable pointers are followed.
- **Service roles and granted periods.** `CA/QC` services yield
  certificate-issuing anchors; `TSA/QTST` services yield time-stamping
  anchors. `TrustService.grantedPeriods` derives granted intervals from
  current status and full history (including Directive 1999/93/EC statuses
  and the 1 July 2016 cut-off).
- **Rollback rejection and national-list retention.** `TrustedListStore`
  (`@MainActor`, injected network/cache/reader/clock) fetches the LOTL
  (`https://ec.europa.eu/tools/lotl/eu-lotl.xml`) and up to four national
  lists concurrently through `SigningNetwork.get` (`.certificateMaterial`:
  public IPs only, two redirects, `TrustedList.maximumBytes` = 16 MiB).
  Stale or rolled-back LOTL and national lists are rejected. When a national
  list fetch fails or is rejected during refresh, the store retains the
  previously cached verified record for that territory
  (`settlingNationalLists` / `retainedNationalRecords`) rather than dropping
  its anchors.
- **Cache verification on every read.** Cached lists live in
  `Application Support/TrustedLists/` (`index.json` plus
  `<sha256-of-location>.xml`), outside Keychain and excluded from backups.
  Every load calls `TrustedLists.fromCache` and re-verifies every list
  signature before trusting a byte on disk.
- **Staleness and refresh triggers.** `TrustedListStore.verificationAnchors()`
  loads from cache and fetches only when empty (`RefreshFailure.offline` or
  `.unavailable`). `refreshIfNeeded()` runs when Verify appears and fetches
  when empty, past `NextUpdate`, or older than `maximumAge` (7 days).
  `refreshNow()` runs on explicit retry (one refresh at a time). When a
  cached list is past `NextUpdate` and refresh fails, its anchors still
  count (the operator's last published list), and the Verify screen surfaces
  the fetch time and failure so the holder knows the cache is stale. With no
  cache and no network, Verify refuses and never renders a verdict under
  empty anchors.

## Document signing

### Formats and pipeline

- **Formats:** A single PDF is signed in place with an incremental update
  (PAdES-B-LTA). Any non-PDF or mixed set of files is wrapped into one
  ASiC-E container (`.asice`, XAdES-B-LTA). Multiple PDFs are signed
  individually into one chosen output folder.
- **Pipeline order:**
  1. Pre-PIN-2 anchor check (in `.longTermOnly` builds): verify the signer
     certificate chains to an approved EU Trusted List issuing anchor before
     spending PIN 2 (inside the card session after reading the certificate
     and before `VERIFY`, or on RAPP before asking the phone to sign).
  2. Card signature with PIN 2 (entered locally for a local reader, or
     prompted strictly on the phone over RAPP—PIN 2 never crosses the wire).
  3. RFC 3161 signature timestamp (`TimestampClient`, 15-second per-document
     throttle, verified against EU `TSA/QTST` anchors).
  4. Long-term validation material (`ValidationMaterialCollector` fetches
     OCSP/CRL/AIA via `SigningNetwork` into PDF `/DSS` or XAdES
     `CertificateValues` / `RevocationValues`).
  5. Archive timestamp: PDF document timestamp whose TSA chain is complete
     in `/DSS`, or one `xadesv141:ArchiveTimeStamp` (EN 319 132-1 V1.3.1
     clause 6.3, table 2; never the 1.3.2 element) after `CertificateValues`
     and `RevocationValues` digesting the signed files and exclusively
     canonicalized XML properties in place.

The signing display names document preparation, trusted-list checks and
downloads, card reading, signer-certificate checks, signing, signature
timestamping, evidence collection, and the archive timestamp. On a paired
phone route, the Mac prompts the holder to continue on the phone when it
requests a certificate or signature.

### Build policy: `SignatureLevelPolicy`

Production builds create archival signatures only; development builds may
save lower baseline levels with explicit tagging. `SignatureLevelPolicy`
fixes the policy at compile time via `forBuild` (no runtime override):

- **Release and TestFlight (`.longTermOnly`):** Only PAdES-B-LTA and
  XAdES-B-LTA leave the signer. If the signer has no approved anchor
  (refused before PIN 2), or if validation material, the archive timestamp,
  or the TSA chain in `/DSS` / `CertificateValues` fails, the signature is
  refused with its reason and nothing is saved.
- **Debug (`.highestReached`, compiled only under `#if DEBUG`):** Saves the
  highest baseline level reached (`B-LT` if only the archive timestamp
  failed, `B-T` if validation material failed, `B-B` if the signature
  timestamp failed), informs the holder it is a development build and what
  it lacks, and appends `-dev-B-LT`, `-dev-B-T`, or `-dev-B-B` after the
  signing suffix.

### File naming, saving, and TSA settings

- **Best signature time naming (ETSI EN 319 102-1 clause 5.5):** Output
  files are named `<stem> - <localized "signed"> <UTC timestamp>` (colons
  replaced by hyphens), or `portfolio` for multi-file containers, using the
  signature timestamp's generation time (never a later document timestamp;
  virtual-card signatures without a timestamp use the clock). Re-signing a
  file whose name already ends with one or more signed-timestamp suffixes
  replaces that suffix with the new signature's timestamp rather than
  chaining duplicates.
- **Sign first, save after:** Signing runs in memory before opening the save
  panel (macOS) or export sheet (iOS). Cancelling the save or folder panel
  discards unwritten signatures immediately with no confirmation dialog
  (`SignDocumentModel+Discard.swift`); already-written files remain on disk.
  Replacing an original file (matched through symlinks, case-insensitively)
  is refused, and existing files in a batch destination folder are never
  overwritten.
- **Timestamp authority:** Default is `http://timestamp.sectigo.com/qualified`.
  On iOS (`FEATURE_TIMESTAMP_CONFIG`), Settings displays the authority
  address without its implicit `http://` prefix (bare addresses resolve to
  HTTP; explicit `https://` stays HTTPS).

## Visible PDF stamps

The shared visual advice stamp (`CardCore/Sources/CardCore/PdfStampRenderer.swift`)
matches `refineid/core`'s `crates/doc-sign/src/pades/stamp/`. It advises
the reader to verify the document's electronic signature (the cryptographic
signature, not the artwork, provides verification; see
[visible-signatures.md](https://github.com/refineid/core/blob/main/Documentation/architecture/visible-signatures.md)
for why RefineID rejects paper-imitation stamps, self-asserted page text,
and legal boilerplate):

- **Geometry and ink:** Outer radius 64 pt (1.8 pt stroke), separator radius
  48 pt (0.9 pt stroke), exactly two rings; red RGB `0.7765, 0.1569, 0.1569`.
- **Rotation:** Randomly chosen once in 5–15° counterclockwise at stamp
  creation and stored in the PDF signature appearance stream so saving or
  re-displaying never re-rolls the angle.
- **Typography:** `Helvetica-Bold`, kerning disabled to match PDF `Tj`
  advances.
  - Center: four lines at one shared size per locale (preferred 9 pt,
    uniformly fitted to 82% of inner diameter by widest visible glyph
    bounds, 4 pt line gap, horizontally and vertically centered on visible
    ink bounds).
  - Border: 4.8 pt over 156° of each semicircle, positioned by measured
    advances with even spacing, baselines centered on radius 56, separated
    by filled dots of radius 0.55.
- **Locale copy:**
  - `en`: `CHECK / DOCUMENT / ELECTRONIC / SIGNATURE` (FI above, SV below)
  - `fi`: `TARKASTA / ASIAKIRJAN / SÄHKÖINEN / ALLEKIRJOITUS` (SV above, EN below)
  - `sv`: `KONTROLLERA / DOKUMENTETS / ELEKTRONISKA / SIGNATUR` (FI above, EN below)
  - `et`: `KONTROLLI / DOKUMENDI / ELEKTROONILIST / ALLKIRJA` (EN above, FI below)
- **Sample generator** — `Scripts/render-stamp-samples.py [--include-pdf] [output-dir] [5..15]`
  renders the four current locales in PDFKit. Each PDF page is two inches
  square. The PNG has 1200 pixels on each side and records 600 dpi.
  The output directory defaults to the Desktop. Relative paths start at
  the caller's working directory. Use the optional flag to keep a PDF
  beside each PNG. Otherwise the PDFs stay in memory. The command stages
  the complete set and attempts to restore previous files after a write
  failure. Existing files must be ordinary files without additional hard
  links. Recovery errors leave hidden `.stamp-` files in that directory for
  inspection. Run `swift Scripts/TestArtwork.swift` to check the proofs
  in a temporary directory.
  The page uses [ISO 32000-1, section 8.3.2.3](https://opensource.adobe.com/dc-acrobat-sdk-docs/standards/pdfstandards/pdf/PDF32000_2008.pdf#page=123)
  default user units and a [classic cross-reference table, section 7.5.4](https://opensource.adobe.com/dc-acrobat-sdk-docs/standards/pdfstandards/pdf/PDF32000_2008.pdf#page=49).
- **Platform behavior (`FEATURE_PDF_STAMP`):** Enabled on macOS, iOS, and
  iPadOS, and disabled at runtime until the holder turns it on in Settings
  (`StampSettingsView` on macOS, `Settings.bundle` on iOS/iPadOS;
  `StampStore`). On macOS, `StampPlacement` and `StampSpot` place the
  advice stamp in clear space on the last page when available.

## Document verification

### Supported formats

`DocumentVerification.verify(document:)` and
`verify(detachedSignature:content:)` judge:

- **PDF (PAdES):** B-B through B-LTA, including post-signature change
  detection (`SignatureReport.changesAfterSigning`).
- **ASiC-E and BDOC containers (XAdES):** B-B through B-LTA. CAdES entries
  (`META-INF/*.p7s`, `.p7m`, `.p7c`) and timestamp assertions inside
  containers become `unsupported` rows that block `DocumentReport.isValid`.
  Ordinary ZIP archives (such as office documents) report no signatures.
- **Standalone CAdES (CMS SignedData):** Attached (`.p7m`) and detached
  (`.p7s`, throwing `Failure.detachedContentRequired` until paired with the
  signed content file) via `DocumentVerification+Cades.swift` and
  `CadesArchiveTimestamp.swift`, B-B through B-LTA.

The Swift verifier keeps `refineid/core`'s four borders: document bytes,
`TrustAnchors`, explicit `now` clock, and `ValidationEvidence` (document
evidence plus in-memory `ChainMaterialCache` card-read candidates; neither
ever becomes a trust anchor).

### SecTrust path differences vs `refineid/core`

`CertificatePath.anchored` evaluates one offline basic-X.509 SecTrust path
against the role- and period-filtered `TrustAnchors` (no network fetch;
`CertificatePath.isFitToSign` refuses non-end-entity signers, CA/CRL key
usage, or unhandled critical extensions). Four platform differences apply:

1. SecTrust checks each anchor certificate's own validity window at the
   validation time in addition to the trusted list's granted period.
2. Paths terminate at the exact anchor certificate bytes rather than RFC
   5280 name-and-key matching.
3. CA certificates whose SPKI algorithm is `id-RSASSA-PSS` cannot chain on
   Apple's SecTrust.
4. SecTrust returns one path rather than evaluating all anchored paths, so
   `refineid/core`'s cross-path key-compromise propagation across
   alternative anchored paths is not applied.

### Report and UI presentation

`VerifyDocumentModel` verifies offline under `TrustedListStore`'s anchors,
then queries live revocation (`withLiveRevocation`) only for path
certificates the document left unavailable, dropping stale results by
generation counter. When no anchors are cached, it first checks under
`TrustAnchors.empty` whether the file contains signatures so unsigned or
unreadable files say so before reporting missing trusted lists.

On iPhone/iPad (`VerifyDocumentView`) and macOS
(`VerifyQueuedDocumentsView`),
the verifier deliberately renders the individual decision facts rather than
one opaque overall badge:

- **Document card:** File name. Detached `.p7s` prompts `"Choose signed file…"`.
- **Signature card (per signature in document order):**
  - **Person row:** Signer common name; the trailing valid checkmark
    (`VerifySignatureSection.showsValidSignerIcon`) requires **both**
    `report.isValid && report.revocation == .good` (an unchecked revocation
    never gets the checkmark).
  - **Issuer:** Issuing CA name from the signer certificate.
  - **Document intact**, **Signature**, **Certificate chain**, and
    **Revocation** (bare mark when good, `"Revoked"`, `"Not checked"`, or
    spinner while live check runs).
  - **Changed after signing:** Shown when `SignatureReport.changesAfterSigning`
    is true (incremental updates after the signature revision).
  - **Signed at:** Best signature time (earliest anchored signature/document
    timestamp), `"Unproven"` for claimed time only, failing mark for broken
    token, or `"None"`.
  - **Archive timestamp:** Shown only when unproven or failed
    (`VerifySignatureSection.showsArchiveRow` hides passing archive
    timestamps to avoid repeating `"Long-term validity"`).
  - **Long-term validity:** Plain-language level summary
    (`VerifySignatureSection.levelValue`) rather than raw `"B-B"`–`"B-LTA"`
    codes:
    - B-LTA: `"Verifiable until <date>"` (UTC day 1 second before earliest
      archive-TSA chain `notAfter` or EU DSS 6.5.1 `CryptographicSuitability`
      algorithm expiry), `"Needs a new archive timestamp"` once expired, or
      `"Validity period could not be determined"` when unreadable.
    - B-LT: `"Validation data included, no archive timestamp"`.
    - B-T: `"Timestamped, no validation data"`.
    - B-B: `"Not timestamped"`.
  - **Unsupported signature:** `"The signature profile is not supported."`
    with failing mark (blocks `DocumentReport.isValid`).
- **Trusted-lists section:** Hidden during normal operation; appears only
  when a fetch failed and stored lists are missing or stale, showing the
  fetch time (or `"Not fetched"`), error reason, and Retry.

For independent third-party validation of signed documents (for example,
checking PAdES-B-LTA and XAdES-B-LTA outputs outside RefineID), reference
online validation services are available at the
[DVV validation service](https://dvv.fineid.fi/fi/validation) and the
[European Commission eIDAS validation tool](https://eidas.ec.europa.eu/efda/validation-tool).

If any future screen displays a single EN 319 102-1 summary status, it must
keep the fact rows visible underneath and use the canonical phrasing:
`"Signature validates"` (`TOTAL-PASSED`), `"Signature does not validate"`
(`TOTAL-FAILED`), `"Cannot validate signature"` (`INDETERMINATE`), and
`"Not checked"` (validation did not run). Never claim legal qualification
status in the report (eIDAS Articles 25(1) and 32(2)).

## Tests

| Suite | Coverage |
|---|---|
| `EuListOfTheListsSignersTests` | Six shipped OJ C/2026/1944 DERs match pinned SHA-256 fingerprints. |
| `TrustedListTests`, `+Anchoring`, `+Refusals`, `+Pivots` | Enveloped XAdES, pointers, pivot LOTL walking, granted periods, bounds, refusals. |
| `TrustedListStoreTests`, `+Rollback`, `TrustedListHuskCacheTests` | Cache-first load, offline refusal, rollback rejection, national-list retention, explicit refresh. |
| `DocumentVerificationTrustTests`, `ProfilesTests`, `RevisionTests`, `RowsTests`, `ReviewTests`, `HardeningTests*` | Anchoring, timestamps, revocation timing, post-signature changes, hardening fixtures. |
| `AsicVerificationTests`, `+Cades`, `TimestampTokenVerifierTests` | ASiC-E/BDOC containers, XAdES references, attached/detached CAdES, RFC 3161 tokens. |
| `VerifyDocumentModelTests`, `VerifyTrustedListsSectionTests`, `VerifyArchiveRowTests`, `VerifyWordingTests` | Model phases, live revocation, archive row visibility, UI wording. |
| `DssGateExportTests` & `Scripts/dss-gate.py` | End-to-end EU DSS 6.5.1 B-LTA validation of produced PAdES and XAdES signatures. |

## STPA

### Signing

- **Controller:** Signing pipeline; **Control action:** save a signed
  document; **Feedback:** pre-PIN-2 anchor lookup and evidence collector
  result.
- **UCA:** A Release/TestFlight build saves a signature that cannot be
  validated after certificate expiry, or a Debug lower-level document passes
  as archival.
- **Control constraint:** `SignatureLevelPolicy.forBuild` compiles
  `.longTermOnly` in Release/TestFlight (refusing before PIN 2 when the
  signer lacks an EU anchor, and refusing on any missing validation/archive
  material); Debug builds tag lower-level outputs with `-dev-B-{LT,T,B}` and
  display a development notice.

### Verification

Inherits `refineid/core`'s loss L-6 and hazard H-8 (acting on an invalid
signature or rejecting a valid one; reporting unestablished facts or hiding
unjudged signatures). Core's `document-verification.md` holds the full
table; the Apple shell and Swift reader enforce:

| Id | Controller | Unsafe control action | Hazard | Constraint |
|---|---|---|---|---|
| UCA-106 | Verifier | Omits an unreadable signature or document timestamp. | H-8 | CC-110: unreadable signature becomes an `unsupported` row blocking `DocumentReport.isValid`; unreadable document timestamps stay in `documentTimestamps`. |
| UCA-107 | Verifier | Reports live revocation good while chain is unverified. | H-8 | CC-111: `withLiveRevocation` returns unchanged unless `chainVerified`. |
| UCA-109 | Shell | Renders a verdict from stale/missing lists without saying so. | H-8 | CC-113: `TrustAnchors.fetchedAt` is carried; failed refresh shows fetch time (or `"Not fetched"`) and Retry; empty cache + no network refuses. |
| UCA-110 | Verifier | Judges under an anchor outside its granted period. | H-8 | CC-114: `TrustAnchors.certificates(for:at:)` filters by role and granted period at validation time. |
| UCA-111 | Shell | Renders a claimed time or unjudged signer as established. | H-8 | CC-115: `TimestampState` and `ValidationTime` separate claims from proofs; UI labels `"Unproven"` / unsupported. |
| UCA-112 | List reader | Accepts anchors from an unentitled list or edited cache file. | H-8 | CC-116: `EuListOfTheListsSigners` pins six OJ fingerprints; `TrustedList.read` verifies `ds:SignedInfo` before digesting references; `TrustedLists.fromCache` re-verifies every cached file on every load. |
| UCA-113 | Shell | Accepts stale/rolled-back lists silently. | H-8 | CC-117: `TrustedListStore` rejects rolled-back lists, retains prior verified national lists on failure, and surfaces failed refresh on stale caches. |
| UCA-114 | List reader | Anchors a service outside its granted history period. | H-8 | CC-118: `TrustService.grantedPeriods` walks full status history. |
| UCA-115 | List reader | Follows pointers or reads lists without bound. | H-8 | CC-119: one-level pointer traversal; `TrustedList.maximumBytes` = 16 MiB; named bounds on pointers, services, history, and identities. |

## References

- `refineid/core`: [`Documentation/architecture/document-verification.md`](https://github.com/refineid/core/blob/main/Documentation/architecture/document-verification.md),
  [`Documentation/architecture/visible-signatures.md`](https://github.com/refineid/core/blob/main/Documentation/architecture/visible-signatures.md),
  [`crates/doc-sign/src/trust.rs`](https://github.com/refineid/core/blob/main/crates/doc-sign/src/trust.rs),
  [`crates/doc-sign/src/pades/stamp/`](https://github.com/refineid/core/tree/main/crates/doc-sign/src/pades/stamp).
- OJ C, C/2026/1944 (six EU LOTL signers).
- ETSI TS 119 612 (Trusted Lists), EN 319 102-1 (Validation), EN 319 122-1
  (CAdES), EN 319 132-1 (XAdES), EN 319 142-1/-2 (PAdES), EN 319 162-1
  (ASiC); RFC 5280, RFC 3161, RFC 6960; ISO 32000-1.
- External reference validation services:
  [DVV validation service](https://dvv.fineid.fi/fi/validation),
  [European Commission eIDAS validation tool](https://eidas.ec.europa.eu/efda/validation-tool).
- [references.md](../references.md) for governing precedence.
