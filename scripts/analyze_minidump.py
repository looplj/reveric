"""Read one Windows dump or automatic diagnostic ZIP on stdin and summarize the stack."""

import argparse
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path.home() / "Library/Application Support/RevericDiagnostics"
BIN = ROOT / "tools/bin"
MAX_DUMP = 50 * 1024 * 1024


def read_dump(stream):
    data = stream.read(MAX_DUMP + 1)
    if len(data) > MAX_DUMP:
        raise ValueError("upload too large")
    if data.startswith(b"PK"):
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            entry, = archive.infolist()
            if (entry.filename != "minidump.dmp" or not 32 <= entry.file_size <= MAX_DUMP
                    or entry.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)):
                raise ValueError("unexpected minidump archive")
            with archive.open(entry) as source:
                data = source.read(MAX_DUMP + 1)
            if len(data) != entry.file_size:
                raise ValueError("incomplete minidump")
    if len(data) < 32 or not data.startswith(b"MDMP"):
        raise ValueError("invalid dump")
    return data


def symbols(archive, folder):
    # Only CI-produced symbol archives are accepted, never user attachments.
    with zipfile.ZipFile(archive) as bundle:
        files = bundle.infolist()
        if len(files) > 256 or sum(f.file_size for f in files) > 1024**3:
            raise ValueError("symbol archive limit")
        for entry in files:
            if not re.fullmatch(r"[A-Za-z0-9_.-]+\.(pdb|exe|dll)", entry.filename):
                raise ValueError("invalid symbol filename")
            with bundle.open(entry) as src, (folder / entry.filename).open("xb") as out:
                shutil.copyfileobj(src, out)
    for pdb in folder.glob("*.pdb"):
        # Include the PE image when available for x64 unwind information.
        source = next((p for ext in (".exe", ".dll")
                       if (p := pdb.with_suffix(ext)).is_file()), pdb)
        result = subprocess.run(
            [BIN / "dump_syms", "-o", pdb.with_suffix(".sym"), source],
            cwd=folder, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            timeout=45, check=False,
        )
        if result.returncode == 0 and pdb.with_suffix(".sym").is_file():
            yield pdb.with_suffix(".sym")


def summarize(report):
    thread = report.get("crashing_thread") or {}
    frames = []
    for frame in thread.get("frames", [])[:16]:
        name = (frame.get("module") or "").replace("\\", "/").split("/")[-1]
        offset = frame.get("module_offset") or ""
        fn = frame.get("function") or ""
        frames.append({
            "module": name if re.fullmatch(r"[\w.-]{1,100}\.(?:dll|exe)", name, re.I) else None,
            "rva": offset if re.fullmatch(r"0x[0-9a-fA-F]{1,16}", offset) else None,
            "function": re.sub(r"[^a-zA-Z0-9_:<>~.]", "_", fn[:140]) or None,
        })
    reason = (report.get("crash_info") or {}).get("type") or ""
    return {
        "exception": reason if re.fullmatch(r"[A-Z0-9_]{1,90}", reason) else None,
        "frames": frames,
        "symbolized": sum(bool(frame["function"]) for frame in frames),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--symbols", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    data = read_dump(sys.stdin.buffer)
    with tempfile.TemporaryDirectory(dir=ROOT) as directory:
        folder = Path(directory)
        dump = folder / "crash.dmp"
        dump.write_bytes(data)
        cmd = [BIN / "minidump-stackwalk", "--json", dump]
        if args.symbols:
            cmd.extend(symbols(args.symbols, folder))
        with (folder / "stack.json").open("w+b") as output:
            subprocess.run(cmd, cwd=folder, stdout=output, stderr=subprocess.DEVNULL,
                           timeout=60, check=True)
            if output.tell() > 32 * 1024 * 1024:
                raise ValueError("stack output too large")
            output.seek(0)
            result = summarize(json.load(output))
        print(json.dumps(result, ensure_ascii=True))
        return 0 if result["frames"] else 2


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        sys.exit("Failed to process minidump (" + type(error).__name__ + ")")
