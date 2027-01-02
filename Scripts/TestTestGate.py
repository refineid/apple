#!/usr/bin/env python3
# Copyright Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Usage: python3 -B Scripts/TestTestGate.py. No attached devices required."""

from contextlib import redirect_stderr
import io
import json
from pathlib import Path
import re
import signal
import tempfile
import unittest
from unittest.mock import patch

import RunAppleTests
import test as test_gate
import VirtualCardJourneys as journeys

SYNTHETIC_RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-99-0"
STALE_UDID = "00000000-0000-0000-0000-000000000001"
HEALTHY_UDID = "00000000-0000-0000-0000-000000000002"
SECOND_STALE_UDID = "00000000-0000-0000-0000-000000000003"
EXPECTED_FAILURE_CODE = 1


class VirtualCardCoverageTests(unittest.TestCase):
    def test_disposable_device_is_removed_after_failure(self) -> None:
        template = {
            "name": journeys.SIMULATORS["ipad"],
            "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPad-Synthetic",
        }
        listing = json.dumps({"devices": {SYNTHETIC_RUNTIME: [template]}})
        with (
            patch("subprocess.check_output", side_effect=[listing, HEALTHY_UDID]),
            patch("subprocess.run") as command,
        ):
            command.return_value.returncode = 0
            with (
                self.assertRaisesRegex(RuntimeError, "synthetic"),
                journeys.destination("ipad") as target,
            ):
                self.assertEqual(target, f"platform=iOS Simulator,id={HEALTHY_UDID}")
                raise RuntimeError("synthetic")
            self.assertEqual(
                [call.args[0][-2:] for call in command.call_args_list],
                [["shutdown", HEALTHY_UDID], ["delete", HEALTHY_UDID]],
            )

    def test_iphone_destination_falls_back_to_available_device_type(self) -> None:
        available = {
            "name": "iPhone Synthetic",
            "isAvailable": True,
            "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-Synthetic",
        }
        listing = json.dumps({"devices": {SYNTHETIC_RUNTIME: [available]}})
        with (
            patch("subprocess.check_output", side_effect=[listing, HEALTHY_UDID]) as query,
            patch("subprocess.run") as command,
        ):
            command.return_value.returncode = 0
            with journeys.destination("iphone") as target:
                self.assertEqual(target, f"platform=iOS Simulator,id={HEALTHY_UDID}")
            self.assertIn("create", query.call_args_list[1].args[0])
            self.assertEqual(
                [call.args[0][-2:] for call in command.call_args_list],
                [["shutdown", HEALTHY_UDID], ["delete", HEALTHY_UDID]],
            )

    def test_simulator_journeys_run_on_dev_mac_while_macos_requires_guest(self) -> None:
        available = {
            "name": "iPhone Synthetic",
            "isAvailable": True,
            "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-Synthetic",
        }
        listing = json.dumps({"devices": {SYNTHETIC_RUNTIME: [available]}})
        with (
            patch.object(RunAppleTests, "virtual_mac_guest", return_value=False),
            patch.object(journeys, "run_group") as run_group,
            patch("subprocess.check_output", side_effect=[listing, HEALTHY_UDID]),
            patch("subprocess.run") as command,
        ):
            command.return_value.returncode = 0
            journeys.run(["iphone", "VirtualIDCardEditor"], Path("unused"))
            run_group.assert_called_once()
        with (
            patch.object(RunAppleTests, "virtual_mac_guest", return_value=False),
            redirect_stderr(io.StringIO()),
            self.assertRaises(SystemExit),
        ):
            journeys.run(["macos", "MacMvp"], Path("unused"))

    def test_cancellation_during_creation_still_deletes_the_owned_device(self) -> None:
        template = {
            "name": journeys.SIMULATORS["iphone"],
            "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-Synthetic",
        }

        def simulate(command: list[str], **_options: object) -> str:
            if "create" in command:
                signal.raise_signal(signal.SIGTERM)
                return HEALTHY_UDID
            return json.dumps({"devices": {SYNTHETIC_RUNTIME: [template]}})

        with (
            patch.object(RunAppleTests, "virtual_mac_guest", return_value=True),
            patch.object(journeys, "run_group") as run_group,
            patch("subprocess.check_output", side_effect=simulate),
            patch("subprocess.run") as command,
        ):
            command.return_value.returncode = 0
            with self.assertRaises(SystemExit) as stopped:
                journeys.run(["iphone"], Path("unused"))
            self.assertEqual(
                stopped.exception.code,
                RunAppleTests.SIGNAL_EXIT_STATUS_BASE + signal.SIGTERM,
            )
            run_group.assert_not_called()
            self.assertEqual(command.call_args.args[0][-2:], ["delete", HEALTHY_UDID])

    def test_device_groups_include_the_current_ui(self) -> None:
        mac = journeys.selectors("macos")
        pad = journeys.selectors("ipad")
        phone = journeys.selectors("iphone")
        self.assertIn(
            "MacMvpUITests/testNoCardShowsReaderInstructionAndRemoteSwitch", mac["MacMvp"]
        )
        self.assertIn(
            "RequesterScreenUITests/testIPadShowsOnlyEmptyBoxesForPairing", pad["RequesterScreen"]
        )
        self.assertNotIn("RequesterScreen", phone)
        self.assertNotIn("VirtualIDCardActivation", pad)
        for group in ("scenarios", "faults"):
            self.assertTrue(pad[group])
            self.assertLess(set(pad[group]), set(phone[group]))
            self.assertFalse(any("NFC" in name for name in pad[group]))

    def test_every_editor_preset_has_a_gui_journey(self) -> None:
        root = test_gate.REPO_ROOT
        model = (root / "CardCore/Sources/CardCore/VirtualIDCard+Scenarios.swift").read_text()
        gui = (root / "Tests/RefineIDUITests/VirtualIDCardUITests.swift").read_text()
        for enum, helper in (("Scenario", "assertScenario"), ("FaultPreset", "assertFaultPreset")):
            with self.subTest(enum=enum):
                body = model.split(f"public enum {enum}:", 1)[1].split("\n  }", 1)[0]
                cases = re.findall(r"^    case (.+)$", body, re.MULTILINE)
                self.assertTrue(cases)
                expected = []
                for case in cases:
                    parsed = re.fullmatch(r'(\w+)(?: = "([^"]+)")?', case)
                    if parsed is None:
                        self.fail(f"Update virtual-card coverage check for {enum}.{case}")
                    expected.append(parsed[2] or parsed[1])
                exercised = re.findall(rf'^ +{helper}\(\s*"([^"]+)"', gui, re.MULTILINE)
                self.assertCountEqual(expected, exercised)


