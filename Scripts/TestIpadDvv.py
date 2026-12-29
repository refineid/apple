#!/usr/bin/env python3
# Copyright 2026 Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Check the Finnish DVV certificate chooser on a dedicated paired iPad simulator.

See troubleshooting.md. Stop Safari at the chooser without tapping the screen.
"""

import json
import os
import subprocess
import time
from typing import Any

AUTH_HOST = "auth.dvv.fineid.fi"
SAFARI = "com.apple.mobilesafari"


def run(*args: str) -> str:
    result = subprocess.run(args, capture_output=True, timeout=20, check=False)
    if result.returncode:
        raise SystemExit(f"{args[0]} failed. Check the test devices and tools.")
    return result.stdout.decode(errors="replace")


def ipad() -> str:
    devices = json.loads(run("xcrun", "simctl", "list", "devices", "available", "-j"))
    matches = [
        device["udid"]
        for group in devices["devices"].values()
        for device in group
        if device["state"] == "Booted" and ".iPad-" in device.get("deviceTypeIdentifier", "")
    ]
    if len(matches) != 1 or matches[0] != os.environ.get("IPAD_UDID"):
        raise SystemExit("Set IPAD_UDID to the single booted test iPad.")
    return str(matches[0])


def nodes(root: dict[str, Any]) -> list[dict[str, Any]]:
    return [root, *(node for child in root.get("children", []) for node in nodes(child))]


def check_chooser(device: str) -> None:
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        time.sleep(1)
        apps = json.loads(run("axe", "describe-ui", "--udid", device))
        if len(apps) != 1 or apps[0].get("AXLabel") != "Safari":
            continue
        sheets = [n for n in nodes(apps[0]) if n["type"] == "Sheet"]
        if len(sheets) != 1:
            continue
        title = (sheets[0].get("AXLabel") or "").lower()
        if title != f"\u201d{AUTH_HOST}\u201d vaatii asiakasvarmenteen":
            raise SystemExit("Unexpected Safari sheet.")
        buttons = [
            n.get("AXLabel") for n in nodes(sheets[0]) if n["type"] == "Button" and n.get("enabled")
        ]
        if buttons.count("Kumoa") != 1 or buttons.count("Jatka") != 1:
            raise SystemExit("Expected enabled Finnish cancel and continue buttons.")
        return
    raise SystemExit("Safari did not offer the DVV certificate.")


def main() -> None:
    if os.environ.get("REFINEID_REAL_CARD_TESTS") != "1":
        raise SystemExit("Requires REFINEID_REAL_CARD_TESTS=1 and a dedicated test simulator.")
    device = ipad()
    run("axe", "--version")
    # Restart Safari without removing the paired app, tabs or website data.
    run("xcrun", "simctl", "launch", device, SAFARI)
    run("xcrun", "simctl", "terminate", device, SAFARI)
    time.sleep(1)
    run("xcrun", "simctl", "openurl", device, f"https://{AUTH_HOST}/api/v1/auth/test?locale=fi")
    try:
        check_chooser(device)
    finally:
        run("xcrun", "simctl", "terminate", device, SAFARI)
    print("PASS. Safari offered the DVV identity.")


if __name__ == "__main__":
    try:
        main()
    except OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError:
        raise SystemExit("Could not inspect the test devices safely.") from None
