# Testing and Verification Strategy

This document defines the testing philosophy and the tiered verification and release quality gates for RefineID.

## Philosophy: Intent, Integrity, Impact

Trust is the product tests bring. Every test must have **intent**, **integrity**, and **impact**, grounded in empirical software verification and systems safety research:

1. **Integrity — Oracle Strength, Checked Coverage, and Determinism**
   - **Coverage without strong assertions is hollow:** Inozemtseva and Holmes ([inozemtseva2014coverage](references.md#inozemtseva2014coverage)) and Schuler and Zeller ([schuler2011checked](references.md#schuler2011checked)) showed that executing code paths correlates poorly with catching faults unless those paths flow into strict assertions (*checked coverage*). Zhang and Mesbah ([zhang2015assertions](references.md#zhang2015assertions)) confirmed that assertion density and specificity—not raw line execution—drive fault detection.
   - **Flakiness destroys trust:** Luo et al. ([luo2014flaky](references.md#luo2014flaky)) showed that non-deterministic tests train engineers to distrust and ignore failures.
   - **Independent oracles expose implementation assumptions:** Validating outputs with an independent implementation (`Scripts/dss-gate.py` with EU DSS, and shared conformance vectors across Swift and Rust) catches single-implementation habits, while recognizing that shared specification blind spots still require specification review ([knight1986experimental](references.md#knight1986experimental)).
2. **Intent — Specification Traceability & Hazard Constraints**
   - In STPA ([leveson2012engineering](references.md#leveson2012engineering)), testing code against its own structure only proves the code matches itself. A test has intent when it verifies a specification predicate, protocol vector, or STPA controller constraint (`CC-n`)—stating what must hold or never happen independent of how the function is written, with a single clear reason to fail.
3. **Impact — Fault Coupling & Consequence**
   - Just et al. ([just2014mutants](references.md#just2014mutants)) showed that effective tests are coupled to plausible semantic faults at state transitions and boundaries, whereas tautological tests (asserting mocks or trivial wiring) add maintenance cost with near-zero fault sensitivity.
4. **Trust — Calibrated Assurance**
   - In high-assurance engineering, the output of verification is justified confidence (assurance): a passing suite means the guarded invariants hold, and a failing test means a real invariant broke.

## Test frameworks and isolation

Unit and integration tests use Swift Testing (`import Testing`, `@Test`,
`#expect`, and `#require`). XCTest remains the framework for XCUIAutomation
and Apple APIs that require it, such as XCTest performance measurements.
The current XCTest target is `RefineIDUITests`; the framework-policy gate
scans `Tests`, `CardCore/Tests`, `PKCS11Bridge/Tests`, and
`HardwareHarness/Tests` and rejects XCTest
imports in ordinary test sources there. A separate performance-only
target requires an explicit update to that boundary. This follows
[Apple's testing guidance](https://developer.apple.com/documentation/xcode/testing).

Swift Testing schedules tests concurrently. Suites that mutate process-wide
state, swizzle a shared API, or share a credential fixture must coordinate that
resource explicitly; adding `.serialized` to unrelated suites does not
serialize them with one another. Preserve setup, teardown, and asynchronous
completion ownership when migrating a suite.

Assertions must not interpolate secrets or candidate credential lengths,
including on failure. Compute a Boolean before using an introspecting
assertion macro for a secret-bearing comparison, then assert that Boolean
with a generic message. Fixtures, thrown errors, screenshots, and result
attachments must obey the same secrecy rules as production code.

Xcode test plans, test-host isolation, and `.xcresult` artifacts apply to both
frameworks. `RefineIDTests` runs in `RefineIDTestHost`, not the installed app.
UI automation stays in its separate plan and runs inside a headless guest.

### Source layout and project structure

- `CardCore/` is a platform-independent local SwiftPM package (no UI).
- `Tests/CardCoreTests/` is a native Xcode unit-test target (testing public
  API only) alongside the SwiftPM package tests so one committed Xcode scheme
  runs identically locally and in Xcode Cloud without relying on SwiftPM
  `@testable` resolution.
- `RefineID.xcodeproj` is hand-maintained (`objectVersion 77`,
  folder-synchronized groups) with no project generator.

## Bounded Apple test processes

`Scripts/RunAppleTests.py` runs only `xcodebuild test`; it is not a build,
signing, archive, or installation entry point. The existing test selectors,
plans, and destinations are passed through unchanged. By default
`Scripts/test.py` and `Scripts/RunAppleTests.py` use a separate
[temporary build directory](process/macos-vm.md#keep-build-products-temporary)
for each worktree. Run `python3 -B Scripts/BuildPaths.py derived-data`
or `python3 -B Scripts/BuildPaths.py spm` to print the paths. The
`REFINEID_APPLE_DERIVED_DATA` and `REFINEID_APPLE_SPM_CACHE` overrides
apply to the test gate, including `repeat`. The app test supervisor
accepts DerivedData only inside the checkout or the user's temporary
RefineID cache.

Each supervised test process has a 15-minute execution deadline, including its build,
runner initialization, and result finalization. Completion and cancellation
use operating-system notifications rather than process-status polling.
A missed deadline fails with status 124. SIGINT and SIGTERM cancel the run;
ordinary child failures retain their exit status. Cleanup first terminates,
then force-kills after a bounded grace period, only the invocation's private
process group and newly started executables inside its exact derived-data
build-products directory. Preexisting processes and other worktrees are not
cleanup targets. The supervisor never resets global test-manager services,
simulators, or the installed application.

Child stdout and stderr remain visible. Supervisor diagnostics contain no
command arguments, device identifiers, or captured test output. A timeout is
a failed verification, never a retry or a substitute successful result.
`Scripts/TestRunAppleTests.py`, `Scripts/TestCheckTestFrameworks.py`, and
`Scripts/TestTartUITests.py` exercise synthetic processes and isolated source
fixtures during the commit and push tiers.

## Overview of Tiers

| Tier | When | Gate / Tool | Scope & Objectives |
| --- | --- | --- | --- |
| **1. Commit** | Every local commit | `Scripts/test.py commit` (`pre-commit`) | Checks staged whitespace, exercises the quality receipt gate when its files change, runs the testing-tool suites with the framework-policy gate, and runs lint against the exact staged Git tree. |
| **2. Push / PR** | Every local push / PR update | `Scripts/test.py pr` (`pre-push`) | Requires a clean checkout and runs gate/tooling tests (`TestQualityReceipt.py`, `TestTestGate.py`, `TestDocumentationGate.py`, `TestSafariContentScript.mjs`), lint, `CardCore` and `PKCS11Bridge` Swift packages, generic iOS build, and macOS `RefineIDTests` plus the CardCore virtual-card suites. |
| **3. Release / Full** | Before TestFlight / App Store & major changes | `Scripts/test.py release` + `candidate` | Runs all `pr` steps plus iOS simulator `RefineIDTests`, `CardCoreTests`, `RappIntegrationTests`, simulator BLE/offer-handoff tests, `Scripts/dss-gate.py`, and release-manager CLI tests; `candidate` verifies archive export, entitlements, and zero-log exclusions. |
| **4. App Store** | Public release production | `Scripts/test.py release` + `inspect-archive` | Runs the full release floor plus `Scripts/test.py macos-mvp` (Tart headless UI) and real-device smoke checks on iPhone and Mac. |

---

## 1. Commit Tier (Local Formatting & Whitespace Control)

- **Script**: `Scripts/test.py commit` (automatically driven by `Scripts/githooks/pre-commit`).
- Run `Scripts/format.py` to format the project's Swift sources and Python scripts.
  Pass individual paths to limit the working files. The formatter preserves
  Swift interpreter lines and executable permissions. With `--staged` it formats
  only the index using the staged formatter settings, checking for concurrent
  changes under Git's index lock. This leaves every working file untouched.
  Review any resulting unstaged formatting differences with `git diff`.
  Pass either explicit working paths or `--staged`.
- **Whitespace Check**: `git diff --cached --check` prevents committing trailing whitespace, spaces before tabs, or spurious carriage returns.
- **Lint Snapshot**: `Scripts/QualityReceipt.py lint-index` materializes Git blobs from the staged tree and runs `Scripts/lint.py` (`swift-format`, SwiftLint, `ruff format --check`, `ruff check`, `mypy --strict`, `swiftc -typecheck -warnings-as-errors` of every Swift script under `Scripts/`, and the suppression register) in that snapshot. A successful local receipt can skip the same lint run at push when the tree and toolchain still match. Receipts are a local speed optimization, never proof accepted by GitHub.
- **Rule**: Diffs must remain focused and minimal. Zero noise diffs or accidental whitespace reformats across unrelated lines. Xcode builds rewrite the string catalogs: commit only the real extracted keys and discard junk diffs (empty keys, stale marks).

## 2. Push, PR, and Release Tiers (Functional Verification)

- **PR gate (`Scripts/test.py pr`, driven by `Scripts/githooks/pre-push`):**
  1. **Gate & helper tests:** `TestQualityReceipt.py`, `TestTestGate.py`, `TestDocumentationGate.py`, and `TestSafariContentScript.mjs`.
  2. **Lint gate:** `Scripts/QualityReceipt.py lint-head` runs `Scripts/lint.py` against the clean `HEAD` tree (GitHub Swift workflow is manual-only).
  3. **Package build & tests:** `CardCore`, `PKCS11Bridge`, and `HardwareHarness` use separate SwiftPM scratch paths within the worktree's temporary cache.
  4. **Multi-platform build:** Generic iOS compilation check.
  5. **macOS app unit tests:** `RefineIDTests`, `CardCoreTests/VirtualIDCardTests` and `CardCoreTests/VirtualIDCardSigningTests` via `Scripts/RunAppleTests.py`.
  6. **Checkout integrity:** Rejects dirty trees and verifies pushed refs match `HEAD`.
- **Full release gate (`Scripts/test.py release`):** Runs all `pr` steps plus iOS simulator `RefineIDTests`, `CardCoreTests` (excluding `RappIntegrationTests`), `CardCoreTests/RappIntegrationTests` in its own invocation, simulator Bluetooth/offer-handoff tests, `Scripts/dss-gate.py`, and DMG/App Store Connect release-manager CLI tests.
- **Focused modes:** `Scripts/test.py nfc-signing` runs deterministic retained-field and PACE tests ([nfc-signing-diagnostics.md](process/nfc-signing-diagnostics.md)); `Scripts/test.py repeat` repeats SwiftPM package suites to catch flakes.

### Independent validation gate

Our own tests check what our code means to write; the gate asks the EU
DSS library, the European Commission's reference validator and the one
behind DVV's validation service, what it did write. Independent online
validation of signed outputs is also available at the
[DVV validation service](https://dvv.fineid.fi/fi/validation) and the
[European Commission eIDAS validation tool](https://eidas.ec.europa.eu/efda/validation-tool).
A release build saves only a long-term archival signature, so the gate requires:

| Document | DSS signature format | DSS indication | Container |
| --- | --- | --- | --- |
| `swift-pades.pdf` | `PAdES-BASELINE-LTA` | `TOTAL_PASSED` | none |
| `swift-asic-e.asice` | `XAdES-BASELINE-LTA` | `TOTAL_PASSED` | `ASiC-E` |

- **Run**: `Scripts/dss-gate.py` (included in `Scripts/test.py release`).
- **Export**: `RefineIDTests/DssGateExportTests` stands in only for the
  card, with a generated RSA-2048 key. From the card's answer on it runs
  the app's own stages: `TimestampClient`, `DocumentSigner.longTerm` and
  `AsicSigner.evidenced`, over `SigningNetwork`. `DssGateUrlProtocol`
  answers every request in memory from `DssGateAuthorities` (a CA, its
  CRL at a numeric public address, and `DebugTimestampAuthority` for the
  configured timestamp authority), installed in each ephemeral session
  configuration for the test's duration. The CA is seeded into
  `ChainMaterialCache` as a card's issuer would be. The files land in the
  test host's temporary directory, `RefineIDDssGate`.
- **Judge**: `Scripts/dss-gate/DssGate.java` on DSS 6.5.1, which trusts
  only the exported CA and timestamp authority certificates, loads no
  trusted list and has every online source off. The jars are pinned by
  SHA-256 in `Scripts/dss-gate/dss.lock`, fetched once from Maven Central
  into `~/.cache/refineid/dss-gate` (or `REFINEID_DSS_CACHE`); after that
  the gate runs offline. It needs a JDK 17 or later (`JAVA_HOME`,
  `/usr/libexec/java_home`, or Homebrew's `openjdk`). The validator and
  the pins are `refineid/core`'s (`tools/dss-gate/`), and the two
  repositories move to a new DSS release together.
- **A failure** prints DSS's whole report for the document. Do not lower
  an expectation to make the gate pass; the signer is what is wrong.

### Reader handoff on iPhone and iPad

After changing reader ownership, run `SerialChainTests` and the
`VirtualIDCardPINUITests` journeys. The virtual card exercises the form
and its effects. It cannot reproduce CryptoTokenKit session contention.

With one activated card in a USB reader, let the home screen resolve the
holder, then open **Card → PINs** while the reader session is still held.
Check that the PIN fields appear, go back and repeat. Also check after
opening travel details. Leave all credential fields empty. Removal or
replacement must invalidate the form. Never use a real PIN change to
test whether a session opens.

## 3. TestFlight Tier (Staging on Physical Hardware)

- **CLI**: `Scripts/apple-app-store-connect-release-manager.swift candidate [ios|macos|all] [--upload]`.
- **Focus**:
  - Validates `TestFlight` Xcode configuration (excluding internal diagnostic symbols).
  - Ensures clean working tree before archiving.
  - Physical smoke testing on real hardware:
    - iPhone NFC antenna positioning and live countdown sheet.
    - Mac USB smart card reader arbitration and `ctkd` token minting.
  - DVV test cards chain to DVV TEST Root CA G3 RSA or ECC, which macOS
    does not trust, and Safari offers a card identity only when its chain
    reaches a trusted root. `Scripts/trust-dvv-test-roots.py install` downloads the
    test roots and the G5R/G5E issuing CAs from DVV, checks each against the
    SHA-256 on DVV's test CA page, and adds them to the System keychain
    (`install`); `uninstall` removes their trust and deletes them again.
    On an iPhone, the roots are installed as a profile from
    `http://proxy.fineid.fi/ca/dvvtest3rc.crt` (and `dvvtest3ec.crt`) and
    given full trust in Certificate Trust Settings.
  - Independent CryptoTokenKit browser testing on macOS is available via
    the [`client-certificates` branch of `petri-koistinen-refineid/ladybird`](https://github.com/petri-koistinen-refineid/ladybird/tree/client-certificates),
    which adds generic `Security.framework` / `kSecAttrAccessGroupToken`
    client-certificate authentication over OpenSSL 3 (covering both
    initial mTLS handshakes such as `dvv.fineid.fi` and TLS 1.2
    renegotiation such as `suomi.fi`).

## 4. App Store Public Release Tier (Exhaustive Assurance)

- **CLI**: `Scripts/test.py release` and `Scripts/apple-app-store-connect-release-manager.swift inspect-archive`.
- **Focus**:
  - The full release tier: package tests, iOS build, `RefineIDTests` (macOS & iOS simulator), `CardCoreTests` with `RappIntegrationTests` isolated, and EU DSS validation.
  - macOS UI checks run through `Scripts/test.py macos-mvp`; device checks run through the documented hardware workflow.
  - Strict hardware protocol testing:
    - PACE establishment with CAN, anti-tamper penalty delay recovery (`FIA_AFL.1/PACE`).
    - PIN1 authentication and PIN2 qualified document signature operations.
    - Premature card tear / departure handling.
    - Review notes, export compliance declarations, and App Store metadata verification.

## 5. Headless & Background UI Testing

- **Fast-Loop Headless Testing (Default)**: `RefineID.xctestplan`, the scheme's default test plan, holds `CardCoreTests` and `RefineIDTests` only. Running tests via `xcodebuild test -scheme RefineID` or pressing ⌘U in Xcode executes in-memory unit and integration tests without opening windows, stealing focus, or interrupting workstation tasks.
- **UI test plan**: `RefineIDUITests.xctestplan` holds `RefineIDUITests`. `Scripts/test.py macos-mvp` selects its Mac MVP suite through the headless Tart workflow on the `macos-ci` VM; a differently named VM needs a direct `Scripts/test-ui-tart.py` call. Mac desktop UI tests open windows and take the keyboard and mouse, so they require a macOS VM (`REFINEID_UI_TEST_GUEST=tart` or `REFINEID_UI_TEST_GUEST=virtual-mac` inside a `VirtualMac*` guest). iOS and iPadOS Simulator UI tests run directly on a development Mac through `Scripts/test.py virtual-ui iphone|ipad` using isolated disposable simulators.
- **Virtual card**. Keep the affected UI journeys in the same change as the card model or visible behavior. Run the [guest matrix](virtual-id-card.md#running-the-guest-matrix) on each affected device class and report the groups, runtime and any gaps in the PR. A shared UI change needs both iPhone and iPad results. The fast gates compare the Swift scenario and fault lists with the editor tests. Only the guest runs check the rendered UI.
- **Gate scope**: `pre-commit` runs `Scripts/test.py commit` (staged lint and fast gate-tooling checks), `pre-push` runs `Scripts/test.py pr`, and `Scripts/test.py release` adds the iOS simulator, `CardCoreTests`, and DSS gate. None runs a UI test. The simulator step fails with a named message when no iPhone simulator is installed instead of a parser error.
- **iPad hardware**: a physical iPad cannot be test-driven under the project's Xcode. Build for it and install and launch with `ios-deploy`; never plan a hardware-iPad UI test. Simulator iPad UI tests are unaffected.
- **Isolated Headless UI Tests with Tart**: When full end-to-end `RefineIDUITests` must be verified locally without screen-stealing, run them inside a headless macOS virtual machine using Tart:
  ```bash
  Scripts/test-ui-tart.py [VM_NAME] [all|macos-mvp]
  ```
  Use an existing, stopped VM with macOS 26 or later, the project's current
  Xcode SDK/toolchain, Python 3.15, and the Tart guest agent. The script does not
  download an image or alter host automation permissions. Missing setup fails
  before any UI test starts. It refuses a running or suspended VM.

  Tart runs with `--no-graphics`. Its supported `ip --resolver agent --wait`
  operation provides a bounded readiness wait; the address is consumed without
  being displayed. The internal `REFINEID_UI_TEST_GUEST=tart` marker tells the
  entry points the command already runs inside the guest, so `macos-mvp`
  executes there instead of recursively launching another VM. The marker is a
  host-settable escape hatch, so the Tart entry point stays the way to run UI
  tests. Guest commands use the same supervised
  test entry point and worktree-local derived data. Cleanup stops only the Tart
  processes this invocation launched, never an existing VM by name.
  [Tart command sources](https://github.com/cirruslabs/tart/tree/main/Sources/tart/Commands)
  define these options and the guest-agent requirement.

- **Optional hardware verification CLI (`HardwareHarness/`):** A standalone
  macOS-only SwiftPM package (`refineid-hw`, never shipped in app archives)
  that exercises `CardCore` against physical cards across contact and desktop
  NFC readers with zero PII and zero credential logging (ad-hoc sign the built
  binary with `HardwareHarness/smartcard.entitlements` so CryptoTokenKit
  exposes `TKSmartCardSlotManager`):
  - **FINEID Gemalto S4-1 v3.1:** contact inspect, certificates, T=0 protocol
    fallback, NFC eMRTD (DG1/DG2/EF.SOD/DG14 CA/DG15 AA), and contact/NFC PUK
    unblock & PIN verify.
  - **FINEID Thales S4-1 v4.0:** contact inspect, all 6 certificates, NFC eMRTD
    (DG1/DG2/DG7/EF.SOD/DG14 CA), and contact/NFC PUK unblock & PIN verify.
  - **EstEID 2025:** contact inspect, `EF.5007` confirmed-EOF presence,
    certificates (`ADF1/3411`, `ADF2/3421` / `"QSCD Application"`), NFC CAN-PACE
    + `DF.DD` + `travelDocumentNotPresent`, and contact/NFC PUK unblock & PIN
    verify.
  - **FINEID Idemia Cosmo X (Org):** contact inspect (`EF.DIR`
    `"Organisaatiokortti"`), certificates (`DF.ESIGN`), two-step contact PUK
    unblock & PIN verify, contact auth/qualified signing, and NFC `PACE(PUK)`
    resets plus self-restoring `PACE(PIN1)`/`PACE(PIN2)` changes.

### Client certificate probe

The macOS hardware harness includes the HTTPS diagnostic. Use
`refineid-hw login --site card`, `--site suomi`, `--site all`, or specify
one direct HTTPS URL with no credentials, query or fragment. The probe
requires an explicit site. It can prompt for a real card operation.
Only run it for an intended relying party with a test identity.

The probe queries the [external token access group](https://developer.apple.com/documentation/security/ksecattraccessgrouptoken)
and requires exactly one published RefineID identity with a current
authentication certificate. It binds a remote identity to its published
leaf. At each offer it rechecks uniqueness, the original token and leaf, and
certificate validity. A replacement or second eligible identity stops the offer.
It never selects by subject. Each site gets a new ephemeral session. The probe offers a [client certificate](https://developer.apple.com/documentation/foundation/urlcredential/init%28identity%3Acertificates%3Apersistence%3A%29)
at most once, on a challenge from the selected HTTPS origin. It uses
system server trust, blocks redirects and sends no application credentials.
The relying party receives the public client certificate during mutual TLS.

A passing result requires a certificate offer and a [2xx response](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.3)
from the selected origin. That observation alone cannot establish that the site
created a login session. A public landing page without a challenge fails.
`--verbose` distinguishes an offer from a later refusal or blocked redirect
and reports an available same-origin HTTP status. Diagnostics omit
certificate subjects, token identifiers, request URLs and response content.
The offline tests use synthetic certificates and do not contact any site.

### Paired passport scanner

Use a paired development phone with NFC enabled and no login identity.
Open RefineID on the iPad simulator before the phone starts serving.
On Mac, leave the local reader empty. Verify that **View → Travel Document**
is disabled before the scanner is available. Check both requesters.

1. Check that the iPad has no `remoteTravelDocument` button before the
   scanner report. Start serving on the phone. The button must appear
   without navigating away. The Mac command becomes available without
   prompting the phone or showing any CAN field on the Mac.
2. Tap the button on iPad or choose **View → Travel Document** on Mac.
   Verify that the phone asks for text once immediately, without a second
   action on the requester. Cancel on the phone. Verify that the remote
   view closes and the phone stays idle until another deliberate opening.
3. For an approved read, check for `loadTravelDocumentPortrait` and
   `loadTravelDocumentSignature`. Request one at a time. Stop serving
   and confirm the old session no longer accepts requests. Reconnecting
   or returning from the background must not reopen the remote view.
   Interrupt the connection during opening and after a read. Neither
   requester may offer a CAN field. Confirm a local reader removal also
   retires its field, even when the same slot is reused.

Use accessibility identifiers for automation. Keep screenshots, UI trees,
document values and credentials out of test reports.

## Optional GitHub diagnostic run

The Swift workflow runs only when explicitly dispatched. The mandatory local
commit and push hooks enforce the normal quality floor. A manual GitHub run
is available for investigating clean-runner differences and is not a merge
requirement.
