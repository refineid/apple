# Virtual ID Card test framework

## Purpose

Virtual ID Card is the deterministic card and device harness for the RefineID
Apple platforms (iOS, iPadOS, and macOS) UI. It exists for three jobs:

1. Exercise state-machine behavior without spending attempts on a physical card.
2. Give App Store Review an explicit, fictional card whose state can be edited.
3. Run repeatable unit and UI tests on local simulators, Macs, and Xcode Cloud.

It is not a second product UI. Demo-mode CardMaintenance calls are routed to a
VirtualIDCard actor and the normal activation, PIN-change, PIN-reset, retry-floor,
and outcome views consume the resulting production types.

## Isolation boundary

Virtual mode is opt-in for one process. The App Store build enters it through:
- iOS: the Demonstration Home Screen quick action.
- macOS: the Demo Mode toggle in the View menu (Option-Command-D). While the
  mode is on, Edit Virtual Card... (Option-Command-E) sits below it. Nothing
  in the window itself enters the mode.
- Debug UI tests: `--virtual-card <scenario>`.

The physical path remains the default. While virtual mode is active:

- CardMaintenance never falls through to CryptoTokenKit or Core NFC.
- No CAN or PIN is written to Keychain.
- No PrimeStore identity is written.
- No CryptoTokenKit token is registered.
- No production diagnostics or log is created.
- Quitting the process destroys virtual card and device state.

Every built-in name, identifier, serial, CAN, PIN, PUK, activation entry, and
certificate status is fictional.

## State model

Card state and device state are separate.

Card state contains:

- Card profile: Finnish citizen ID card (FINEID S1 v4.2, 5-try allowance, 6-12 digit PIN 2) or Estonian 2025 ID card (Thales MultiApp v5.1, 3-try allowance, 5-12 digit PIN 2, initial PIN 2 change-required state).
- Transport, reader connection, and card presence.
- Activation scheme (FINEID S4-1 §4.6.1 or §4.6.2) for Finnish cards, or the initial Signature PIN 2 change-required flag (`DF 2F == 00`) for Estonian 2025 cards.
- CAN and activation entry.
- PIN 1, PIN 2, and PUK values and independent retry counters.
- Independent PIN 1 and PIN 2 factory flags.
- Holder name, electronic client identifier (SATU/PEUIN), and token serial.
- Authentication and signature certificate states.

Device state contains:

- Stored CAN and the connection-validated, session-only CAN.
- Whether PIN 1 has been accepted for storage.
- Whether identity metadata is cached.
- Whether the virtual token is registered.
- Whether a signing request is pending.

Missing stored CAN means only that this device is not configured. Any
successful near-field connection stores the virtual CAN immediately
(`VirtualIDCard.swift`, matching
[pin-and-credentials.md](design/pin-and-credentials.md)), even while the
card still awaits activation, so PACE can reconnect across NFC holds without
re-prompting.

## Operation contract

VirtualIDCard implements the operations currently exposed by iOS:

- First connection and wrong-CAN classification.
- Side-effect-free retry probing.
- PIN 1 and PIN 2 change.
- PIN 1 and PIN 2 reset with PUK.
- Independent PIN 1 and PIN 2 activation.
- Authentication-certificate setup with PIN 1.
- Qualified document-signature authorization with PIN 2.

The retry-floor policy is shared in behavior with the product:

- 0 means blocked. A blocked credential is presented to the card, which
  answers blocked itself and spends nothing.
- 1 (the last attempt, `RetryCount.lowAttemptCeiling = 1`) is refused
  without transmitting a credential.
