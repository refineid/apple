#!/usr/bin/env python3
# Copyright 2026 Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
# Usage: Scripts/render-stamp-samples.py [--include-pdf] [output-directory] [rotation-degrees]
"""Build the standalone PDFKit sample generator and run it in the caller's directory."""

from __future__ import annotations

from pathlib import Path
import subprocess
import sys
import tempfile


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    sources = [
        "CardCore/Sources/CardCore/PdfStampRenderer.swift",
        "CardCore/Sources/CardCore/StampMark.swift",
        "CardCore/Sources/CardCore/Values/PdfValues.swift",
        "Scripts/RenderStampSamples.swift",
    ]
    with tempfile.TemporaryDirectory(prefix="stamp-renderer-") as directory:
        binary = Path(directory) / "render-stamps"
        compilation = subprocess.run(["swiftc", *sources, "-o", binary], check=False, cwd=repo_root)
        if compilation.returncode:
            return compilation.returncode
        return subprocess.run([binary, *sys.argv[1:]], check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
