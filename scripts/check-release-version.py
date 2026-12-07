#!/usr/bin/env python3
"""Validate the two version sources and, optionally, a release tag."""
import argparse
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SEMVER = r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"


def read_version(root=ROOT, tag=None):
    source = (root / "Sources/SampleStride/AppVersion.swift").read_text()
    def value(name):
        match = re.search(r'static let ' + name + r' = "([^"\n]+)"', source)
        if not match:
            raise ValueError(f"Missing {name} in AppVersion.swift")
        return match.group(1)
    version, build = value("marketingVersion"), value("buildNumber")
    if not re.fullmatch(SEMVER, version) or not re.fullmatch(r"[1-9][0-9]*", build):
        raise ValueError("Version must be x.y.z and build number must be a positive integer")
    with (root / "Sources/SampleStride/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if info.get("CFBundleShortVersionString") != version or info.get("CFBundleVersion") != build:
        raise ValueError("AppVersion.swift and Info.plist versions differ")
    if tag is not None and tag != "v" + version:
        raise ValueError(f"Release tag {tag!r} does not match v{version}")
    return version, build


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", help="Require an exact v<version> tag match")
    args = parser.parse_args()
    try:
        version, _ = read_version(tag=args.tag)
    except (ValueError, OSError, plistlib.InvalidFileException) as error:
        parser.exit(1, f"error: {error}\n")
    print(version)


if __name__ == "__main__":
    main()
