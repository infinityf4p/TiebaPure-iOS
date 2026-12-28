#!/usr/bin/env python3
"""Reject UI-test switches and fixtures in a built iOS release bundle."""

import argparse
from pathlib import Path

TEST_MARKERS = (b"UITEST_", b"TIEBAPURE_FIXTURE_", b"full-screen-image-render-probe-result-")
TEST_MOVIES = {"reader-wide.mp4", "reader-tall.mp4"}


def verify_bundle(app):
    for name in ("TiebaPure", "PlugIns/TiebaPureOpenIn.appex/TiebaPureOpenIn"):
        executable = (app / name).read_bytes()
        if not executable:
            raise ValueError(f"Empty executable: {name}")
        for marker in TEST_MARKERS:
            if marker in executable:
                raise ValueError(f"{name} contains a test-only marker: {marker.decode()}")

    for path in app.rglob("*"):
        if path.name in TEST_MOVIES or path.suffix == ".xctest":
            raise ValueError(f"Test resource in release bundle: {path.relative_to(app)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    try:
        verify_bundle(parser.parse_args().app)
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from error


if __name__ == "__main__":
    main()
