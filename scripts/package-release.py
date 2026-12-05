#!/usr/bin/env python3
"""Builds the release asset CPixelDiff.xcframework.zip deterministically and prints its checksum.

Usage:
  scripts/package-release.py [--output DIR] [--no-build] [--update-manifest | --verify]

  (default)          build core/zig-out/CPixelDiff.xcframework, zip it, print the checksum
  --update-manifest  also write the checksum into Package.swift and refresh the source stamp
  --verify           fail unless the checksum equals coreChecksum in Package.swift
  --no-build         reuse an existing core/zig-out/CPixelDiff.xcframework
  --output DIR       where to write the zip (default: build/release)

The zip is byte-for-byte reproducible: sorted entries, fixed timestamps and permissions, no
compression (the library is small and this avoids zlib differences between machines).
Standard library only.
"""
import argparse
import hashlib
import re
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
XCFRAMEWORK = ROOT / "core" / "zig-out" / "CPixelDiff.xcframework"
ASSET_NAME = "CPixelDiff.xcframework.zip"
PACKAGE_SWIFT = ROOT / "Package.swift"
CHECKSUM_PATTERN = re.compile(r'(let coreChecksum = ")([0-9a-f]{64})(")')
ZIP_EPOCH = (1980, 1, 1, 0, 0, 0)
UNIX_DIRECTORY = 0o40755
UNIX_FILE = 0o100644
ATTRIBUTE_SHIFT = 16


def write_zip(source: Path, destination: Path) -> None:
    entries = sorted(source.rglob("*"), key=lambda p: p.relative_to(source.parent).as_posix())
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.unlink(missing_ok=True)
    with zipfile.ZipFile(destination, "w", compression=zipfile.ZIP_STORED) as archive:
        for path in [source, *entries]:
            name = path.relative_to(source.parent).as_posix()
            if path.is_dir():
                info = zipfile.ZipInfo(name + "/", ZIP_EPOCH)
                info.external_attr = UNIX_DIRECTORY << ATTRIBUTE_SHIFT
                archive.writestr(info, b"")
            else:
                info = zipfile.ZipInfo(name, ZIP_EPOCH)
                info.external_attr = UNIX_FILE << ATTRIBUTE_SHIFT
                info.compress_type = zipfile.ZIP_STORED
                archive.writestr(info, path.read_bytes())


def swift_checksum(archive: Path) -> str:
    result = subprocess.run(
        ["swift", "package", "compute-checksum", str(archive)],
        check=True, capture_output=True, text=True, cwd=ROOT,
    )
    return result.stdout.strip().splitlines()[-1]


def manifest_checksum() -> str:
    match = CHECKSUM_PATTERN.search(PACKAGE_SWIFT.read_text())
    if not match:
        sys.exit("Package.swift: coreChecksum not found")
    return match.group(2)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--output", type=Path, default=ROOT / "build" / "release")
    parser.add_argument("--no-build", action="store_true")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--update-manifest", action="store_true")
    group.add_argument("--verify", action="store_true")
    args = parser.parse_args()

    if not args.no_build:
        subprocess.run([str(ROOT / "scripts" / "build-xcframework.sh")], check=True)
    if not XCFRAMEWORK.is_dir():
        sys.exit(f"{XCFRAMEWORK} not found; run without --no-build")

    archive = args.output / ASSET_NAME
    write_zip(XCFRAMEWORK, archive)
    checksum = swift_checksum(archive)
    own = hashlib.sha256(archive.read_bytes()).hexdigest()
    if checksum != own:
        sys.exit(f"checksum mismatch: swift {checksum} vs sha256 {own}")
    print(f"asset:    {archive}")
    print(f"checksum: {checksum}")

    if args.update_manifest:
        text = PACKAGE_SWIFT.read_text()
        PACKAGE_SWIFT.write_text(CHECKSUM_PATTERN.sub(rf"\g<1>{checksum}\g<3>", text, count=1))
        subprocess.run([str(ROOT / "scripts" / "check-release-stamp.sh"), "--write"], check=True)
        print("updated Package.swift and release/CPixelDiff.sources.sha256")
    elif args.verify:
        expected = manifest_checksum()
        if expected != checksum:
            sys.exit(f"Package.swift coreChecksum {expected} does not match the built asset {checksum}")
        print("Package.swift checksum matches the built asset")


if __name__ == "__main__":
    main()