- 2, 3, 4, and 5 (within the card profile's limit) may operate.
- A wrong transmitted credential decrements only the credential the card checks.
- A correct change or reset restores the target allowance.

Activation is deliberately non-atomic. PIN 1 and PIN 2 are separate writes and
their factory flags change separately. A fault after PIN 1 executes but before
its reply reaches the app leaves PIN 1 changed and PIN 2 in factory state. The
next connection must therefore offer only the unfinished PIN.

## Fault injection

A fault names:

- The operation that triggers it.
- Whether it happens before a command or after card execution.
- Its effect.
- How many matching occurrences remain.

Before-command faults never mutate card state. After-execution faults preserve
the card mutation while returning transport failure to the app. This distinction
is mandatory for partial activation, retry consumption, and ambiguous NFC-loss
tests.

Initial named effects cover connection loss, reader disconnection, card removal,
timeout, malformed response, and token publication failure. Initial presets
cover:

- NFC loss before connection.
- Reader failure during counter query.
- Card removal before PIN change.
- Lost reply after PIN 1 activation.
- Lost reply after PIN 2 activation.
- Certificate read failure.
- Token publication failure.
- Card removal before a qualified signature command.
- Lost reply after the card authorizes a qualified signature.

Tests use named deterministic presets. Random faults are not accepted in the
required suite because an unreproducible failure is not a useful release gate.

## Test layers

The required harness contract is every modeled scenario, operation, retry
boundary, fault phase, and user-visible language. CardCore supplies exhaustive
transition evidence; XCUITest supplies representative end-to-end UI evidence.
This is deliberately stronger than multiplying every equivalent model state by
every screen and language, which would add runtime without testing another
decision.

### CardCore transition tests

Tests/CardCoreTests/VirtualIDCardTests.swift owns the state-transition matrix.
The initial matrix covers CAN validation, certificate-independent activation
classification, retry values 0 through 5, partial activation, before-command
and after-execution faults, reset behavior, and device/card isolation. This is
the fast layer for adding combinations. It has no SwiftUI, simulator, reader,
NFC, Keychain, or credential dependency.

### XCUITest

The mobile journeys start in virtual mode and use the visible editor to
apply a scenario or fault. They exercise setup, identity, PIN management,
signing and recovery. The Mac journeys also use direct virtual scenarios
to exercise the status window, settings, activation, signing and demo mode.

The commit, PR and release gates compare the raw values of `Scenario` and
`FaultPreset` in CardCore with the calls to `assertScenario` and
`assertFaultPreset` in `VirtualIDCardUITests.swift`. Add one such test for
each new value. The comparison checks the source inventory only. Selecting
a preset tests its availability. To verify a fault's effect, drive the
affected operation and assert the resulting state as well.

Automation waits for accessibility state. Production code contains no test
delay, and tests do not synchronize by sleeping.

### Running the guest matrix

For **macOS** UI journeys, use an unlocked, disposable macOS VM (Parallels,
Tart, or Lume) with Xcode, Python 3.15 and UI testing authorized so desktop
automation stays off your workstation screen:

```sh
export REFINEID_UI_TEST_GUEST=virtual-mac
python3 -B Scripts/test.py virtual-ui macos
```

**iPhone** and **iPad** simulator journeys run directly on any development Mac
(or inside a guest VM) because each run creates a fresh disposable simulator
and deletes it in a cleanup block. If simulators named `RefineID-Test-phone`
or `RefineID-Test-pad` exist, the runner uses their device type and runtime as
templates; otherwise it selects an available iPhone or iPad device type from
the newest installed iOS runtime:

```sh
python3 -B Scripts/test.py virtual-ui iphone
python3 -B Scripts/test.py virtual-ui ipad
```

Append group names to focus a run, for example
`Scripts/test.py virtual-ui ipad RequesterScreen scenarios`. The two mobile
targets share `scenarios`, `faults`, `VirtualIDCardDeviceClass`,
`VirtualIDCardEditor`, `VirtualIDCardPIN` and `VirtualIDCardSigning`.
The iPhone adds `SetupActionsJourney` and `VirtualIDCardActivation` and
selects NFC cases. The iPad adds `RequesterScreen`. Mac groups are
`MacMvp`, `MacDemoModeJourney`, `MacActivationJourney`,
`MacPinManagementJourney` and `MacSigningJourney`.

On the iPhone Duo simulator, `VirtualIDCardDeviceClass` checks the portrait
and signature together with the document fields on home. Check
that opening, bending and closing the display preserve the images and
fields without another read. On a phone without an identity, **Card**
opens the CAN field directly. Check that a rejected number clears the
field, restores focus and displays the correction below the field.
After setup, check the travel details on home and remove the identity from
**Card**. Birth date and personal number stay out of the accessibility
tree. A separate
launch without a virtual antenna checks that pairing opens the code field.
On a closed Duo, rotate from portrait to both landscape orientations and
back. With two characters entered, rotate on both the outer and inner
displays. The heading and code stay visible above the three actions.
The actions stay clear of the keyboard and the partial code survives.
The commands stay in order. With no card source or with a standalone
travel document open, only verification opens Files. With an activated
reader card, open **Card** and check the centered controls, the stationary
bar and the return to the same holder. Tap **Sign** and **Verify**,
cancel Files each time and check the same details are still present.
Check that **Sign** stays disabled without an identity. Cancel automatic
activation for both a reader and NFC. Check that **Card** returns to
an empty activation form without showing PIN management or a travel menu.
PIN management works with the
local reader on both device classes. Only the virtual phone can offer
remote access. Screenshots use symbols and a synthetic record.

Each group runs under the test supervisor. A missing, skipped or failing
test fails the group. Result bundles stay in the guest's temporary build
cache. Keep a test in its device group when changing a feature flag.
Report the tested runtime and feature configuration with the results.
Repeat on other supported runtimes as needed. These runs use the current
checkout and its Debug features. They do not prove physical NFC, live RAPP,
Safari login or release signing.

### Localization and accessibility

The editor has its own string catalog because none of its copy is product card
data. Every entry has English, Finnish, and Swedish localizations. A catalog
gate compares every `VirtualIDCardOverlayLocalization.localizedText` key used
by code with the catalog
and rejects a missing key or locale. XCUITest also launches the real app in
Finnish and Swedish and proves that localized accessibility labels reach the
running process. A separate full accessibility audit covers the editor's
labels, traits, hit regions, Dynamic Type, clipping, and contrast without
multiplying the same audit by language.

The card editor opens from a labeled button.
Its accessibility value summarizes transport, card presence, activation, and
retry state. Every editor control has a stable language-independent identifier,
while its VoiceOver label and value remain localized. Tests use identifiers,
never translated visible text, except where the translation itself is the
assertion.

### iPad SCS loopback

Boot exactly one development iPad simulator, install a Debug build
through the release manager and set IPAD_UDID to that simulator.
With Python 3.15, OpenSSL 3 and Node.js on PATH, run
`python3.15 -B Scripts/TestIpadScs.py` on the simulator host.

The script restarts the simulator app with `--test-ipad-scs`. It
generates a short-lived TLS identity in a temporary directory, destroys
the issuing key and trusts the test CA only in the two test clients.
The Swift listener binds a temporary loopback port. Clients send the
standard SCS Host header to the strict HTTP parser. This isolates the
simulator from a Mac already serving port 53952. The test removes its
files and restarts the app normally on exit.

Two synthetic keys live only in the simulator process. The test checks
HTTPS, preflight, version, origin and role refusals, direct signatures,
signed begin replies, encrypted execute, detached CMS verification with
OpenSSL and single use. No real card, pairing or credential is needed.
The simulator runs two encrypted RAPP peers. The virtual phone alone
simulates approval. To exercise Safari, free TCP port 53952 on the Mac
and run the script with `--safari`. This trusts the disposable one-day
loopback CA on the selected simulator. Its issuing key has already been
destroyed. Safari checks version and both direct signatures during a
finite background task. This test does not establish long-term background
availability. The encrypted transaction checks use native test clients.

For separate physical acceptance, a Debug phone must explicitly launch
with `--test-scs-custodian`. A simulator launched with both
`--test-ipad-scs` and `--test-ipad-scs-paired` waits for a confirmed
phone offer with the same temporary TLS fixture. It never substitutes
the virtual card. Keep PIN entry on the phone for every signature.

### Physical-card tests

The virtual identity supplies a prepared record for layout tests.
`TravelReaderOpeningTests` also drives the application reader through
file selection and PACE using a scripted contact card. A refusal must
stop that read without prescribing another transport or sending a PIN.
The CardCore test `readerOpensMatchesAndReadsBothImagesInOneSession`
runs the successful exchange from EF.CardAccess to both image hashes,
using one synthetic card session and the expected authentication certificate.

Physical reader and NFC suites remain separate evidence. They verify Apple
transport behavior and real APDU compatibility, which a virtual card cannot
prove. They are not a pull-request prerequisite and never use repository
credentials.

### Extension boundary

The app's qualified document-signing journey is wired end to end through the
same document signer, retry policy, outcome model, and SwiftUI screens as a real
card. Only the physical transport and cryptographic result are simulated; demo
mode never fabricates a file that could be mistaken for a genuine card
signature. Browser and CryptoTokenKit extension virtualization remains outside
this harness, so it does not claim to test Safari signing or the token-extension
lifecycle.

## App Store demonstration

Entering the mode starts `DemoMode.defaultScenario`: a factory-fresh card when
activation ships, an activated card when it is gated out; on an iPhone the
card is on NFC, elsewhere it sits in a fictional contact reader. On iOS the
red DEMO MODE button at the top opens the full-screen editor. The bottom
action bar stays in place. On macOS the floating Virtual ID Card button
and the View menu's Edit Virtual Card... both open the editor sheet.
Reviewers can select named states, edit all UI-relevant card and device
values, choose one deterministic fault, and apply it. A pending
document-signing request supplies a fictional local PDF so reviewers can
exercise the complete signing UI without the Files picker. The DEMO MODE
notice prevents fictional identity data or signing outcomes from being
mistaken for a real card result. The mode has no stored flag: quitting the
process ends it, and on macOS so does turning it off in the View menu.

## Xcode Cloud

The shared RefineID scheme holds two test plans: RefineID.xctestplan, the
default, with CardCoreTests and RefineIDTests, and RefineIDUITests.xctestplan
with RefineIDUITests. A Cloud workflow can therefore run the framework without
hardware:

1. Add a Test action for iOS Simulator and the RefineID scheme.
2. Use Scheme Settings, and select the checked-in test plan named for each
   workflow below.
3. On every pull request, run RefineID.xctestplan, and run
   RefineIDUITests.xctestplan on one representative iPhone simulator.
4. On a schedule, run RefineIDUITests.xctestplan across the wider
   simulator/device and accessibility matrix.
5. Keep physical-card verification as a separately initiated device run.

Apple documents that Xcode Cloud test actions can use a scheme's settings and
that Cloud runs tests on Simulator. Workflows can start from branch changes,
pull requests, tags, or schedules:

- https://developer.apple.com/documentation/xcode/configuring-your-xcode-cloud-workflow-s-actions
- https://developer.apple.com/documentation/xcode/about-continuous-integration-and-delivery-with-xcode-cloud
- https://developer.apple.com/documentation/xcode/xcode-cloud-workflow-reference

The Cloud workflow itself is configured initially in Xcode or App Store Connect;
the repository supplies the shared scheme, test plans, deterministic scenarios,
and tests it executes.

## Local physical-device execution

An unlocked development iPhone connected by USB, with Developer Mode enabled
and automation trusted, is sufficient. Removing the device passcode is neither
required nor desirable: it changes Keychain protection and makes a security-
sensitive run less representative. Virtual-card tests do not contact the real
card, do not require a reader, and cannot consume a real PIN attempt or activate
a physical card.
