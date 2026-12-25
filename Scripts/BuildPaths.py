# Copyright 2026 Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Disposable build products are isolated by user and checkout."""

import argparse
import os
from pathlib import Path
import tempfile


def user_cache() -> Path:
    return Path(tempfile.gettempdir()).resolve() / f"refineid-apple-cache-{os.getuid()}"


def worktree_cache(root: Path) -> Path:
    # Directory identity keeps two checkouts named "apple" separate, even via symlinks.
    directory = root.stat()
    return user_cache() / f"{directory.st_dev}-{directory.st_ino}"


def derived_data_path(root: Path) -> Path:
    override = os.environ.get("REFINEID_APPLE_DERIVED_DATA")
    return root / override if override else worktree_cache(root) / "DerivedData"


def package_cache(root: Path) -> Path:
    override = os.environ.get("REFINEID_APPLE_SPM_CACHE")
    return root / override if override else worktree_cache(root) / "spm"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", choices=("spm", "derived-data"))
    root = Path(__file__).resolve().parent.parent
    directory = parser.parse_args().directory
    print(package_cache(root) if directory == "spm" else derived_data_path(root))
