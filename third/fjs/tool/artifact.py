#!/usr/bin/env python3
"""Bind ignored FJS archives to source, targets and installed build tools."""
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'scripts'))
from native_cache import cache_lock, prune, publish

BINARIES = ROOT / 'third/fjs/darwin/fjs/Binaries'
ARCHIVE = BINARIES / 'fjs.xcframework.zip'
RECORD = BINARIES / 'reveric-build.json'
RUST = '1.101.0'
TARGETS = ['aarch64-apple-ios', 'aarch64-apple-ios-sim',
           'aarch64-apple-darwin', 'x86_64-apple-darwin']


def run(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def identity():
    paths = {name for name in run('git', 'ls-files', '--cached', '--others',
                                 '--exclude-standard', 'third/fjs').splitlines()
             if (ROOT / name).is_file()}
    paths.add('cargokit_options.yaml')
    inputs = {name: digest(ROOT / name) for name in sorted(paths)}
    # Flutter only hosts the CargoKit build tool; dart-sys ships its own Dart API
    # headers, so the SDK revision does not reach the native archive.
    tools = {'rust': run('rustc', '+' + RUST, '-Vv'),
             'host': platform.system(), 'architecture': platform.machine(), 'targets': TARGETS}
    if platform.system() == 'Darwin':
        tools.update(xcode=run('xcodebuild', '-version'),
                     iphoneos=run('xcrun', '--sdk', 'iphoneos', '--show-sdk-version'),
                     macosx=run('xcrun', '--sdk', 'macosx', '--show-sdk-version'))
    value = {'inputs': inputs, 'toolchain': tools}
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest(), value


ARTIFACTS = (ARCHIVE.name, ARCHIVE.name + '.checksum', RECORD.name)


def verify(key, directory=BINARIES):
    try:
        if directory.is_symlink() or any((directory / name).is_symlink() for name in ARTIFACTS):
            return False
        record = json.loads((directory / RECORD.name).read_text())
        checksum = (directory / ARTIFACTS[1]).read_text().strip()
        return (record['key'] == key
                and record['archive_sha256'] == digest(directory / ARCHIVE.name) == checksum)
    except (OSError, ValueError, KeyError, TypeError):
        return False


def same_host_entry(entry, tools):
    if {p.name for p in entry.iterdir()} != set(ARTIFACTS):
        return False
    try:
        record = json.loads((entry / RECORD.name).read_text())
        old = record['source']['toolchain']
        return (entry.name == 'fjs-' + record['key']
                and all(old[k] == tools[k] for k in ('host', 'architecture')))
    except (OSError, ValueError, KeyError, TypeError):
        return False


def prepare_archive(key, tools, cache):
    entry = cache / ('fjs-' + key)
    with cache_lock(cache):
        if not verify(key, BINARIES):
            if verify(key, entry):
                BINARIES.mkdir(parents=True, exist_ok=True)
                for name in ARTIFACTS:
                    target = BINARIES / name
                    if target.is_symlink() or BINARIES.is_symlink():
                        raise RuntimeError(f'Refusing to overwrite symlink: {target}')
                    shutil.copyfile(entry / name, target)
            else:
                subprocess.run(['sh', 'third/fjs/tool/build_fjs_xcframework.sh'],
                               cwd=ROOT, check=True)
                subprocess.run([sys.executable, __file__, 'record', entry.name],
                               cwd=ROOT, check=True)
        if not verify(key, BINARIES):
            raise RuntimeError('FJS archive verification failed')
        if not verify(key, entry):
            def copy_archive(staged):
                staged.mkdir()
                for name in ARTIFACTS:
                    shutil.copyfile(BINARIES / name, staged / name)
            publish(entry, copy_archive, lambda path: verify(key, path))
        prune(entry, 'fjs-', lambda path: same_host_entry(path, tools))


def binary_uuids(binary):
    return {tuple(line.split()[1:3]) for line in run('dwarfdump', '--uuid', str(binary)).splitlines()}


def macos_framework_binaries(root):
    return sorted(
        path for path in Path(root).glob('**/macos-*/fjs.framework/Versions/A/fjs')
        if path.is_file() and not path.is_symlink()
    )


def macos_framework_binary(root):
    matches = macos_framework_binaries(root)
    if len(matches) != 1:
        raise SystemExit(f'Expected one macOS FJS binary, found {matches}')
    return matches[0]


def macos_archive_member(archive):
    members = [
        name for name in archive.namelist()
        if '/macos-' in name and name.endswith('fjs.framework/Versions/A/fjs')
    ]
    if len(members) != 1:
        raise SystemExit(f'Expected one macOS FJS archive member, found {members}')
    return members[0]


def prepare_swiftpm(reference):
    """Invalidate only stale FJS generated outputs, never copy binaries into apps."""
    artifact = ROOT / 'build/macos/SourcePackages/artifacts/fjs'
    matches = macos_framework_binaries(artifact) if artifact.exists() else []
    cached = matches[0] if len(matches) == 1 else None
    products = ROOT / 'build/macos/Build/Products'
    if artifact.exists() and (cached is None or binary_uuids(cached) != reference):
        if artifact.is_symlink():
            raise SystemExit('Refusing to remove symlinked SwiftPM artifact')
        shutil.rmtree(artifact)
        for configuration in ('Debug', 'Profile', 'Release'):
            framework = products / configuration / 'fjs.framework'
            if framework.is_symlink():
                raise SystemExit('Refusing to remove symlinked generated FJS framework')
            if framework.exists():
                shutil.rmtree(framework)
        print('Invalidated stale generated SwiftPM FJS artifact and framework products')
    # Xcode Copy's directory signature can miss replaced contents whose zip
    # timestamps stay fixed. Missing declared outputs reliably rerun that task.
    for configuration in ('Debug', 'Profile', 'Release'):
        for embedded in (products / configuration).glob('*.app/Contents/Frameworks/fjs.framework/fjs'):
            if binary_uuids(embedded) != reference:
                framework = embedded.parent
                if framework.is_symlink():
                    raise SystemExit('Refusing to remove symlinked embedded FJS framework')
                shutil.rmtree(framework)
                print('Invalidated stale generated embedded FJS: ' + str(framework))


def archive_uuids():
    with tempfile.TemporaryDirectory(prefix='fjs-artifact-reference-') as temporary:
        with zipfile.ZipFile(ARCHIVE) as archive:
            member = macos_archive_member(archive)
            reference = archive.extract(member, temporary)
        result = binary_uuids(reference)
        if not result:
            raise SystemExit('FJS archive contains no macOS UUID')
        return result


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else 'key'
    key, value = identity()
    if command == 'key':
        print('fjs-' + key)
    elif command == 'build':
        cache = Path(os.environ.get('REVERIC_CODEMODE_CACHE') or
                     Path.home() / 'Library/Caches/reveric/codemode')
        prepare_archive(key, value['toolchain'], cache)
        prepare_swiftpm(archive_uuids())
    elif command == 'verify':
        if not verify(key):
            raise SystemExit('FJS archive missing or source/toolchain/checksum mismatch')
        print('Verified patched archive: ' + digest(ARCHIVE))
    elif command == 'prepare-swiftpm':
        if not verify(key):
            raise SystemExit('Verify/build archive before preparing SwiftPM')
        prepare_swiftpm(archive_uuids())
    elif command == 'record':
        if len(sys.argv) != 3 or sys.argv[2] != 'fjs-' + key:
            raise SystemExit('Source/toolchain changed during native build; rebuild before recording')
        checksum = ARCHIVE.with_suffix('.zip.checksum').read_text().strip()
        if digest(ARCHIVE) != checksum:
            raise SystemExit('FJS generation checksum mismatch')
        generation = ROOT / 'third/fjs/build/darwin-xcframework/generation/manifest.json'
        # CargoKit writes its own recipe/assets manifest alongside the generation.
        candidates = list(generation.parent.glob('*.json'))
        manifest = next((p for p in candidates if json.loads(p.read_text()).get('scope') == 'cargokit-local-precompiled-generation'), None)
        if manifest is None:
            raise SystemExit('CargoKit generation provenance missing')
        provenance = json.loads(manifest.read_text())
        if provenance['recipe']['rust_toolchain'] != RUST:
            raise SystemExit('CargoKit generation used a different Rust toolchain')
        asset = next(a for a in provenance['assets'] if a['name'] == ARCHIVE.name)
        if asset['sha256'] != checksum:
            raise SystemExit('Archive differs from local generation')
        RECORD.write_text(json.dumps({'key': key, 'archive_sha256': checksum,
                                      'source': value, 'generation': provenance}, indent=2) + '\n')
        print('Recorded patched archive: ' + checksum)
    elif command == 'verify-app':
        if not verify(key):
            raise SystemExit('Verify/build archive before checking app')
        app = Path(sys.argv[2])
        binary = app / 'Contents/Frameworks/fjs.framework/fjs'
        with tempfile.TemporaryDirectory(prefix='codemode-artifact-') as temporary:
            with zipfile.ZipFile(ARCHIVE) as archive:
                member = macos_archive_member(archive)
                reference = archive.extract(member, temporary)
            def uuids(path):
                return {tuple(line.split()[1:3]) for line in run('dwarfdump', '--uuid', str(path)).splitlines()}
            if not uuids(binary) or not uuids(binary).issubset(uuids(reference)):
                raise SystemExit('Packaged FJS UUIDs differ from patched source archive')
        print('Packaged FJS UUIDs match patched archive: ' + str(binary))
    else:
        raise SystemExit('usage: artifact.py key|verify|record|verify-app APP')


if __name__ == '__main__':
    main()
