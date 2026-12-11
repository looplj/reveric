#!/usr/bin/env python3
"""Thin embedded frameworks to the app executable's architecture and verify the package."""

from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile


def lipo_archs(binary: Path):
    return subprocess.check_output(["lipo", "-archs", str(binary)], text=True).split()


def verify(app: Path, prepare=False):
    executable_dir = app / "Contents/MacOS"
    if not executable_dir.is_dir():
        raise SystemExit(f"Not a macOS app bundle: {app}")
    # Mach-O and universal headers, in both byte orders.
    magic = {bytes.fromhex(value) for value in (
        "feedface", "cefaedfe", "feedfacf", "cffaedfe",
        "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
    )}
    info_plist = app / "Contents/Info.plist"
    with info_plist.open("rb") as source:
        executable_name = plistlib.load(source).get("CFBundleExecutable")
    if (
        not isinstance(executable_name, str)
        or not executable_name
        or Path(executable_name).name != executable_name
    ):
        raise SystemExit(f"Invalid CFBundleExecutable in {info_plist}: {executable_name!r}")
    executable = executable_dir / executable_name
    if not executable.is_file() or executable.is_symlink() or not _is_macho(executable, magic):
        raise SystemExit(f"App executable is missing or is not a Mach-O file: {executable}")
    expected_archs = lipo_archs(executable)
    if len(expected_archs) != 1:
        raise SystemExit(
            f"App executable must contain one architecture, found {expected_archs}: {executable}"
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
