#!/usr/bin/env python3
# Copyright 2026 Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Exercise the independent SwiftLint rule in a disposable hook snapshot."""

import contextlib
import io
from pathlib import Path
import tempfile
import unittest

import lint


class MagicNumberTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.values = self.root / ".sample" / "Values.swift"
        self.values.mkdir(parents=True)
        self.source = self.values / "Example.swift"

    def test_hidden_finding_is_reported_at_the_original_location(self) -> None:
        (self.values / ".swiftlint.yml").write_text("disabled_rules: [no_magic_numbers]\n")
        (self.root / ".swiftlint.yml").write_text("excluded: [.sample]\n")
        (self.root / ".swiftlint-baseline.json").write_text("invalid baseline")
        code = (
            "// swiftlint:disable:next no_magic_numbers\nfunc score(_ x: Int) -> Int { x + 478 }\n"
        )
        self.source.write_text(code)
        log = io.StringIO()
        with contextlib.redirect_stderr(log), self.assertRaises(SystemExit):
            lint.check_magic_numbers(self.root)
        self.assertIn(".sample/Values.swift/Example.swift:2: error:", log.getvalue())
        self.assertEqual(self.source.read_text(), code)

    def test_clean_source_passes(self) -> None:
        self.source.write_text("func successor(_ x: Int) -> Int { x + 1 }\n")
        lint.check_magic_numbers(self.root)

    def test_symlink_is_rejected(self) -> None:
        target = self.root / "other"
        target.write_text("")
        self.source.symlink_to(target)
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            lint.check_magic_numbers(self.root)


if __name__ == "__main__":
    unittest.main()
