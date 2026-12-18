# Local card recovery on macOS

<!-- Copyright 2026 Petri Koistinen -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

A reader can report a valid card while macOS offers no login identity.
RefineID can recover local access by reading the card directly. System
login still requires CryptoTokenKit to publish a token. The
[Mac identity line](macos.md#the-identity-line-local-cards) shows the
holder's name and a reinsertion reminder when only local access works.

## Why the app reads the card directly

On 2026-12-18, an inserted FINEID card lost its published identity around
the time the token extension was replaced. The reader continued to report
a valid card. The sequence suggests a discovery problem during replacement.
It does not establish why macOS withdrew the token.

| Experiment on the same insertion | Observed result |
|---|---|
| PC/SC reset on disconnect (`SCARD_RESET_CARD`) | The call succeeded. The identity remained absent. |
| Sandboxed probe with exclusive access, power down (`SCARD_UNPOWER_CARD`) and reconnect | Both calls succeeded. The identity remained absent. |
| Direct CryptoTokenKit session | The app read and parsed the authentication certificate. |
| Recovery in the isolated Mac test host | The holder appeared in the local model. A second certificate read through the normal operation path succeeded while the login model remained unavailable. |

A successful reset tells us that PC/SC accepted the operation. It gives
no evidence of token publication. Repeating resets could disrupt other
clients, so the app makes one bounded read instead. The development
installer later restarted the user's token watcher. A token appeared
after app launch. That sequence cannot establish that local recovery
restored system login. The experiments involved no signing or credential
changes. See [PR 47](https://github.com/refineid/apple/pull/47).

## Recovery sequence

[ActivationWatch](../../Sources/App/ActivationWatch.swift) starts both
[deadlines](../../Sources/App/SettleDeadline.swift) when it enters
`.reading`. Times below are measured from that transition.

| Event | Action |
|---|---|
| Card present without an identity | Show the reading status and give CryptoTokenKit first access. |
| Four seconds, still waiting | Attempt one [local read](../../Sources/App/LocalCardRecovery.swift) on a background queue. |
| Read succeeds before the deadline | Enter `.recovered`, cancel the warning timer and enable local operations. Keep watching for system publication. |
| Ten seconds, still waiting | Cancel the pending read and ask for reinsertion. A late read cannot replace the warning. |
| Identity or activation token arrives | Retire local recovery and follow the published identity or activation flow. |
| Recovered card becomes invalid | Clear that holder and check presence again. A fast swap can start a fresh wait even if the reader never appeared empty to the UI. |

Exactly one slot may be occupied. Empty secondary slots are harmless.
The slot must contain a valid, unclaimed contact card from a
[recognized FINEID family](../card-types.md). The app checks eligibility
before and after the session. It requires a holder name from the
authentication certificate, a successful activation classification and
no outstanding activation needs. An unreadable or ambiguous result
leaves the reinsertion warning scheduled.

## Safety controls (STPA)

- **Wrong card.** Removal permanently invalidates the original
  [TKSmartCard](https://developer.apple.com/documentation/cryptotokenkit/tksmartcard).
  Each operation creates a fresh card object, then checks the original
  is still valid. A reader name or matching card model cannot establish
  that the same card is present.
- **Stale request.** [CardRequest](../../Sources/App/CardRequest.swift)
  retains the recovered selection across asynchronous work. Signing
  checks again after the prompt. A changed recovery selection blocks
  the request, including between batch documents. Recovery never
  submits credentials or replays interrupted work.
- **Interference with another client.** The app uses an exclusive session.
  [RecoveryChannel](../../Sources/App/RecoveryChannel.swift) checks
  cancellation before each command. A session that opens after cancellation
  ends without starting the read. A command already sent may finish.
- **False login availability.** Only a published identity observed through
  [TKTokenWatcher](https://developer.apple.com/documentation/cryptotokenkit/tktokenwatcher)
  establishes system availability. Local recovery leaves the login model
  unchanged.

## Mac App Store boundary

The shipped recovery path uses public CryptoTokenKit APIs and the existing
[smart-card entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.smartcard)
in the [sandboxed Store configuration](../../Config/RefineID-Store.entitlements).
Keep service restarts, extension registration commands, privileged helpers
and private APIs out of app recovery. The development installer is separate
from the shipped app. Review the distribution build against
[App Review Guidelines 2.4.5 and 2.5.1](https://developer.apple.com/app-store/review/guidelines/).
Development tests cannot predict App Review acceptance.

## Regression checks

[LocalCardRecoveryTests](../../Tests/RefineIDTests/LocalCardRecoveryTests.swift)
cover slot eligibility and cancellation between commands.
[SettleDeadlineTests](../../Tests/RefineIDTests/SettleDeadlineTests.swift)
cover timing, one-shot recovery and cancellation during a read.

For an owner-coordinated hardware check, leave a supported contact card
inserted across a development update. Reproduction is intermittent.

1. Confirm the slot is valid and the login watcher has no local identity.
   If a token already appeared, the run exercises normal discovery.
   Preserve a stalled insertion by avoiding further installs and resets.
2. Keep the status window open. Check for the holder line and system
   login reminder after the four-second delay. Wait past ten seconds
   and verify the warning does not replace a recovered holder.
3. Verify a second read of the authentication certificate through the
   normal reader path. Check system publication independently. Record
   only outcomes, never holder data, token identifiers or credentials.
4. Check removal and rapid replacement. The old selection must become
   unusable. When a system identity appears, the reminder must clear.
   With an ineligible card and no token, verify the ten-second warning.