class SimulatorSelectionTests(unittest.TestCase):
    def test_selects_healthy_simulator_by_udid_when_stale_precedes_it(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stale_data = root / "stale-device" / "data"
            healthy_data = root / "healthy-device" / "data"
            healthy_data.mkdir(parents=True)

            payload: dict[str, object] = {
                "devices": {
                    SYNTHETIC_RUNTIME: [
                        {
                            "name": "iPhone Synthetic",
                            "udid": STALE_UDID,
                            "isAvailable": True,
                            "dataPath": str(stale_data),
                        },
                        {
                            "name": "iPhone Synthetic",
                            "udid": HEALTHY_UDID,
                            "isAvailable": True,
                            "dataPath": str(healthy_data),
                        },
                    ]
                }
            }

            destination = test_gate.select_iphone_simulator_destination(payload)
            self.assertEqual(destination, f"platform=iOS Simulator,id={HEALTHY_UDID}")

    def test_fails_with_recovery_steps_when_only_stale_simulators_exist(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stale_one = root / "missing-one" / "data"
            stale_two = root / "missing-two" / "data"

            payload: dict[str, object] = {
                "devices": {
                    SYNTHETIC_RUNTIME: [
                        {
                            "name": "iPhone Stale A",
                            "udid": STALE_UDID,
                            "isAvailable": True,
                            "dataPath": str(stale_one),
                        },
                        {
                            "name": "iPhone Stale B",
                            "udid": SECOND_STALE_UDID,
                            "isAvailable": True,
                            "dataPath": str(stale_two),
                        },
                    ]
                }
            }

            stderr_buf = io.StringIO()
            with redirect_stderr(stderr_buf), self.assertRaises(SystemExit) as ctx:
                test_gate.select_iphone_simulator_destination(payload)

            self.assertEqual(ctx.exception.code, EXPECTED_FAILURE_CODE)
            err = stderr_buf.getvalue()
            self.assertIn("missing data directories", err)
            self.assertIn(STALE_UDID, err)
            self.assertIn("xcrun simctl", err)

    def test_fails_when_no_iphone_simulator_exists(self) -> None:
        payload: dict[str, object] = {
            "devices": {
                SYNTHETIC_RUNTIME: [
                    {
                        "name": "iPad Synthetic",
                        "udid": HEALTHY_UDID,
                        "isAvailable": True,
                        "dataPath": "/nonexistent/ipad",
                    }
                ]
            }
        }

        stderr_buf = io.StringIO()
        with redirect_stderr(stderr_buf), self.assertRaises(SystemExit) as ctx:
            test_gate.select_iphone_simulator_destination(payload)

        self.assertEqual(ctx.exception.code, EXPECTED_FAILURE_CODE)
        self.assertIn("No iPhone simulator is available", stderr_buf.getvalue())


class StepCollectorTests(unittest.TestCase):
    def test_collects_all_failures_without_stopping_early(self) -> None:
        collector = test_gate.StepCollector("Release gate")
        executed: list[str] = []

        def fail_first() -> None:
            executed.append("first")
            raise test_gate.GateStepError("first failure")

        def pass_second() -> None:
            executed.append("second")

        def fail_third() -> None:
            executed.append("third")
            raise SystemExit(EXPECTED_FAILURE_CODE)

        stderr_buf = io.StringIO()
        with redirect_stderr(stderr_buf):
            self.assertFalse(collector.run("Step 1", fail_first))
            self.assertTrue(collector.run("Step 2", pass_second))
            self.assertFalse(collector.run("Step 3", fail_third))
            with self.assertRaises(SystemExit) as ctx:
                collector.finish()

        self.assertEqual(executed, ["first", "second", "third"])
        self.assertEqual(ctx.exception.code, EXPECTED_FAILURE_CODE)
        err = stderr_buf.getvalue()
        self.assertIn("Release gate failed 2 of 3 steps:", err)
        self.assertIn("Step 1: first failure", err)
        self.assertIn("Step 3: exited with status 1", err)

    def test_finish_succeeds_when_all_steps_pass(self) -> None:
        collector = test_gate.StepCollector("PR gate")
        self.assertTrue(collector.run("Only step", lambda: None))
        collector.finish()


if __name__ == "__main__":
    unittest.main()
