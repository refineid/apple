# Annotated references

Companion to [`references.bib`](references.bib). The `.bib` file is the
machine-parseable citation list; this file explains what each entry is
cited *for*, and what it does **not** prove.

Three kinds of source appear here, and they carry very different weight:

- **Normative specifications** decide behaviour. When the code and a
  specification disagree, the code is wrong. `AGENTS.md` puts it as
  "verify from specifications, don't wild guess" — this file is the
  index that makes that possible.
- **Apple's platform documentation** is normative in the same sense, but
  with a caveat worth stating: it describes intent, and CryptoTokenKit's
  observed behaviour has not always matched it. `AGENTS.md` is explicit
  that an "impossible/blocked" claim needs exchange-level evidence from
  a clean-slate repro — the documentation alone is not that evidence,
  in either direction.
- **Engineering literature** informs design. It never decides anything
  on its own, and citing it is not an argument from authority.

## How to use this file

Cite by BibTeX key, e.g. `[saltzer1975protection](Documentation/references.md#saltzer1975protection)`.
Grep `references.bib` for `@saltzer1975protection` to recover the
bibliographic data, and this file for the same anchor to recover the
interpretation. A `###` heading here is always a BibTeX key; `####`
headings are only grouping, so the anchors stay machine-checkable.

Keys for the card and PKI documents match the Unix tree's, so a citation
means the same thing in either repository.

## Citation hygiene rules

1. **Every citation answers three questions:** what it supports, what
   it does NOT prove, and what its `source_quality` tag means.
2. **`source_quality` is honest, not aspirational.** A blog post is
   `industry-published`, not `peer-reviewed`.
3. **Stale-citation guard.** If `last_verified` is more than twelve
   months old, re-check the URL and the claim before reusing the entry.
