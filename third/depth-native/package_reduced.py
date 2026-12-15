"""Package, sign and verify the macOS ONNX Runtime library."""
import argparse
from pathlib import Path
import shutil
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("work", type=Path)
    args = parser.parse_args()
    work = args.work.resolve()
    reduced = work / "ort-reduced-1.31.0"
    name = "libonnxruntime.1.31.0.dylib"
    built = reduced / "build/MinSizeRel" / name
    if not built.is_file():
        raise FileNotFoundError("The reduced runtime must finish building before packaging")
    built_archs = subprocess.check_output(["/usr/bin/lipo", "-archs", str(built)], text=True).split()
    if built_archs not in (["arm64"], ["x86_64"]):
        raise RuntimeError(f"Reduced runtime must be a single macOS architecture, found {built_archs}")
    dist = reduced / "dist"
    (dist / "lib").mkdir(parents=True, exist_ok=True)
    library = dist / "lib" / name
    shutil.copyfile(built, library)
    subprocess.run(["/usr/bin/strip", "-x", str(library)], check=True)
    subprocess.run(["/usr/bin/install_name_tool", "-id", "@rpath/" + name, str(library)], check=True)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(library)], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(library)], check=True)
    link = dist / "lib/libonnxruntime.dylib"
    if not link.exists():
        link.symlink_to(name)
    dependencies = subprocess.check_output(["/usr/bin/otool", "-L", str(library)], text=True)
    for line in dependencies.splitlines()[1:]:
        path = line.strip().split(" (")[0]
        if path != "@rpath/" + name and not path.startswith(("/usr/lib/", "/System/Library/")):
            raise RuntimeError(f"Unexpected non-system dependency: {path}")
    (reduced / "dependencies.txt").write_text(dependencies)
    architectures = subprocess.check_output(["/usr/bin/lipo", "-archs", str(library)], text=True).split()
    if architectures != built_archs:
        raise RuntimeError(f"Expected {built_archs} after packaging, found {architectures}")


if __name__ == "__main__":
    main()
