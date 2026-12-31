"""Stage the pinned Bob executable and its license for a desktop app build."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


VERSION = "1.4"
# https://github.com/Bndrwe/bob/releases/download/v1.4/SHA256SUMS
CHECKSUMS = {
    "macos-arm64": "5b0856df44a9b0b3c1d0c03f1945a4eb114a3623a3dbff65cfbad150027b240d",
    "macos-x86_64": "53772c83c162aae5d5977fa398278ce26d11c84716a29828ba7f18d64e1c0a4c",
    "windows-x86_64.exe": "086e0b3cc08ebcf2597b311156ff30740c5593369c40c788a454b9f40fee518a",
    "linux-x86_64": "2a3dd9dfe9662a1d1102e6c570ca616c8ec1fc40fb0a387c3bdc3e0955964b2f",
}
ROOT = Path(__file__).resolve().parents[2]


def stage(target, destination):
    expected = CHECKSUMS[target]
    name = f"bob-{target}"
    cache = ROOT / "build" / "bob" / VERSION / name
    cache.parent.mkdir(parents=True, exist_ok=True)
    if not cache.is_file() or hashlib.sha256(cache.read_bytes()).hexdigest() != expected:
        with tempfile.TemporaryDirectory(dir=cache.parent) as temp:
            src = Path(temp) / name
            subprocess.run([
                "curl", "--fail", "--location", "--retry", "3", "--max-time", "120",
                "--output", str(src),
                f"https://github.com/Bndrwe/bob/releases/download/v{VERSION}/{name}",
            ], check=True)
            if hashlib.sha256(src.read_bytes()).hexdigest() != expected:
                raise RuntimeError(f"Bob {VERSION}: invalid checksum for {name}")
            src.replace(cache)
    destination.mkdir(parents=True, exist_ok=True)
    binary = destination / ("bob.exe" if target.endswith(".exe") else "bob")
    shutil.copyfile(cache, binary)
    shutil.copyfile(Path(__file__).with_name("bob.LICENSE"), destination / "LICENSE")
    binary.chmod(0o755)
    if target.startswith("macos-"):
        identity = os.environ.get("EXPANDED_CODE_SIGN_IDENTITY") or "-"
        options = ["--options", "runtime", "--timestamp"] if identity != "-" else []
        subprocess.run(["codesign", "--force", "--sign", identity, *options, binary], check=True)
        subprocess.run(["codesign", "--verify", "--strict", binary], check=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["--macos"]:
        build = Path(os.environ["TARGET_BUILD_DIR"])
        arch = subprocess.check_output(
            ["lipo", "-archs", build / os.environ["EXECUTABLE_PATH"]], text=True
        ).strip()
        stage(f"macos-{arch}", build / os.environ["UNLOCALIZED_RESOURCES_FOLDER_PATH"] / "bob")
    else:
        stage(sys.argv[1], Path(sys.argv[2]))
