#!/usr/bin/env python3
"""Thin embedded frameworks to the app executable's architecture and verify the package."""

from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile


def lipo_archs(binary: Path):
    return subprocess.check_output(["lipo", "-archs", str(binary)], text=True).split()


def verify(app: Path, prepare=False):
    if not (app / "Contents/MacOS").is_dir():
        raise SystemExit(f"Not a macOS app bundle: {app}")
    # Mach-O and universal headers, in both byte orders.
    magic = {bytes.fromhex(value) for value in (
        "feedface", "cefaedfe", "feedfacf", "cffaedfe",
        "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
    )}
    executables = [
        binary for binary in sorted((app / "Contents/MacOS").iterdir())
        if binary.is_file() and not binary.is_symlink() and _is_macho(binary, magic)
    ]
    if len(executables) != 1:
        raise SystemExit(f"Expected one app executable, found {executables}: {app}")
    expected_archs = lipo_archs(executables[0])
    if len(expected_archs) != 1:
        raise SystemExit(
            f"App executable must contain one architecture, found {expected_archs}: {executables[0]}"
        )
    expected = expected_archs[0]
    count = 0
    frameworks = app / "Contents/Frameworks"
    changed_frameworks = set()
    identity = os.environ.get("EXPANDED_CODE_SIGN_IDENTITY") or "-"

    def sign(path):
        subprocess.run([
            "codesign", "--force", "--sign", identity,
            "--preserve-metadata=identifier,entitlements,flags,runtime", str(path),
        ], check=True)

    for binary in app.rglob("*"):
        if binary.is_symlink() or not binary.is_file():
            continue
        if not _is_macho(binary, magic):
            continue
        architectures = lipo_archs(binary)
        if prepare and architectures != [expected] and binary.is_relative_to(frameworks):
            if expected not in architectures:
                raise SystemExit(f"Framework has no {expected} slice: {binary}")
            with tempfile.TemporaryDirectory(prefix=f".{expected}-", dir=binary.parent) as temp:
                thin = Path(temp) / binary.name
                subprocess.run([
                    "lipo", str(binary), "-thin", expected, "-output", str(thin),
                ], check=True)
                shutil.copystat(binary, thin)
                thin.replace(binary)
            sign(binary)
            changed_frameworks.update(
                parent for parent in binary.parents
                if parent.suffix == ".framework" and parent.is_relative_to(frameworks)
            )
            architectures = lipo_archs(binary)
        if architectures != [expected]:
            raise SystemExit(f"Expected {expected}, found {architectures}: {binary}")
        count += 1
    if not count:
        raise SystemExit(f"No native binaries found: {app}")
    # Seal enclosing frameworks after their nested libraries have been signed.
    # Xcode signs the enclosing app after its embed build phase completes.
    for framework in sorted(changed_frameworks, key=lambda p: len(p.parts), reverse=True):
        sign(framework)
    print(f"Verified {count} {expected} native binaries: {app}")


def _is_macho(binary: Path, magic):
    with binary.open("rb") as source:
        return source.read(4) in magic


if __name__ == "__main__":
    args = sys.argv[1:]
    prepare = bool(args and args[0] == "--prepare")
    if prepare:
        args = args[1:]
    if len(args) != 1:
        raise SystemExit("usage: architectures.py [--prepare] APP")
    verify(Path(args[0]), prepare=prepare)
