#!/usr/bin/env python3
# Copyright 2026 Petri Koistinen
# SPDX-License-Identifier: Apache-2.0
"""Format Swift and Python code with swift-format and Ruff.

Usage:
    Scripts/format.py              # all project Swift files and Python scripts
    Scripts/format.py --staged     # format the staged versions only
    Scripts/format.py <files...>   # format specific working files

With --staged, only the Git index changes. The working tree may then
show an unstaged formatting difference. Review it with git diff.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import stat
import subprocess
import tempfile

# Regular file modes from git ls-files --stage, excluding links and gitlinks.
REGULAR_MODES = {b"100644", b"100755"}
SOURCE_SUFFIXES = {".swift", ".py"}


def git(*args: str, data: bytes = b"", index: Path | None = None) -> bytes:
    env = None if index is None else {**os.environ, "GIT_INDEX_FILE": str(index)}
    return subprocess.check_output(["git", "--no-replace-objects", *args], input=data, env=env)


def git_path(*args: str) -> Path:
    return Path(os.fsdecode(git("rev-parse", "--path-format=absolute", *args).removesuffix(b"\n")))


def format_source(path: Path, source: bytes, config: Path) -> bytes:
    if path.suffix == ".py":
        return subprocess.check_output(
            [
                "ruff",
                "format",
                "--no-cache",
                "--config",
                str(config / "pyproject.toml"),
                f"--stdin-filename={path}",
                "-",
            ],
            input=source,
        )

    # swift-format can attach the copyright comment to the interpreter line.
    # Preserve the line exactly and let the formatter see the whole Swift body.
    header = b""
    if source.startswith(b"#!"):
        first, newline, source = source.partition(b"\n")
        header = first + newline
        if not source:
            return header
    return header + subprocess.check_output(
        ["swift", "format", "format", "--configuration", str(config / ".swift-format"), "-"],
        input=source,
    )


def replace_if_unchanged(path: Path, before: bytes, after: bytes) -> None:
    if before == after or not path.is_file() or path.resolve() != path.absolute():
        return
    original = path.stat()
    if path.read_bytes() != before:
        return
    with tempfile.TemporaryDirectory(dir=path.parent) as scratch:
        replacement = Path(scratch) / "formatted"
        replacement.write_bytes(after)
        replacement.chmod(stat.S_IMODE(original.st_mode))
        if (
            path.is_file()
            and not path.is_symlink()
            and path.stat().st_ino == original.st_ino
            and path.read_bytes() == before
        ):
            os.replace(replacement, path)


@dataclass(frozen=True)
class Entry:
    mode: bytes
    oid: bytes
    name: bytes

    @property
    def path(self) -> Path:
        return Path(os.fsdecode(self.name))


def staged_sources(index: Path) -> list[Entry]:
    changes = git(
        "diff",
        "--cached",
        "--raw",
        "--no-abbrev",
        "--no-renames",
        "--diff-filter=AMT",
        "-z",
        index=index,
    )
    fields = iter(changes.removesuffix(b"\0").split(b"\0") if changes else ())
    result = []
    for metadata in fields:
        _, mode, _, oid, _ = metadata.split()
        entry = Entry(mode, oid, next(fields))
        if entry.mode in REGULAR_MODES and entry.path.suffix in SOURCE_SUFFIXES:
            result.append(entry)
    return result


def publish_index(index: Path, original: bytes, updated: Path) -> None:
    # Observe the same exclusion protocol as Git. Acquire the lock only for
    # compare-and-replace, never while running external formatters.
    lock = index.with_name(index.name + ".lock")
    try:
        stream = lock.open("xb")
    except FileExistsError as error:
        raise SystemExit("Git index is locked. Run the command again when free.") from error
    try:
        with stream:
            if index.read_bytes() != original:
                raise SystemExit("Git index changed during formatting. Run the command again.")
            stream.write(updated.read_bytes())
            os.fchmod(stream.fileno(), stat.S_IMODE(index.stat().st_mode))
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(lock, index)
    except BaseException:
        lock.unlink(missing_ok=True)
        raise


def format_staged(index: Path) -> None:
    if not index.exists():
        print("No staged sources.")
        return
    original = index.read_bytes()
    with tempfile.TemporaryDirectory() as scratch:
        config = Path(scratch)
        snapshot = config / "index"
        snapshot.write_bytes(original)
        entries = staged_sources(snapshot)
        for suffix, name in ((".swift", ".swift-format"), (".py", "pyproject.toml")):
            if any(entry.path.suffix == suffix for entry in entries):
                (config / name).write_bytes(git("cat-file", "blob", ":" + name, index=snapshot))

        updates = bytearray()
        formatted = 0
        for entry in entries:
            before = git("cat-file", "blob", entry.oid.decode("ascii"))
            after = format_source(entry.path, before, config)
            if before != after:
                oid = git("hash-object", "-w", "--stdin", data=after).strip()
                updates.extend(entry.mode + b" " + oid + b"\t" + entry.name + b"\0")
                formatted += 1

        if updates:
            # One NUL-delimited update preserves executable bits and literal names.
            git("update-index", "-z", "--index-info", data=bytes(updates), index=snapshot)
            publish_index(index, original, snapshot)
            print("Only the Git index was updated. Review working differences with git diff.")
        print(f"Formatted {formatted} of {len(entries)} staged source files.")


def project_files() -> list[Path]:
    names = git(
        "ls-files",
        "-z",
        "--cached",
        "--others",
        "--exclude-standard",
        "--",
        "*.swift",
        "Scripts/*.py",
    )
    return [Path(os.fsdecode(name)) for name in names.split(b"\0") if name]


def format_working(paths: list[Path]) -> None:
    swift: list[str] = []
    python: list[str] = []
    for path in paths:
        if not path.is_file() or path.resolve() != path.absolute():
            continue
        if path.suffix == ".py":
            python.append(os.fspath(path))
        elif path.suffix == ".swift":
            with path.open("rb") as stream:
                script = stream.readline().startswith(b"#!")
            if script:
                before = path.read_bytes()
                replace_if_unchanged(path, before, format_source(path, before, Path.cwd()))
            else:
                swift.append(os.fspath(path))
    if swift:
        subprocess.run(["swift", "format", "format", "--in-place", "--", *swift], check=True)
    if python:
        subprocess.run(["ruff", "format", "--no-cache", "--", *python], check=True)


def project_path(path: Path, root: Path) -> Path:
    # A parent of the checkout can be an alias (e.g. /tmp on macOS).
    # Resolve only the part above the project. Reject links inside it.
    for parent in reversed(path.parents):
        if parent.resolve() != root:
            continue
        candidate = root
        for part in path.relative_to(parent).parts:
            if part == "..":
                if candidate == root:
                    raise SystemExit("Path leaves the project")
                candidate = candidate.parent
            else:
                candidate /= part
                if candidate.is_symlink():
                    raise SystemExit(f"Cannot format through a project symlink: {path}")
        if candidate.is_file():
            return candidate
        break
    raise SystemExit(f"Expected a regular file in the project: {path}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--staged", action="store_true")
    parser.add_argument("files", nargs="*")
    args = parser.parse_args()
    if args.staged and args.files:
        parser.error("--staged cannot be combined with working files")
    root = git_path("--show-toplevel").resolve()
    index = git_path("--git-path", "index")
    explicit = [project_path(Path(name).absolute(), root) for name in args.files]
    os.chdir(root)
    if args.staged:
        format_staged(index)
    else:
        format_working(explicit or project_files())


if __name__ == "__main__":
    main()
