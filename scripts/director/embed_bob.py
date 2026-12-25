"""Stage the pinned Bob executable and its license for a desktop app build."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


VERSION = "1.3"
# https://github.com/Bndrwe/bob/releases/download/v1.3/SHA256SUMS
CHECKSUMS = {
    "macos-arm64": "52b59345aee9e5d2d2f7673235b1bc46070f7dff0623fdf0625c48049a894122",
    "macos-x86_64": "27ca99a18ba76708a87effc656841ba2d269da0d676b663c33565957ee2142e7",
    "windows-x86_64.exe": "39ae64aa19bb745cef1671aaa6828683031d19d1bb134e64b7780f730abee8a2",
    "linux-x86_64": "fa9dfb012445d6ab010b5dea0eb769cd670c84f156440b87eafbb2426641693a",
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
