#!/usr/bin/env python3
# Copyright 2026 Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Exercise the formatter in disposable repositories without touching the parent index."""

from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

import format as project_format

SCRIPT = Path(__file__).with_name("format.py").resolve()
ROOT = SCRIPT.parents[1]
HEADER = b"#!/usr/bin/env swift\n// Copyright 2026 Petri Koistinen\n"


class FormatTests(unittest.TestCase):
    def setUp(self) -> None:
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        self.git("init", "--quiet", "--object-format=sha256")
        self.git("config", "user.name", "Formatter fixture")
        self.git("config", "user.email", "format@example.invalid")
        for config in (".swift-format", "pyproject.toml"):
            shutil.copyfile(ROOT / config, self.root / config)
            self.git("add", config)
        (self.root / "Scripts").mkdir()

    def git(self, *args: str) -> bytes:
        return subprocess.check_output(["git", *args], cwd=self.root, env=self.env)

    def formatter(self, *args: str) -> None:
        subprocess.run(
            [sys.executable, "-B", str(SCRIPT), *args],
            cwd=self.root,
            env=self.env,
            capture_output=True,
            check=True,
        )

    def test_interpreter_and_permissions_survive_all_modes(self) -> None:
        script = self.root / "Scripts" / "tool with spaces.swift"
        source = HEADER + b"let value=1\n"
        for mode in ([str(script)], [], ["--staged"]):
            with self.subTest(mode=mode):
                script.write_bytes(source)
                script.chmod(script.stat().st_mode | stat.S_IXUSR)
                if mode == ["--staged"]:
                    self.git("add", "Scripts")
                self.formatter(*mode)
                expected = HEADER + b"let value = 1\n"
                self.assertTrue(script.stat().st_mode & stat.S_IXUSR)
                if mode == ["--staged"]:
                    self.assertTrue(self.git("ls-files", "-s", "Scripts").startswith(b"100755 "))
                    self.assertEqual(self.git("show", ":Scripts/" + script.name), expected)
                    self.assertEqual(script.read_bytes(), source)
                else:
                    self.assertEqual(script.read_bytes(), expected)

    def test_partial_index_preserves_working_files_and_literal_names(self) -> None:
        fixtures = {
            "Scripts/-named\nfixture.swift": (HEADER + b"let a=1\n", HEADER + b"let a = 1\n"),
            "Scripts/literal[1].py": (b"a=1\n", b"a = 1\n"),
            "-helper.py": (b"a=1\n", b"a = 1\n"),
        }
        for name in fixtures:
            (self.root / name).write_bytes(b"baseline\n")
        self.git("add", "--all")
        self.git("commit", "--quiet", "-m", "Populate source fixtures")
        note = self.root / "note.txt"
        note.write_bytes(b"independent edit\n")
        for name, (before, _) in fixtures.items():
            (self.root / name).write_bytes(before)
        self.git("add", "--all")
        for name in fixtures:
            (self.root / name).write_bytes(b"working copy only\n")
        self.formatter("--staged")
        self.assertEqual(self.git("show", ":note.txt"), note.read_bytes())
        for name, (_, expected) in fixtures.items():
            self.assertEqual(self.git("show", ":" + name), expected)
            self.assertEqual((self.root / name).read_bytes(), b"working copy only\n")

    def test_staged_configuration_with_an_alternate_index(self) -> None:
        main_index = self.root / ".git/index"
        original = main_index.read_bytes()
        index = self.root / ".git/alternate"
        shutil.copyfile(main_index, index)
        self.env["GIT_INDEX_FILE"] = str(index)
        python = self.root / "Scripts/script.py"
        swift = self.root / "tool.swift"
        python.write_bytes(b"x='a'\n")
        swift.write_bytes(b"func f() {\nprint(0)\n}\n")
        self.git("add", "Scripts", "tool.swift")
        (self.root / "pyproject.toml").write_text("[tool.ruff.format]\nquote-style='single'\n")
        config = self.root / ".swift-format"
        settings = json.loads(config.read_text())
        settings["indentation"] = {"spaces": 4}
        config.write_text(json.dumps(settings))
        self.formatter("--staged")
        self.assertEqual(self.git("show", ":Scripts/script.py"), b'x = "a"\n')
        self.assertEqual(self.git("show", ":tool.swift"), b"func f() {\n  print(0)\n}\n")
        self.assertEqual(main_index.read_bytes(), original)
        self.formatter(str(swift), str(python))
        self.assertEqual(swift.read_bytes(), b"func f() {\n    print(0)\n}\n")
        self.assertEqual(python.read_bytes(), b"x = 'a'\n")

    def test_concurrent_index_writes_and_foreign_locks_are_preserved(self) -> None:
        index = self.root / ".git/index"
        original = index.read_bytes()
        snapshot = self.root / ".git/snapshot"
        snapshot.write_bytes(original)
        (self.root / "item.swift").write_bytes(b"let value=1\n")
        self.git("add", "item.swift")
        newer = index.read_bytes()
        lock = self.root / ".git/index.lock"
        with self.assertRaisesRegex(SystemExit, "changed"):
            project_format.publish_index(index, original, snapshot)
        self.assertEqual(index.read_bytes(), newer)
        self.assertFalse(lock.exists())
        lock.write_bytes(b"other command")
        with self.assertRaisesRegex(SystemExit, "locked"):
            project_format.publish_index(index, newer, snapshot)
        self.assertEqual(lock.read_bytes(), b"other command")
        self.assertEqual(index.read_bytes(), newer)

    def test_alias_above_project_and_invalid_mode(self) -> None:
        script = self.root / "Scripts/tool.swift"
        original = HEADER + b"let a=1\n"
        script.write_bytes(original)
        self.git("add", "Scripts")
        script.write_bytes(HEADER + b"let b=2\n")
        with self.assertRaises(subprocess.CalledProcessError):
            self.formatter("--staged", str(script))
        self.assertEqual(script.read_bytes(), HEADER + b"let b=2\n")
        self.assertEqual(self.git("show", ":Scripts/tool.swift"), original)
        with tempfile.TemporaryDirectory() as temp:
            alias = Path(temp) / "alias"
            alias.symlink_to(self.root, target_is_directory=True)
            self.formatter(str(alias / "Scripts/tool.swift"))
        self.assertEqual(script.read_bytes(), HEADER + b"let b = 2\n")

    def test_local_replacement_cannot_substitute_an_unstaged_blob(self) -> None:
        script = self.root / "Scripts/tool.swift"
        source = b"let a=1\n"
        script.write_bytes(source)
        self.git("add", "Scripts")
        original = self.git("rev-parse", ":Scripts/tool.swift").decode().strip()
        script.write_bytes(b"let b=2\n")
        other = self.git("hash-object", "-w", "Scripts/tool.swift").decode().strip()
        self.git("replace", original, other)
        self.formatter("--staged")
        self.assertEqual(self.git("show", ":Scripts/tool.swift"), b"let a = 1\n")
        self.assertEqual(script.read_bytes(), b"let b=2\n")

    def test_symlink_traversal_does_not_change_either_sibling(self) -> None:
        directory = self.root / "Sources/Subdirectory"
        directory.mkdir(parents=True)
        link = self.root / "Scripts/alias"
        link.symlink_to(directory, target_is_directory=True)
        direct = self.root / "Scripts/tool.swift"
        indirect = self.root / "Sources/tool.swift"
        direct.write_bytes(b"let a=1\n")
        indirect.write_bytes(b"let b=2\n")
        with self.assertRaises(subprocess.CalledProcessError):
            self.formatter("Scripts/alias/../tool.swift")
        self.assertEqual(direct.read_bytes(), b"let a=1\n")
        self.assertEqual(indirect.read_bytes(), b"let b=2\n")

    def test_only_project_sources_are_changed(self) -> None:
        (self.root / ".gitignore").write_text("build/\n")
        ignored = self.root / "build" / "ignored.swift"
        ignored.parent.mkdir()
        original = b"let a=1\n"
        ignored.write_bytes(original)
        link = self.root / "link.swift"
        link.symlink_to(ignored)
        source = self.root / "normal.swift"
        source.write_bytes(original)
        self.formatter()
        self.assertEqual(source.read_bytes(), b"let a = 1\n")
        self.assertTrue(link.is_symlink())
        self.assertEqual(ignored.read_bytes(), original)


if __name__ == "__main__":
    unittest.main()
