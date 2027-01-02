#!/usr/bin/env python3
# Copyright Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Exercise session startup against local Git remotes."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().with_name("agent-housekeeping.py")


class SessionSyncTests(unittest.TestCase):
    def setUp(self) -> None:
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        directory = tempfile.TemporaryDirectory(dir=SCRIPT.parents[2])
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        self.remote = root / "remote"
        self.apple = root / "apple"
        self.core = root / "core"
        self.feature = root / "feature"
        self.git(root, "init", "-b", "main", str(self.remote))
        self.commit(self.remote, "base")
        for repo in (self.apple, self.core):
            self.git(root, "clone", str(self.remote), str(repo))
        url = "https://github.com/refineid/core.git"
        self.git(self.core, "remote", "set-url", "origin", url)
        self.git(self.core, "config", f"url.{self.remote}.insteadOf", url)
        self.env.update(
            GIT_CONFIG_COUNT="1", GIT_CONFIG_KEY_0="protocol.allow", GIT_CONFIG_VALUE_0="never"
        )
        self.git(self.core, "config", "protocol.file.allow", "always")
        self.git(self.apple, "config", "protocol.file.allow", "always")
        self.git(self.apple, "worktree", "add", "-b", "topic", str(self.feature))
        self.base = self.git(self.apple, "rev-parse", "HEAD")
        self.commit(self.remote, "policy")
        self.tip = self.git(self.remote, "rev-parse", "HEAD")

    def git(self, root: Path, *args: str) -> str:
        return subprocess.check_output(
            ["git", *args], cwd=root, env=self.env, text=True, stderr=subprocess.PIPE
        ).strip()

    def commit(self, root: Path, subject: str) -> None:
        self.git(
            root,
            "-c",
            "user.name=Test",
            "-c",
            "user.email=test@example.invalid",
            "commit",
            "--allow-empty",
            "-m",
            subject,
        )

    def sync(self, expected: int) -> None:
        result = subprocess.run(
            [sys.executable, str(SCRIPT), "--sync"],
            cwd=self.feature,
            env=self.env,
            capture_output=True,
            check=False,
            text=True,
        )
        self.assertEqual(result.returncode, expected, result.stderr)
        self.assertEqual(self.git(self.feature, "rev-parse", "HEAD"), self.base)

    def test_clean_primary(self) -> None:
        self.sync(0)
        for repo in (self.apple, self.core):
            self.assertEqual(self.git(repo, "rev-parse", "HEAD"), self.tip)

    def test_dirty_primary(self) -> None:
        note = self.core / "local"
        note.write_text("keep")
        self.sync(1)
        self.assertEqual(note.read_text(), "keep")
        self.assertEqual(self.git(self.core, "rev-parse", "HEAD"), self.base)
        self.assertEqual(self.git(self.core, "rev-parse", "origin/main"), self.tip)
        self.assertEqual(self.git(self.apple, "rev-parse", "HEAD"), self.tip)

    def test_diverged_primary(self) -> None:
        self.commit(self.apple, "local")
        local = self.git(self.apple, "rev-parse", "HEAD")
        self.sync(1)
        self.assertEqual(self.git(self.apple, "rev-parse", "HEAD"), local)
        self.assertEqual(self.git(self.core, "rev-parse", "HEAD"), self.tip)

    def test_failed_fetch(self) -> None:
        self.git(self.apple, "remote", "set-url", "origin", str(self.apple / "missing"))
        self.sync(1)
        self.assertEqual(self.git(self.apple, "rev-parse", "HEAD"), self.base)
        self.assertEqual(self.git(self.core, "rev-parse", "HEAD"), self.tip)

    def test_other_branch(self) -> None:
        self.git(self.apple, "switch", "-c", "work")
        self.sync(1)
        self.assertEqual(self.git(self.apple, "branch", "--show-current"), "work")
        self.assertEqual(self.git(self.apple, "rev-parse", "HEAD"), self.base)


if __name__ == "__main__":
    unittest.main()
