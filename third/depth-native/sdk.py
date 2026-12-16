"""Keep the reduced ONNX SDK across Flutter cleans and share it between worktrees."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile

RECIPE = Path(__file__).resolve().parent
ROOT = RECIPE.parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_cache import cache_lock, prune, publish

RECEIPT = "reveric-sdk.json"
MAC_FILES = ("prepare-product-macos.sh", "build-reduced-macos.sh", "package_reduced.py")
WINDOWS_FILES = ("prepare-product-windows.ps1",)


def cache_key(recipe, target, tools):
    files = MAC_FILES if target.startswith("macos-") else WINDOWS_FILES
    digest = hashlib.sha256(f"depth-sdk-v1:{target}:{tools}".encode())
    for name in (*files, "required_operators.config"):
        digest.update(name.encode() + b"\0" + (recipe / name).read_bytes())
    return digest.hexdigest()


def fingerprint(sdk, target):
    required = ["include/onnxruntime_c_api.h", "include/onnxruntime_cxx_api.h",
                "LICENSE", "ThirdPartyNotices.txt"]
    if target.startswith("macos-"):
        required += ["lib/libonnxruntime.dylib", "lib/libonnxruntime.1.31.0.dylib"]
    else:
        required += ["lib/onnxruntime.lib", "lib/onnxruntime.dll"]
    for name in required:
        if not (sdk / name).is_file() or not (sdk / name).stat().st_size:
            raise RuntimeError(f"Missing Depth SDK file: {sdk / name}")
    files = {}
    for path in sdk.rglob("*"):
        name = path.relative_to(sdk).as_posix()
        if path.is_symlink():
            if name != "lib/libonnxruntime.dylib" or os.readlink(path) != "libonnxruntime.1.31.0.dylib":
                raise RuntimeError(f"Unexpected Depth SDK symlink: {path}")
            files[name] = os.readlink(path)
        elif path.is_file() and name != RECEIPT:
            files[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    return files


def receipt(sdk):
    try:
        record = json.loads((sdk / RECEIPT).read_text())
        return record if isinstance(record, dict) else {}
    except (OSError, ValueError):
        return {}


def valid(sdk, key, target):
    if sdk.is_symlink() or not sdk.is_dir():
        return False
    record = receipt(sdk)
    if record.get("key") != key or record.get("target") != target:
        return False
    try:
        return record.get("files") == fingerprint(sdk, target)
    except (OSError, RuntimeError):
        return False


def record_sdk(sdk, key, target):
    files = fingerprint(sdk, target)
    if target.startswith("macos-"):
        library = sdk / "lib/libonnxruntime.dylib"
        archs = subprocess.check_output(["lipo", "-archs", library], text=True).split()
        if archs != [target.split("-")[1]]:
            raise RuntimeError(f"Expected {target} Depth SDK, got {archs}")
        subprocess.run(["codesign", "--verify", "--strict", library], check=True)
    (sdk / RECEIPT).write_text(json.dumps({"key": key, "target": target, "files": files},
                                          sort_keys=True, indent=2) + "\n")


def prepare(project, cache, work, target, key, build):
    # The working directory is also the existing CI cache and CMake input.
    # Never link it to a shared entry: another worktree may retire that entry.
    prefix = target + "-"
    entry = cache / (prefix + key)

    def matches(path):
        return valid(path, key, target)

    def owned(path):
        record = receipt(path)
        if record.get("target") != target or record.get("key") != path.name[len(prefix):]:
            return False
        # A cache override may point to a shared directory. Leave untracked files alone.
        files = record.get("files")
        return isinstance(files, dict) and all(
            item.relative_to(path).as_posix() in files or item == path / RECEIPT
            for item in path.rglob("*") if item.is_file() or item.is_symlink()
        )

    with cache_lock(cache):
        copies = (project, entry, work)
        source = next((path for path in copies if matches(path)), None)
        if source is None:
            print(f"Building reduced ONNX Runtime for {target}", flush=True)
            # Do not sign off stale files left by a previous install.
            work.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(dir=work.parent) as temp:
                backup = Path(temp) / "previous"
                if work.is_symlink():
                    raise RuntimeError(f"Refusing to replace symlink: {work}")
                if work.exists():
                    work.rename(backup)
                try:
                    build()
                    record_sdk(work, key, target)
                except BaseException:
                    if work.exists():
                        work.rename(Path(temp) / "failed")
                    if backup.exists():
                        backup.rename(work)
                    raise
            source = work
        else:
            print(f"Using verified Depth SDK: {source}", flush=True)
        for path in copies:
            if path != source and not matches(path):
                publish(path, lambda dst: shutil.copytree(source, dst, symlinks=True), matches)
        prune(entry, prefix, owned)


def macos_build_env(reduced):
    # Xcode puts its own Python 3.9 first. ONNX's build tools use match/case.
    def usable(python, *, installed=False):
        check = "import sys\nif sys.version_info < (3, 10): sys.exit(1)"
        if installed:
            check += "\nimport flatbuffers, packaging, setuptools"
        try:
            return subprocess.run([python, "-I", "-c", check], capture_output=True).returncode == 0
        except OSError:
            return False

    override = os.environ.get("DEPTH_BUILD_PYTHON")
    if override:
        if not usable(override, installed=True):
            raise RuntimeError("DEPTH_BUILD_PYTHON requires Python 3.10+ with flatbuffers, "
                               f"packaging and setuptools: {override}")
        return None

    venv = reduced / "venv"
    if usable(venv / "bin/python", installed=True):
        return None
    for directory in os.get_exec_path():
        if directory and usable(Path(directory) / "python3"):
            # The recipe installs pinned dependencies only when it creates the venv.
            if venv.is_symlink():
                raise RuntimeError(f"Refusing to replace symlink: {venv}")
            if venv.exists():
                shutil.rmtree(venv)
            return {**os.environ, "PATH": directory + os.pathsep + os.environ.get("PATH", os.defpath)}
    raise RuntimeError("Building ONNX Runtime requires Python 3.10+ on PATH or via DEPTH_BUILD_PYTHON")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--key", action="store_true", help="Print the CI cache key without building")
    args = parser.parse_args(argv)
    work = ROOT / "build/depth-native"
    if sys.platform == "darwin":
        target = "macos-" + platform.machine()
        work /= "ort-reduced-1.31.0/dist"
        base = Path.home() / "Library/Caches"
        command = ["bash", RECIPE / "prepare-product-macos.sh", "--build-local"]
        tools = subprocess.check_output(["xcodebuild", "-version"], text=True)
    elif sys.platform == "win32":
        target = "windows-x64"
        work /= "ort-sdk-windows-x64"
        base = Path(os.environ["LOCALAPPDATA"])
        # Switching from the CI runner's pwsh to Windows PowerShell can hide Get-FileHash.
        shell = shutil.which("pwsh.exe") or "powershell.exe"
        command = [shell, "-NoProfile", "-ExecutionPolicy", "Bypass",
                   "-File", RECIPE / "prepare-product-windows.ps1", "-BuildSdkOnly"]
        tools = subprocess.check_output(["cmake", "--version"], text=True)
    else:
        raise SystemExit("Depth SDK preparation requires macOS or Windows")
    key = cache_key(RECIPE, target, tools)
    if args.key:
        print(f"depth-{target}-{key}")
        return
    cache = Path(os.environ.get("REVERIC_DEPTH_CACHE") or base / "reveric/depth")

    def build():
        env = macos_build_env(work.parent) if sys.platform == "darwin" else None
        subprocess.run(command, check=True, env=env)
        if cache_key(RECIPE, target, tools) != key:
            raise RuntimeError("Depth SDK recipe changed during build")

    prepare(RECIPE / "Binaries" / target, cache, work, target, key, build)


if __name__ == "__main__":
    main()
