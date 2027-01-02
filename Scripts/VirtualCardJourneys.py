# Copyright Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Run the virtual card through the public UI on macOS VMs or iOS simulators."""

import argparse
from collections.abc import Iterator
from contextlib import contextmanager
import json
from pathlib import Path
import re
import subprocess
import tempfile

import BuildPaths
import RunAppleTests

UI = Path(__file__).resolve().parent.parent / "Tests/RefineIDUITests"
MAC = (
    "MacMvp",
    "MacDemoModeJourney",
    "MacActivationJourney",
    "MacPinManagementJourney",
    "MacSigningJourney",
)
COMMON = (
    "VirtualIDCardDeviceClass",
    "VirtualIDCardEditor",
    "VirtualIDCardPIN",
    "VirtualIDCardSigning",
)
MOBILE = {
    "iphone": (*COMMON, "VirtualIDCardActivation", "SetupActionsJourney"),
    "ipad": (*COMMON, "RequesterScreen"),
}
SIMULATORS = {"iphone": "RefineID-Test-phone", "ipad": "RefineID-Test-pad"}
IOS_RUNTIME_VERSION = re.compile(r"\.iOS-(\d+)-(\d+)(?:-(\d+))?$")


def _runtime_version(runtime: str) -> tuple[int, ...]:
    match = IOS_RUNTIME_VERSION.search(runtime)
    if match is None:
        return ()
    return tuple(int(part) for part in match.groups() if part is not None)


def _fallback_simulator(
    devices_by_runtime: dict[str, list[dict[str, object]]], family: str
) -> tuple[str, str] | None:
    prefix = family.lower()
    runtimes = sorted(
        (runtime for runtime in devices_by_runtime if ".iOS-" in runtime),
        key=_runtime_version,
        reverse=True,
    )
    for runtime in runtimes:
        for device in devices_by_runtime[runtime]:
            if device.get("isAvailable") is False:
                continue
            device_type = device.get("deviceTypeIdentifier")
            if isinstance(device_type, str) and device_type.lower().startswith(prefix):
                return runtime, device_type
    return None


def selectors(platform: str) -> dict[str, list[str]]:
    """Keep groups within the supervisor deadline and exclude unsupported NFC routes."""
    groups: dict[str, list[str]] = {}
    suites = MAC if platform == "macos" else (*MOBILE[platform], "VirtualIDCard")
    for suite in suites:
        name = f"{suite}UITests"
        source = (UI / f"{name}.swift").read_text()
        methods = re.findall(r"^ +internal func (test\w+)\(", source, re.MULTILINE)
        if not methods:
            raise SystemExit(f"No UI tests found for {name}")
        for method in methods:
            group = suite
            if suite == "VirtualIDCard":
                if platform == "ipad" and "NFC" in method:
                    continue
                group = "faults" if method.startswith("testFaultPreset") else "scenarios"
            groups.setdefault(group, []).append(f"{name}/{method}")
    return groups


@contextmanager
def destination(platform: str) -> Iterator[str]:
    if platform == "macos":
        yield "platform=macOS"
        return
    name = SIMULATORS[platform]
    data = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
    devices_by_runtime = json.loads(data)["devices"]
    family = f"com.apple.CoreSimulator.SimDeviceType.{platform}-"
    matches = [
        (runtime, device["deviceTypeIdentifier"])
        for runtime, devices in devices_by_runtime.items()
        if ".iOS-" in runtime
        for device in devices
        if device["name"] == name
    ]
    if len(matches) > 1 or (
        len(matches) == 1 and not matches[0][1].lower().startswith(family.lower())
    ):
        raise SystemExit(f"Create exactly one dedicated {platform} simulator named {name}")
    if matches:
        runtime, device_type = matches[0]
    else:
        fallback = _fallback_simulator(devices_by_runtime, family)
        if fallback is None:
            raise SystemExit(f"Create exactly one dedicated {platform} simulator named {name}")
        runtime, device_type = fallback
    simulator = ["xcrun", "simctl"]
    device_id = subprocess.check_output(
        [*simulator, "create", f"{name}-temporary", device_type, runtime], text=True
    ).strip()
    if not device_id:
        raise SystemExit("Failed to create a disposable simulator")
    try:
        yield f"platform=iOS Simulator,id={device_id}"
    finally:
        subprocess.run([*simulator, "shutdown", device_id], capture_output=True, check=False)
        if subprocess.run(
            [*simulator, "delete", device_id], capture_output=True, check=False
        ).returncode:
            raise SystemExit("Could not remove the temporary UI simulator")


def run(arguments: list[str], derived_data: Path) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("macos", *MOBILE))
    parser.add_argument("group", nargs="*")
    args = parser.parse_args(arguments)
    groups = selectors(args.platform)
    if set(args.group) - groups.keys():
        parser.error("Choose groups from " + ", ".join(groups))
    if args.platform == "macos" and not RunAppleTests.virtual_mac_guest():
        parser.error("Use a dedicated macOS virtual machine")
    # Queue cancellation during simulator creation and disposal. While the
    # group is running the supervisor handles signals and reaps its children.
    try:
        with RunAppleTests.SignalEvents() as cancellation:
            with destination(args.platform) as target:
                for group in args.group or groups:
                    cancellation.raise_if_requested()
                    run_group(group, groups[group], target, derived_data)
            cancellation.raise_if_requested()
    except RunAppleTests.TestInterruption as interrupted:
        raise SystemExit(RunAppleTests.SIGNAL_EXIT_STATUS_BASE + interrupted.signum) from None


def run_group(group: str, tests: list[str], target: str, derived_data: Path) -> None:
    cache = BuildPaths.user_cache()
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    print(f"Running {group} ({len(tests)} tests)", flush=True)
    result = Path(tempfile.mkdtemp(prefix="virtual-ui-", dir=cache)) / "tests.xcresult"
    command = [
        "-scheme",
        "RefineID",
        "-testPlan",
        "RefineIDUITests",
        "-destination",
        target,
        "-derivedDataPath",
        str(derived_data),
        "-parallel-testing-enabled",
        "NO",
        "-resultBundlePath",
        str(result),
        *(f"-only-testing:RefineIDUITests/{test}" for test in tests),
        "-quiet",
    ]
    if target == "platform=macOS":
        entitlements = UI.parents[1] / "Config/RefineIDTestHost.entitlements"
        command.extend(
            [
                "CODE_SIGN_IDENTITY=-",
                "CODE_SIGN_STYLE=Manual",
                f"CODE_SIGN_ENTITLEMENTS={entitlements}",
                "PROVISIONING_PROFILE_SPECIFIER=",
            ]
        )
    if RunAppleTests.main(command):
        raise SystemExit(f"{group} failed. Inspect the guest test result.")
    summary = json.loads(
        subprocess.check_output(
            ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result)]
        )
    )
    if summary["totalTestCount"] != len(tests) or summary["passedTests"] != len(tests):
        raise SystemExit(f"{group} did not run and pass every selected test")