4. **Counter-evidence is required for non-trivial decisions.** Four
   sources that agree and none that challenge means the bibliography is
   an echo chamber, not the literature. Say so — see
   [§ evidence we do not have](#evidence-we-do-not-have).
5. **Normative beats persuasive.** Never cite a paper for a claim a
   specification settles.
6. **Observed beats documented, when they conflict.** Record the
   exchange that proved it, and cite the observation as `observation`
   rather than dressing it as specification.

## Normative specifications

Counts are how often each is cited across this tree.

#### The card

- **FINEID S1** (`fineid_specifications`, 44 citations) — the electronic
  ID application. **S4-1** (20) and **S4-2** (22) are the current card
  model profiles; where behaviour differs between models, these say why.
- **ISO/IEC 7816-4** (`iso7816_4`) — APDU structure and security
  architecture. FINEID is a profile on top of it; when S1 is silent,
  7816-4 is the fallback rather than invention.
- **BSI TR-03110** (`bsi_tr03110`, 12) — PACE and the secure messaging
  that follows, which is how the contactless interface opens.
- **ICAO Doc 9303** (`icao9303`, 10) — machine-readable travel
  documents; Part 11 carries the security mechanisms.

#### Vendor card behavior

### thales_multiapp_v5_security_target

- **Supports:** the MultiApp v5.0.A FIA_AFL.1/PACE rule. One failed
  MRZ/CAN authentication exponentially increases the delay before a
  new attempt; the CAN refinement defines a presentation-count
  parameter in the range 0 to 255 and an increasing wait before the
  card sends its PACE response.
- **Does NOT prove:** the numeric delay schedule, counter persistence,
  recovery rule, or that every interrupted exchange increments it. A
  slow exchange still needs a command-level trace before it is assigned
  to this defense.
- **Source quality:** industry-published vendor security target,
  evaluated under Common Criteria. It describes product behavior but
  leaves recovery parameters undisclosed.

### dvv_scs_v1_3

- **Supports:** the SCS's normative requirements. §2.1 requires
  `Access-Control-Allow-Origin: *` on every response, an HTTPS-scheme
  Origin, a certificate-selection dialog on every signature creation
  request, and that the end user **be shown the Origin header's
  content**. §2.4 is the CORS preflight and nothing else. §3.2 scopes
  the `origin;nonce` challenge to *authentication* signatures, stating
  that other types "do not validate the origin and do not add a proof of
  origin". Verified byte-identical to the copy dvv.fi serves, SHA-256
  `e54743f4...adcbb`, so quotes from it are primary.
- **Does NOT prove:** that any origin may be trusted. The wildcard is a
  statement about reachability, not about the requester. Nor does the
  document define a trusted-origins or allowlist concept to narrow it
  with - there is none, and no upstream DVV list of one exists. §3.7
  permits signing without showing the content, and §3.10 declines to
  address the local-application threat, so neither the payload digest
  nor a refusal of remote-origin qualified signing is required.
- **Source quality:** normative, the specification DVV publishes for
  implementers. Chapter 3 is explicitly non-normative; only chapter 2
  decides behaviour.

#### Certificates, revocation, signatures

- **RFC 5280** (`rfc5280`, 43) — X.509 certificate and CRL profile.
- **RFC 3161** (`rfc3161`, 33) — Time-Stamp Protocol.
- **RFC 6960** (`rfc6960`, 15) — OCSP.
- **RFC 5652** (`rfc5652`, 10) — Cryptographic Message Syntax.
- **ETSI TS 119 612** (`etsi_ts_119_612`) — trusted lists: what
  `TrustedLists` reads, signature profile (annex B) and statuses (annex
  D.5.6, annex J). It does not say which lists a relying party should
  trust; the Official Journal notice OJ C, C/2026/1944 names the signers
  of the list of the lists.
- **W3C Canonical XML 1.0 and 1.1, Exclusive XML Canonicalization 1.0,
  XML Signature 1.1** (`w3c_xml_signature`) — what `XmlCanonicalizer` and
  `TrustedListSignature` compute.
- **ETSI EN 319 162** and siblings (`etsi_aades`) — ASiC and the AdES
  format family. **eIDAS** (`eidas910_2014`) — what "qualified" means in
  law; cite it for the definition, never as proof that an
  implementation achieves it.

#### The interface

- **PKCS#11 v2.40** (`pkcs11_v240`) and **v3.2** (`pkcs11_v32`) — the
  bridge publishes 3.2, 3.0 and legacy 2.40 interfaces. The 2.40
  function list reports 2.40 whatever the newer interfaces say, because
  the specification fixes that field.

#### Apple platform

- **CryptoTokenKit** (`apple_cryptotokenkit`, 107 mentions) — the token
  extension and the keychain token items. The bridge never touches the
  card: identities come from the keychain and signatures from
  `SecKeyCreateSignature`, so the system token daemon owns all card
  communication and PIN handling.
- **Security.framework** (`apple_security_framework`, 20) —
  `SecKeyCreateSignature`, `SecItemCopyMatching`, and the shared
  keychain access group.
- **CoreNFC** (`apple_corenfc`, 26) — the iOS contactless path and its
  platform limits on APDU exchange.
- **Human Interface Guidelines** (`apple_hig`) — platform controls,
  keyboard access, and VoiceOver. Intent, not a measurement of the
  running system.
- **Adopting Liquid Glass** (`apple_liquid_glass`) — standard components
  take the material; custom glass stays sparse.

### apple_hig

- **Supports:** platform controls, keyboard access, VoiceOver, and the
  placements people already know on macOS, iOS, and iPadOS. A redesign
  starts from those conventions.
- **Does NOT prove:** the running system's behaviour. The guidelines
  describe intent. An observed disagreement is recorded as an
  observation.
- **Source quality:** normative Apple platform documentation, with that
  caveat.

### apple_liquid_glass

- **Supports:** standard SwiftUI, UIKit, and AppKit components take
  Liquid Glass when the app is built with the current SDK. Custom glass
  stays on the most important functional elements. Custom backgrounds
  on controls can interfere with the system material. Reduce
  Transparency and Reduce Motion have to be tested.
- **Does NOT prove:** which RefineID surface is a control, or that the
  layout should change. Observed rendering on this Mac still decides
  whether a custom glass treatment is visible and separate.
- **Source quality:** normative Apple platform documentation, with the
  same observation caveat as the guidelines.

## Engineering literature

### saltzer1975protection

- **Supports:** least privilege, and the separation of privilege that
  follows from it. The reason one binary is installed under two names
  with disjoint profiles: the default name exposes only identities
  without the contentCommitment key usage, and the signing name exposes
  only the contentCommitment ones. A qualified signing key is legally
  weighty and does not belong to every process that loads a PKCS#11
  module, nor to an ssh-agent's PIN cache. The profile follows the file
  name it was loaded under, so the choice is always explicit in the
  consumer's configuration rather than implicit in a default.
- **Also supports:** the protected authentication path. PIN entry
  through the system dialog rather than through the consumer is a
  trusted-path argument, which this paper is the origin of.
- **Does NOT prove:** that two profiles is the right number, or that
  file-name selection is the right mechanism. The principle argues for
  separation; the shape is a design choice.
- **Source quality:** peer-reviewed (Proceedings of the IEEE 1975).
  Foundational security literature.

### parnas1972decomposing

- **Supports:** modules defined by the decisions they hide. The bridge
  hides "how a signature is obtained" behind CryptoTokenKit, which is
  why it can be true that it never touches the card.
- **Does NOT prove:** any specific boundary. The paper is a criterion,
  not a recipe.
- **Source quality:** peer-reviewed (CACM 1972).

### bainbridge1983ironies

- **Supports:** automation that changes behaviour without saying so
  leaves the operator confidently wrong. Applies wherever a fallback
  would be invisible — a weaker signature, a silently different key, a
  PIN prompt that came from somewhere other than the system. A redesign
  has to keep that fallback visible.
- **Does NOT prove:** that failing is always right. Where a fallback is
  visible and reversible, degrading can be kinder than refusing.
- **Source quality:** peer-reviewed (Automatica 1983).

### norman1988design

- **Supports:** affordances and signifiers. In an app where the
  expensive mistake — a spent PIN retry, a signature with the wrong key
  — is not undoable, the card's state has to be legible before the PIN
  is asked for, not after it fails. The same check applies before a
  redesign redraws that state ([ux-redesign.md](design/ux-redesign.md)).
- **Does NOT prove:** the form those cues should take.
- **Source quality:** industry-published (textbook, foundational HCI).

### nielsen1994heuristics

- **Supports:** a redesign checklist: visibility of status, the
  holder's words, control and freedom, platform consistency, error
  prevention, recognition rather than recall, minimal content, and a
  plain error with a way back. The key matches the Unix tree.
- **Does NOT prove:** a ranking among the ten, or that help text is the
  remedy here. ui.md changes the control when a sentence would be
  needed to explain it.
- **Source quality:** industry-published (NN/g). The page says the set
  was refined from Nielsen and Molich, 1990, and Nielsen, 1994.

### shneiderman2016goldenrules

- **Supports:** consistency, feedback, closure, error prevention,
  reversal where the card allows it, keeping the holder in control, and
  not making the holder remember a value from one place to use it in
  another.
- **Does NOT prove:** that an unavailable action should stay on screen
  greyed out. Rule 5 offers greying. ui.md omits the action, because a
  greyed key makes the holder wonder how to enable it. Shneiderman
  writes that the rules need validation in the domain.
- **Source quality:** industry-published. The author's page quotes
  section 3.3.4 of the sixth edition of Designing the User Interface
  (Pearson, 2016).

### shneiderman1983direct

- **Supports:** acting on the visible object: drop the documents, type
  the code, sign the listed file. Feedback stays on that object.
- **Does NOT prove:** the control, the spacing, or the material.
- **Source quality:** peer-reviewed (IEEE Computer, 1983).

### raskin2000humane

- **Supports:** attention as the scarce resource, and a mode as a state
  the holder must remember. One status line that replaces itself keeps
  the current task visible.
- **Does NOT prove:** the wording, or that every system dialog can be
  removed. PIN entry stays on the system path.
- **Source quality:** industry-published (Addison-Wesley, 2000).

### krug2000dontmakemethink

- **Supports:** the first rule in ui.md. A person should see what to do
  without studying the screen.
- **Does NOT prove:** that web conventions belong in this window. The
  book is about web usability.
- **Source quality:** industry-published (New Riders, 2000).

### cooper2014aboutface

- **Supports:** design from the holder's goal. In this app the goal is
  already named by the card, the document, or the request.
- **Does NOT prove:** that a persona adds a screen, or that a persona
  overrides the card state.
- **Source quality:** industry-published (Wiley, fourth edition, 2014).

### tesler2012modeless

- **Supports:** modes raise the error rate. Selection and command stay
  separate, which is why cut, copy, and paste can stay modeless. A
  redesign that adds a mode the holder must remember needs a reason the
  card requires.
- **Does NOT prove:** that every mode in a system PIN dialog can be
  removed, or which remaining mode the card requires.
- **Source quality:** industry-published. Invited history in
  Interactions, not a controlled study.

### rams_good_design

- **Supports:** useful, understandable, unobtrusive, honest, thorough,
  and as little design as possible. A new material is justified when it
  makes the existing control clearer.
- **Does NOT prove:** a corner radius, a material, or a layout. The
  principles are Rams's criteria for his own work, published by Vitsœ.
- **Source quality:** industry-published.

### tufte2001visual

- **Supports:** a mark should carry information. Decoration that
  competes with the identity, the file, or the result fails that check.
- **Does NOT prove:** the form of an identity line. The book is about
  quantitative display.
- **Source quality:** industry-published (Graphics Press, second
  edition, 2001).

### rand1993design

- **Supports:** form carries meaning, and fashion is a poor reason to
  redraw.
- **Does NOT prove:** which marks this app should keep. The book is
  about graphic design practice.
- **Source quality:** industry-published (Yale University Press, 1993).

### mullerbrockmann1981grid

- **Supports:** alignment and spacing show which elements belong
  together. Two controls with different jobs keep a visible gap.
- **Does NOT prove:** the gap, the type size, or the window width. The
  handbook is a graphic-design grid, not a window specification.
- **Source quality:** industry-published (Niggli, 1981).

### connell1997universal

- **Supports:** the same task works with VoiceOver, a keyboard, large
  text, and without colour as the only signal. Ron Mace founded the
  center; the principles were compiled by Connell, Jones, Mace,
  Mueller, Mullick, Ostroff, Sanford, Steinfeld, Story, and
  Vanderheiden.
- **Does NOT prove:** the layout. What the running system speaks and
  focuses is the observation that counts. The authors say the
  principles are not all criteria for good design.
- **Source quality:** industry-published (NC State, version 2.0,
  1 April 1997).

### leveson2012engineering

- **Supports:** the systems-theoretic basis for STPA and for test
  **intent**: safety and correctness are emergent system properties
  enforced by controller constraints on interactions, not by testing
  isolated components against their own implementation assumptions.
- **Does NOT prove:** that any single hazard analysis is complete, or
  that passing constraint tests guarantees the absence of unmodeled
  feedback paths.
- **Source quality:** peer-reviewed monograph (MIT Press 2012).

### inozemtseva2014coverage

- **Supports:** why raw statement or branch coverage is a poor proxy for
  trust. Across 31,000 generated test suites for large systems, coverage
  alone showed low-to-moderate correlation with fault-detection
  effectiveness once suite size was controlled for.
- **Does NOT prove:** that unexecuted code is safe. Zero coverage still
  means zero dynamic verification; high coverage simply is not sufficient
  evidence of test quality.
- **Source quality:** peer-reviewed (ICSE 2014).

### schuler2011checked

- **Supports:** test **integrity** through oracle quality (*checked
  coverage*): only statements whose results actually flow into a test
  assertion contribute to catching faults. Executing a code path without
  checking its outcome produces coverage numbers without assurance.
- **Does NOT prove:** that every assertion checks the right specification
  property; an assertion that repeats an implementation bug still passes.
- **Source quality:** peer-reviewed (ICST 2011).

### zhang2015assertions

- **Supports:** test **integrity** through assertion density and
  specificity: empirical study showing that the number and strength of
  assertions in a test suite strongly correlate with fault-detection
  effectiveness, even when controlling for code coverage.
- **Does NOT prove:** that adding redundant assertions on the same
  trivial value improves fault detection.
- **Source quality:** peer-reviewed (ESEC/FSE 2015).

### knight1986experimental

- **Supports:** both the value and the limit of independent
  implementations and external oracles (`Scripts/dss-gate.py` with EU
  DSS, and the Swift and Rust RAPP engines). Cross-checking distinct
  implementations catches implementation-local defects, while shared
  specification ambiguities can still induce correlated errors across
  independent implementations.
- **Does NOT prove:** that two agreeing implementations prove a
  specification is complete or free of design flaws.
- **Source quality:** peer-reviewed (IEEE TSE 1986).

### luo2014flaky

- **Supports:** determinism as a prerequisite for test **integrity** and
  developer trust. Empirical study of 201 flaky-test fixes showing that
  async wait races, concurrency, and test-order dependency are the
  primary causes of non-deterministic failures, and that flaky tests
  erode confidence in the entire test suite.
- **Does NOT prove:** that a deterministic test is checking a meaningful
  requirement.
- **Source quality:** peer-reviewed (FSE 2014).

### just2014mutants

- **Supports:** test **impact**: tests are effective when their assertions
  are sensitive to plausible semantic faults (state, boundary, and
  control transitions) rather than superficial syntactic wiring, shown
  across 357 real faults in five systems.
- **Does NOT prove:** that synthetic fault sensitivity covers omitted
  requirements or specification errors.
- **Source quality:** peer-reviewed (FSE 2014).

## Evidence we do not have

Listing what cannot be cited is part of avoiding echo-chamber
reasoning. Add to this section whenever a decision rests on judgement
rather than evidence.

### On CryptoTokenKit behaviour

- **No specification** covers several behaviours this tree depends on;
  Apple's documentation describes intent and is in places thinner than
  the implementation. Where behaviour was established by experiment, the
  citation is the recorded exchange, not the documentation, and it is
  `observation` rather than `normative`.
- Consequently, an upgrade of macOS or iOS can invalidate an
  observation in a way it cannot invalidate a specification. Treat
  observations as perishable.

### On the two-profile split

- **No study** shows that consumers configure PKCS#11 modules correctly
  often enough for a name-selected profile to be safer in practice than
  a single module with per-key policy. The argument is least privilege
  plus the explicitness of a path in a config file, not measurement.

### On a UX redesign

- **No study of RefineID holders** is cited for the interface rules.
  [ux-redesign.md](design/ux-redesign.md) uses published checks and the
  first-tap review in [ui.md](design/ui.md#review-a-change). Where a
  published rule and ui.md differ, the difference is recorded on that
  source: Shneiderman's greying, and Nielsen's allowance for help.

## Formal application-flow specification and model-based testing

### w3c_scxml_2015

**W3C, State Chart XML (SCXML): State Machine Notation for Control Abstraction 1.0**

The canonical card-setup grammar uses SCXML's standard representation of explicit states, events, targets, and an initial state. A transition omitted from a state is treated by RefineID as a rejected event rather than an implicit self-transition.

- Supports: the machine-readable syntax and execution vocabulary used by `card-setup-state-machine.scxml`.
- Does NOT prove: that RefineID's chosen product states or card-policy decisions are correct; those remain project requirements verified by model and UI tests.
- Source quality: normative.

### harel_statecharts_1987

**Harel, Statecharts: A Visual Formalism for Complex Systems**

Harel's statechart work provides the formal engineering basis for representing reactive behavior as explicit states and event-driven transitions instead of timing-dependent UI branches.

- Supports: the explicit event/state modeling approach and the separation of behavior from rendering.
- Does NOT prove: protocol correctness, NFC reliability, or any RefineID-specific transition.
- Source quality: peer-reviewed.

### utting_legeard_model_based_testing_2007

**Utting and Legeard, Practical Model-Based Testing**

The model tests apply model-based testing principles by treating the transition relation as an executable oracle, enumerating the finite State x Event space, and checking implementation parity, rejection behavior, reachability, and routing invariants.

- Supports: deriving systematic tests from a behavioral model and checking implementation conformance against that model.
- Does NOT prove: complete correctness of platform frameworks, card firmware, or UI rendering outside the modeled scenarios.
- Source quality: industry-published.

### apple_testflight_information

[Apple: Provide test information](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/).
Normative Apple platform documentation. Supports that TestFlight invitation
screenshots and category come from the latest approved version in Ready for
Distribution, and that App Information can hide them. Does not specify refresh
latency, caching behavior, or screenshots on every TestFlight surface.

### apple_screenshot_upload

[Apple: Upload app previews and screenshots](https://developer.apple.com/help/app-store-connect/manage-app-information/upload-app-previews-and-screenshots/).
Normative Apple platform documentation. Supports automatic scaling from larger
screenshots and using Media Manager for size-specific assets. Does not establish
that faded inherited thumbnails represent faded source images, or document the
opacity of App Store Connect controls.

### apple_swift_testing_parallelization

[Apple: Running tests serially or in parallel](https://developer.apple.com/documentation/testing/parallelization).
Normative Apple platform documentation. Supports recursive serialization of a
suite's nested tests and suites. Does not serialize unrelated peer suites or
prove that test fixtures are isolated. Certificate-cache tests sharing the
process-wide test store belong under the same serialized parent suite.
