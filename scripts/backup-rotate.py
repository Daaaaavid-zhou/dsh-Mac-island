#!/usr/bin/env python3
"""Move new release artifacts into backups/ and keep only the newest N versions."""

from __future__ import annotations

import argparse
import re
import shutil
import sys
from pathlib import Path


def version_key(path: Path, pattern: re.Pattern[str]) -> tuple[int, ...]:
    match = pattern.match(path.name)
    if not match:
        raise ValueError(f"unexpected backup name: {path.name}")
    return tuple(int(part) for part in match.group(1).split("."))


def rotate(destination: Path, pattern: re.Pattern[str], keep: int) -> None:
    files = [path for path in destination.iterdir() if path.is_file() and pattern.match(path.name)]
    files.sort(key=lambda path: version_key(path, pattern), reverse=True)
    kept, removed = files[:keep], files[keep:]
    for path in removed:
        path.unlink()
        print(f"removed {path.name}")
    print(f"kept {len(kept)} version(s) in {destination}:")
    for path in kept:
        print(f"  {path.name}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kind", choices=("dmg", "npm"), required=True)
    parser.add_argument("--keep", type=int, default=5)
    args = parser.parse_args()
    if args.keep < 1:
        parser.error("--keep must be at least 1")

    repo = Path(__file__).resolve().parent.parent
    if args.kind == "dmg":
        source = repo / "app" / "build"
        destination = repo / "backups" / "dmg"
        filename_pattern = r"^DynamicIsland-(\d+(?:\.\d+)*)\.dmg$"
    else:
        source = repo
        destination = repo / "backups" / "npm"
        filename_pattern = r"^dsh-mac-island-(\d+(?:\.\d+)*)\.tgz$"

    destination.mkdir(parents=True, exist_ok=True)
    pattern = re.compile(filename_pattern)
    if source.exists():
        for path in sorted(source.iterdir()):
            if path.is_file() and pattern.match(path.name):
                shutil.move(str(path), str(destination / path.name))
    rotate(destination, pattern, args.keep)
    return 0


if __name__ == "__main__":
    sys.exit(main())
