<!-- Copyright Petri Koistinen -->
<!-- SPDX-License-Identifier: Apache-2.0 -->

# Build in a macOS virtual machine

Use a macOS guest on Apple silicon to build and test RefineID without
registering the development app, its extensions, or browser integrations
on the host. The guest can run the Swift packages without an Apple Account,
signing identity, or card reader.

## Create the guest on the host

These steps use [Parallels Desktop](https://kb.parallels.com/en/125561).
The example uses 8 virtual CPUs, 24 GiB of RAM, and a 250000 MB disk.
Adjust for the host and leave room for the installer, Xcode, simulator
runtimes, and build products.

1. Choose a macOS 26 or newer guest supported by both the host and the
   Xcode version you plan to use. Check Xcode's minimum macOS **point
   release**. The app deployment target alone does not determine it.
2. Use the Parallels installation assistant or the command-line example
   below. For a manual install, use a compatible Apple silicon Mac restore
   image (IPSW) from Apple. Apple's
   [latestSupported](https://developer.apple.com/documentation/virtualization/vzmacosrestoreimage/latestsupported)
   API identifies the restore image for the host. If a third-party index
   reports no matching download, check the host's supported image directly.
3. Before first boot, use shared networking (NAT). Disable SmartMount and
   sharing of host folders, clipboard, applications, cloud storage, camera,
   and location. Parallels can otherwise
   [share the host home directory by default](https://kb.parallels.com/en/128842).

For editions with `prlctl`, use a fresh VM name and replace the image
path. Run these commands on the **host**. Stop if a command fails.

```sh
(
  set -e
  vm=apple-dev
  image="$HOME/Downloads/UniversalMac_Restore.ipsw"
  test -f "$image"
  prlctl create "$vm" -o macos --no-hdd --restore-image "$image"
  prlctl set "$vm" --cpus 8 --memsize 24576
  prlctl set "$vm" --device-add hdd --type plain --size 250000
  prlctl set "$vm" --device-set net0 --type shared
  prlctl set "$vm" --shf-host-defined off --shared-clipboard off
  prlctl set "$vm" --shared-cloud off --sh-app-host-to-guest off \
    --sh-app-guest-to-host off --auto-share-camera off
  prlctl set "$vm" --smart-mount off --smart-mount-network-shares off \
    --smart-mount-removable-drives off --smart-mount-dvd-drives off
  prlctl set "$vm" --share-host-location off
  prlctl list -i "$vm"
  prlctl start "$vm"
)
```

Choose **Set Up as New** and create a local account. Skip data migration
and iCloud sign-in. Install macOS maintenance updates before taking a
baseline snapshot. For SSH, enable Remote Login in the guest under
System Settings > General > Sharing. Limit access to the development
account and verify the host key fingerprint from the guest console.
Keep host private keys, signing identities, and release credentials out
of the guest and its snapshots.

## Headless macOS UI guest with Lume

For automated macOS UI tests (`Scripts/test.py virtual-ui macos`) without
a Parallels license, [Lume](https://github.com/trycua/cua) (MIT-licensed,
built on Apple's Virtualization.framework) creates an unattended Apple
silicon guest from Apple's signed IPSW and runs it headlessly over SSH.

### 1. Install Lume and create the guest on the host

```sh
brew install lume
lume config telemetry disable
lume create macos-ci \
  --cpu 6 --memory 16GB --disk-size 120GB \
  --display 2880x1800 --ipsw latest --unattended tahoe
```

Use `2880x1800` (1440×900 logical points at 2× Retina) so tall test
windows and sheets stay hittable on screen. Leave at least ~50 GiB free
on the target volume (a fresh guest uses ~25 GiB sparse, growing to
~35 GiB with Xcode and Python). Pass `--storage /Volumes/<SSD>/lume-vms`
to store the VM on an external SSD. Offline unattended setup skips Setup
Assistant, enables autologin and SSH (`lume` / `lume`), disables
screensaver lock, verifies SSH, and stops the VM.

### 2. Transfer Xcode from the host without VirtioFS symlink loss

Do **not** `ditto` or copy `Xcode.app` directly across a VirtioFS shared
directory: VirtioFS drops nested framework symlinks (such as
`XCSourceControl.framework/{Resources,XCSourceControl,XPCServices}`),
causing `spctl` to reject the bundle (`bundle format unrecognized,
invalid, or unsuitable`). Archive `Xcode.app` to a single flat `.tar` on
the host first, extract it inside the guest, and delete the archive:

```sh
XFER="${TMPDIR%/}/xcode-transfer"
rm -rf "$XFER" && mkdir -p "$XFER"
COPYFILE_DISABLE=1 tar -cf "$XFER/Xcode.tar" -C /Applications Xcode.app

lume run macos-ci --display none --detach \
  --no-clipboard-device --no-audio-device --vnc disabled \
  --shared-dir "${XFER}:ro"
until lume ssh macos-ci true 2>/dev/null; do sleep 2; done

lume ssh macos-ci --timeout 0 'set -euo pipefail
echo lume | sudo -S -v
sudo -n rm -rf /Applications/Xcode.app
sudo -n tar -xpf "/Volumes/My Shared Files/xcode-transfer/Xcode.tar" -C /Applications
spctl --assess --type execute -vv /Applications/Xcode.app
sudo -n xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo -n xcodebuild -license accept < /dev/null
sudo -n xcodebuild -runFirstLaunch < /dev/null
sudo -n DevToolsSecurity -enable
sudo -n dscl . -append /Groups/_developer GroupMembership lume || true
xcodebuild -version
xcrun swift --version
'

rm -rf "$XFER"
```

Note the braces in `"${XFER}:ro"` when using `zsh` (unbraced `"$XFER:ro"`
triggers zsh's `:r` modifier).

### 3. Install Homebrew and Python 3.15 in the guest

Pre-create `/opt/homebrew` owned by `lume:admin` so Homebrew's
noninteractive installer does not require a TTY `sudo` prompt over SSH:

```sh
lume ssh macos-ci --timeout 0 'set -euo pipefail
echo lume | sudo -S sh -c "mkdir -p /opt/homebrew && chown -R lume:admin /opt/homebrew"
if [ ! -x /opt/homebrew/bin/brew ]; then
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi
eval "$(/opt/homebrew/bin/brew shellenv)"
brew install python@3.15
cat << '\''ZSH'\'' > ~/.zshenv
eval "$(/opt/homebrew/bin/brew shellenv)"
export PATH="$(brew --prefix python@3.15)/libexec/bin:$(brew --prefix python@3.15)/bin:$PATH"
export PYTHONPYCACHEPREFIX="${TMPDIR%/}/python-pycache"
ZSH
source ~/.zshenv
python3 --version
'
lume shutdown macos-ci
```

### 4. Authorize UI Automation once on the guest desktop

macOS requires an administrator to approve passwordless UI Automation
Mode once through a desktop system dialog (`automationmodetool` refuses
to run under `sudo`). This approval persists across reboots:

```sh
lume run macos-ci --display native
```

If macOS shows a post-login Apple Account `Setup Assistant` window
(`-MiniBuddyYes`), dismiss it over SSH before opening Terminal:

```sh
lume ssh macos-ci 'defaults write com.apple.SetupAssistant DidSeeCloudSetup -bool true; \
  defaults write com.apple.SetupAssistant MiniBuddyShouldLaunchToResumeSetup -bool false; \
  defaults write com.apple.SetupAssistant MiniBuddyLaunchedPostLogin -bool true; \
  killall "Setup Assistant" 2>/dev/null || true'
```

Open **Terminal** inside the guest window and run:

```sh
automationmodetool enable-automationmode-without-authentication
automationmodetool
```

Authenticate in the macOS prompt with the guest password (`lume`), check
that `automationmodetool` reports `DOES NOT REQUIRE user authentication`,
then flush and shut down gracefully (use `lume shutdown`, not `lume stop`,
so macOS flushes `/var/db/com.apple.dt.automationmode/no-auth-required`
to disk):

```sh
lume ssh macos-ci sync
lume shutdown macos-ci
```

### 5. Run macOS UI tests headlessly

Mount the worktree read-only so builds stay in the guest's `$TMPDIR` and
cannot dirty the host checkout:

```sh
lume run macos-ci --display none --detach \
  --no-clipboard-device --no-audio-device --vnc disabled \
  --shared-dir "/path/to/wt/apple-<topic>:ro"
until lume ssh macos-ci true 2>/dev/null; do sleep 2; done

lume ssh macos-ci --timeout 0 'set -euo pipefail
source ~/.zshenv
cd "/Volumes/My Shared Files/apple-<topic>"
export REFINEID_UI_TEST_GUEST=virtual-mac
python3 -B Scripts/test.py virtual-ui macos MacMvp
'
lume shutdown macos-ci
```

Omit `MacMvp` to run every macOS UI group (`MacMvp`,
`MacDemoModeJourney`, `MacActivationJourney`, `MacPinManagementJourney`,
and `MacSigningJourney`).

## Optional access from other computers on the LAN

Use [bridged networking](https://kb.parallels.com/en/4948) on a trusted
LAN when other devices need to reach the guest directly. First install
the authorized users' **public** keys in the guest. Test key-based SSH
from the host, disable password and keyboard-interactive SSH login in
the guest, and verify a fresh connection. Leave file sharing off.

[Shut down the guest](https://kb.parallels.com/en/128519). On the host,
find the device listed under Wi-Fi and substitute it for `en0` below.

```sh
networksetup -listallhardwareports
vm=apple-dev
prlctl set "$vm" --device-set net0 --type bridged --iface en0
prlctl start "$vm"
```

Check the guest's DHCP address in System Settings > Network. From a
second LAN device, test the guest's local hostname and SSH port with
`nc -vz apple-dev.local 22`, replacing the example name with the guest's
Bonjour name. DHCP addresses can change. If the access point isolates
clients, ask the network administrator about peer access. To return to
NAT, shut down the guest and run
`prlctl set "$vm" --device-set net0 --type shared` on the host.

## Install tools in the guest

Run the remaining commands **inside the guest**. Install
[Xcode](https://developer.apple.com/download/all/?q=Xcode) with Swift
6.4 support. For example, Xcode 27.3 runs on
[macOS 26.6 or later](https://developer.apple.com/xcode/system-requirements/).
Open Xcode and complete first launch. Select that installation
in Xcode settings under Locations > Command Line Tools. For cross-platform
tests, install an iPhone simulator runtime under
[Components](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components).

Install Apple's [Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/)
with `xcode-select --install` as well. After installation, check that
`xcode-select -p` still points to the full Xcode developer directory.
Install [Homebrew](https://docs.brew.sh/Installation) and the tools used
by the hooks and verification scripts. This example uses JDK 21 for DSS.

```sh
eval "$(/opt/homebrew/bin/brew shellenv)"
brew install python@3.15 swiftlint ruff mypy node openjdk@21
export PATH="$(brew --prefix python@3.15)/libexec/bin:$(brew --prefix python@3.15)/bin:$PATH"
export JAVA_HOME="$(brew --prefix openjdk@21)/libexec/openjdk.jdk/Contents/Home"
export PATH="$JAVA_HOME/bin:$PATH"
```

Persist the paths in the guest shell configuration. Verify them in a
new Terminal and, if used, a noninteractive SSH session. Git hooks use
`/usr/bin/env python3`. Apple's system Python may be older.

```sh
xcode-select -p
xcrun swift --version
xcrun --sdk macosx --show-sdk-version
python3 -c 'import sys; assert sys.version_info[:2] == (3, 15), sys.version'
java -version
```

## Keep build products temporary

Keep Git checkouts on the guest's persistent disk. Put disposable builds
in the account's private macOS temporary directory. The test, release,
screenshot, DMG, and local install scripts use
`$TMPDIR/refineid-apple-cache-<uid>/<device>-<inode>/` by default. The
last component identifies the checkout directory, so worktrees can build
in parallel and reuse their own products until the next reboot.

On a dedicated build VM, add these lines to `~/.zshenv` for Terminal
and SSH sessions to keep Python bytecode and tool caches out of the
checkout:

```sh
export PYTHONPYCACHEPREFIX="${TMPDIR%/}/python-pycache"
export RUFF_CACHE_DIR="${TMPDIR%/}/ruff"
export MYPY_CACHE_DIR="${TMPDIR%/}/mypy"
```

In a new shell, quit Xcode and set the guest account's Xcode Derived
Data location once. This preference applies to all its Xcode projects
that use the default location.

```sh
defaults write com.apple.dt.Xcode IDECustomDerivedDataLocation \
  -string "${TMPDIR%/}/refineid-apple-cache-$(id -u)/Xcode"
```

### Test cleanup

`Scripts/RunAppleTests.py` stops its own processes, unregisters the Mac
test applications and their extensions from Launch Services, then removes
the inactive RefineID app, test host and UI runner from the selected
DerivedData products. It performs this cleanup on success, failure,
supervised timeout and handled cancellation. Keep one DerivedData directory
per running job. Compiler and package caches and test reports remain available.
The PR and release gates also clean products from the iOS build step.

`Scripts/test.py virtual-ui` creates a disposable iOS simulator using the
named template's device type and runtime, without copying its contents.
It shuts down and deletes only the simulator it created, including when a
test fails or receives a handled interrupt. The supervisor runs in the
same process so cancellation reaches it before simulator disposal.
Use that entry point for simulator journeys. Direct supervisor
runs do not delete devices or applications installed inside a simulator.

Use the in-memory test credential environment for synthetic primes,
including organization cards. A test that prompts for access to a user's
login Keychain must be stopped and its fixture isolation fixed.

A power loss or a forced process kill can prevent cleanup. After such an
interruption, verify that the job has stopped, run the supervisor again
with the same DerivedData directory and remove only the abandoned job's
disposable simulator. Never reset a shared simulator, clear Launch Services
globally or delete a development installation to clean a test run.

Copy any test reports or artifacts you need to keep out of the temporary
directory before restarting. On the tested macOS 26 guest a reboot cleared
this directory. A suspended VM or restored snapshot can retain old builds.
Installed apps and signing material have separate lifetimes; keep them out
of temporary storage.

### Optional comparison with the Rust reference

Apple implements RAPP in [Swift](../design/rapp.md). Apple builds and
tests must run without a Rust toolchain, generated Rust bindings, or a
Core checkout. Skip this section for Apple development alone.

For side-by-side testing, run the independent Rust reference in a separate
[Core](https://github.com/refineid/core) checkout in the guest. Compare
behavior using the shared conformance vectors. In that checkout, install
stable Rust with [rustup](https://rustup.rs/) and run `brew install sccache`.
For a guest with one Rust checkout, add the following to `~/.zshenv`.
Adjust the Homebrew prefix if needed.

```sh
source "$HOME/.cargo/env"
export RID_RUST_CACHE="${TMPDIR%/}/refineid-rust"
export CARGO_TARGET_DIR="$RID_RUST_CACHE/target"
export CARGO_BUILD_BUILD_DIR="$RID_RUST_CACHE/build/{workspace-path-hash}"
export RUSTC_WRAPPER="/opt/homebrew/bin/sccache"
export SCCACHE_DIR="$RID_RUST_CACHE/sccache"
export SCCACHE_CACHE_SIZE=5G
export REFINEID_DSS_CACHE="$RID_RUST_CACHE/dss"
mkdir -p "$RID_RUST_CACHE"
export CARGO_HOME="$(cd "$RID_RUST_CACHE" && /bin/pwd -P)"
export CARGO_INSTALL_ROOT="$HOME/.cargo"
```

[Cargo](https://doc.rust-lang.org/cargo/reference/config.html#buildbuild-dir)
separates intermediate files by workspace. Use a distinct `CARGO_TARGET_DIR`
per checkout if comparing binaries from several Rust worktrees. The 5 GiB
limit applies to [sccache](https://github.com/mozilla/sccache) alone.

Set [Cargo home](https://doc.rust-lang.org/cargo/guide/cargo-home.html)
to the physical path inside the temporary directory. UniFFI's template
generator resolves paths relative to downloaded source files. Symlinking
only the registry can make those relative paths point outside the source
tree. Keep rustup and installed command-line tools under the home directory.
Cargo configuration and credentials in the temporary Cargo home disappear
with the cache. Use this setup in a dedicated development guest.

In a new shell in the Core checkout, run `cargo test --workspace --locked`
and inspect `sccache --show-stats`. The first Cargo build after a reboot
downloads dependencies again. The toolchain remains installed.

## Verify a clean checkout

```sh
git clone https://github.com/refineid/apple.git
cd apple
git config core.hooksPath Scripts/githooks
python3 -B -m unittest discover -s Scripts -p 'Test*.py'
node Scripts/TestSafariContentScript.mjs
spm=$(python3 -B Scripts/BuildPaths.py spm)
swift test --package-path PKCS11Bridge --scratch-path "$spm/PKCS11Bridge"
swift test --package-path CardCore --scratch-path "$spm/CardCore"
swift test --package-path HardwareHarness --scratch-path "$spm/HardwareHarness"
```

Use [`--scratch-path`](https://docs.swift.org/main/documentation/packagemanagerdocs/swifttest/)
for direct SwiftPM commands. Omitting it creates a package-local `.build`
directory. Leave `SWIFTPM_BUILD_DIR` unset so the packages stay separate.

## Test the Mac app without a signing identity

After a reboot, sign in at the guest desktop before running these tests.
A remote shell alone can leave Xcode unable to contact the test manager.
From the checkout or a [worktree](agent-worktrees.md), run the app unit
tests with the unsigned settings from the
[Swift verification workflow](../../.github/workflows/swift.yml).
This builds the test host inside the guest and does not install RefineID
in Applications.

```sh
python3 -B Scripts/RunAppleTests.py \
  -scheme RefineID -destination platform=macOS \
  -only-testing:RefineIDTests -quiet \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO
```

To verify cleanup, run these commands from the same checkout after the
tests and again after rebooting the guest, before running more builds.
The second check should report both directories absent.

```sh
for kind in spm derived-data; do
  dir=$(python3 -B Scripts/BuildPaths.py "$kind") || break
  if test -d "$dir"; then du -sh "$dir"; else echo "$kind absent"; fi
done
```

This diagnostic does not replace the required
[test gates](../testing-strategy.md) or signed hardware checks. The
headless macOS UI suites run in a provisioned Tart or Lume VM outside
the host desktop. Verify card readers,
CryptoTokenKit, and connected devices on physical hardware. Use the
[release manager](../../README.md#development) for signed app builds and
development installs.
