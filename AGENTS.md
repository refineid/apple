# refineid/apple

macOS, iOS, and iPadOS apps, CryptoTokenKit extensions, and Swift
reference implementation of the card stack and RAPP.

## Session start

Before any task, including review, run `Scripts/agent-housekeeping.py --sync`
from the Apple checkout or worktree. Re-read the updated instructions.
This fetches Apple and sibling Core and fast-forwards only clean primary
checkouts on main. Never switch branches, stash, rebase or reset to sync.
Report skipped updates. Read policies and skills from the freshly fetched
`origin/main` with `git show origin/main:<path>` in the relevant repository.
If fetch failed or Core is absent, use the upstream links below and flag
any policy you cannot verify.

## Hard stops (zero exceptions)

- **No credential transport:** PIN1, PIN2, PUK, and CAN never travel over
  any network (including RAPP; PIN1 cached on-device, PIN2 prompts only
  on the phone; [credential-custody.md](https://github.com/refineid/core/blob/main/Documentation/security/credential-custody.md)).
- **Zero credential logging:** never log or format PIN1, PIN2, PUK, CAN,
  candidate lengths (`\(pin.count)`), or offsets anywhere. Debug builds
  report failures to `DevErrorLog` (`#if DEBUG`, unified log
  `fi.refineid.ReFineID` / `errors`) with event/cause only; TestFlight
  and Release builds log nothing.
- **Keychain namespace:** everything stored in Keychain lives under
  `fi.refineid.*` (app-managed state only — pairings, credentials, and
  remembered CAN — so wiping it forgets all app state and nothing
  external owned by the user).
- **Public repo:** never put credentials, personal data, device
  UUIDs/UDIDs (discover hardware/simulators dynamically), private paths,
  or private repo names in commits, PRs, issues, logs, screenshots, or
  fixtures.
- **Retire lint debt with every feature.** Fix at least one pre-existing
  lint finding per feature. While exceptions remain, retire at least one
  by fixing its cause, preferably in the code the feature touches. A paired
  disable and enable count as one exception. Moving a suppression, weakening
  a rule, or giving an unexplained literal a name does not count.
  Remove obsolete directives and configuration exemptions. For inline
  directives, review the output of `Scripts/lint.py regenerate-register`
  and update `Scripts/lint-suppression-register.json` in the same commit.
  Run `Scripts/lint.py check` and name the retired finding in the PR.
- **No gate bypass:** enable hooks once (`git config core.hooksPath Scripts/githooks`;
  runs `Scripts/lint.py`, `Scripts/dss-gate.py`, and trailer checks);
  never `--no-verify` or weaken checks.

## Engineering and build

- **Builds, signing & installs:** go **only** through
  `Scripts/apple-app-store-connect-release-manager.swift` (never raw
  `xcodebuild`, Xcode Organizer, or passing `DEVELOPMENT_TEAM`).
  After feature commits, install via `install-devices` (Mac, connected
  iOS/iPadOS devices, iPad simulator); `install-macos` purges stale
  Launch Services registrations so macOS local-network privacy follows
  `/Applications/RefineID.app`.
- **Tests:** `Scripts/test.py` uses [temporary per-worktree build paths](Documentation/process/macos-vm.md#keep-build-products-temporary)
  and `RefineIDTestHost` (isolated bundle ID). UI tests live in
  `RefineIDUITests.xctestplan` only ([testing-strategy.md](Documentation/testing-strategy.md)).
  Keep virtual-card journeys current with model, feature and UI changes.
  Run the [affected guest groups](Documentation/virtual-id-card.md#running-the-guest-matrix)
  and record device classes, runtimes and gaps in the PR.
  Use the shared supervisor for all test runs. Leave no test app copies,
  runner installations or disposable simulators behind. Follow the
  [cleanup rules](Documentation/process/macos-vm.md#test-cleanup) after interruptions.
- **Two implementations, types, STPA & no backwards compat:** Swift
  `CardCore`/`RappEngine` is a deliberate second reference implementation
  sharing conformance vectors with `refineid/core`. Keep the Apple
  implementation Swift-only. Never build, link, or load Rust in Apple
  targets or generate UniFFI wrappers for them. Run Core separately
  for comparison. Follow `refineid/core`
  [refinement-types.md](https://github.com/refineid/core/blob/main/Documentation/policy/refinement-types.md)
  (no magic numbers), size STPA to the change, and delete replaced
  code/APIs in the same change.
- **Style & docs:** PascalCase, ASCII-only source, yearless `Copyright Petri Koistinen`
  on new and touched files (enforced on commit, push, and CI by `Scripts/touched-files-gate.py`). Comments describe present behavior only; record lasting
  architectural or security rationale in the matching short topic doc under
  `Documentation/design/` (`electronic-signatures.md`, `rapp.md`, `ios.md`,
  `macos.md`, `pin-and-credentials.md`, `network-contract.md`, `ui.md`,
  `ux-redesign.md`, `platform-floor.md`). Cite primary specs
  ([references.md](Documentation/references.md)).

## Workflow and review

- **Roles, issues & review:** follow
  [working-method.md](https://github.com/refineid/core/blob/main/Documentation/policy/working-method.md)
  and
  [Core's review procedure](https://github.com/refineid/core/blob/main/.agents/skills/deep-code-review/SKILL.md).
  Only the front agent writes to the issue tracker (judgment call, not a
  reflex; search open issues first; discuss ambiguous findings with the
  owner or file clear out-of-scope defects directly; unactionable issues
  carry `deferred` or `blocked` with an exit trigger per
  [issue-states.md](Documentation/process/issue-states.md)).
- **Commits & integration:** follow
  [working-method.md](https://github.com/refineid/core/blob/main/Documentation/policy/working-method.md#commits-branching-and-integration)
  for direct commits to a clean, fast-forwarded `main` vs. worktrees
  under `../wt/apple-<topic>` (never under `/tmp`;
  [agent-worktrees.md](Documentation/process/agent-worktrees.md)).
  Imperative commits, no attribution trailers. Front agent runs
  `Scripts/agent-housekeeping.py --clean` before/after write tasks,
  opens PRs for worktree changes, squash-merges once local hooks,
  required review, and any hardware acceptance pass (GitHub Swift
  workflow is manual-only, not a merge gate), and fast-forwards clean
  `main`.
