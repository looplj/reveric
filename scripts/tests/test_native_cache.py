"""Exercise native cache lifetimes without building ONNX Runtime or Rust."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "third/depth-native"))
sys.path.insert(0, str(ROOT / "third/fjs/tool"))
import artifact
import sdk


class NativeCacheTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.cache = self.root / "machine"
        self.first = "1" * 64
        self.second = "2" * 64


class DepthCacheTest(NativeCacheTest):
    target = "windows-x64"

    def setUp(self):
        super().setUp()
        self.builds = []

    def prepare(self, name, key, *, fail=False):
        checkout = self.root / name
        project = checkout / "third/depth-native/Binaries" / self.target
        work = checkout / "build/depth-native/sdk"

        def build():
            self.builds.append(key)
            for filename in ("include/onnxruntime_c_api.h", "include/onnxruntime_cxx_api.h",
                             "lib/onnxruntime.lib", "lib/onnxruntime.dll",
                             "LICENSE", "ThirdPartyNotices.txt"):
                path = work / filename
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(key)
            if fail:
                raise RuntimeError("build interrupted")

        sdk.prepare(project, self.cache, work, self.target, key, build)
        self.assertTrue(sdk.valid(project, key, self.target))
        self.assertTrue(sdk.valid(work, key, self.target))
        return self.cache / (self.target + "-" + key)

    def test_clean_worktrees_and_backfill(self):
        with ThreadPoolExecutor(max_workers=2) as pool:
            a, b = pool.map(lambda name: self.prepare(name, self.first), ("a", "b"))
        self.assertEqual(a, b)
        shutil.rmtree(self.root / "a/build")
        shutil.rmtree(self.cache)
        self.prepare("a", self.first)
        self.assertTrue(sdk.valid(a, self.first, self.target))
        self.assertEqual(self.builds, [self.first])

    def test_ci_restore_backfills_project_before_flutter_clean(self):
        self.prepare("release", self.first)
        # Actions restores only the SDK under build/, on a fresh runner.
        self.cache = self.root / "runner-cache"
        shutil.copytree(self.root / "release/build", self.root / "runner/build")
        entry = self.prepare("runner", self.first)
        self.assertTrue(sdk.valid(entry, self.first, self.target))
        shutil.rmtree(self.root / "runner/build")
        shutil.rmtree(self.cache)
        self.prepare("runner", self.first)
        self.assertEqual(self.builds, [self.first])

    def test_failed_update_keeps_last_sdk_and_success_retires_only_matching_target(self):
        old = self.prepare("a", self.first)
        other = self.cache / ("macos-arm64-" + self.first)
        shutil.copytree(old, other)
        unknown = self.cache / (self.target + "-" + "3" * 64)
        unknown.mkdir()
        link = self.cache / (self.target + "-" + "4" * 64)
        link.symlink_to(old, target_is_directory=True)
        with self.assertRaisesRegex(RuntimeError, "interrupted"):
            self.prepare("a", self.second, fail=True)
        self.assertTrue(sdk.valid(old, self.first, self.target))
        self.assertTrue(sdk.valid(self.root / "a/build/depth-native/sdk", self.first, self.target))
        current = self.prepare("b", self.second)
        self.assertTrue(current.exists())
        self.assertFalse(old.exists())
        self.assertTrue(other.exists() and unknown.exists() and link.is_symlink())
        self.assertTrue(sdk.valid(self.root / "a/third/depth-native/Binaries" / self.target,
                                  self.first, self.target))

    def test_prune_does_not_remove_unmanaged_files(self):
        entry = self.prepare("a", self.first)
        keep = entry / "notes.txt"
        keep.write_text("unmanaged")
        self.prepare("a", self.second)
        self.assertEqual(keep.read_text(), "unmanaged")

    def test_corruption_repaired_from_other_copy_or_rebuilt(self):
        entry = self.prepare("a", self.first)
        (entry / "lib/onnxruntime.dll").write_text("bad")
        self.prepare("a", self.first)
        self.assertTrue(sdk.valid(entry, self.first, self.target))
        self.assertEqual(len(self.builds), 1)
        (entry / sdk.RECEIPT).write_text("invalid json")
        self.prepare("b", self.first)
        self.assertEqual(len(self.builds), 2)

    def test_key_covers_recipe_toolchain_and_architecture(self):
        recipe = self.root / "recipe"
        recipe.mkdir()
        for name in (*sdk.MAC_FILES, *sdk.WINDOWS_FILES, "required_operators.config"):
            (recipe / name).write_text(name)
        first = sdk.cache_key(recipe, "macos-arm64", "toolchain")
        self.assertNotEqual(first, sdk.cache_key(recipe, "macos-x86_64", "toolchain"))
        self.assertNotEqual(first, sdk.cache_key(recipe, "macos-arm64", "new tools"))
        (recipe / "required_operators.config").write_text("updated")
        self.assertNotEqual(first, sdk.cache_key(recipe, "macos-arm64", "toolchain"))

    def test_ci_key_tracks_the_sdk_selected_by_each_build(self):
        for system, arch, target, tool in (
            ("win32", "AMD64", "windows-x64", ["cmake", "--version"]),
            ("darwin", "arm64", "macos-arm64", ["xcodebuild", "-version"]),
            ("darwin", "x86_64", "macos-x86_64", ["xcodebuild", "-version"]),
        ):
            with self.subTest(target=target), patch.object(sdk, "sys", platform=system), \
                    patch.object(sdk.platform, "machine", return_value=arch), \
                    patch.dict(os.environ, LOCALAPPDATA=str(self.root)), \
                    patch.object(subprocess, "check_output") as version, \
                    patch.object(sdk, "prepare") as prepare:
                keys = []
                for output in ("version 1\n", "version 2\n", "version 2\n"):
                    version.return_value = output
                    prepare.reset_mock()
                    stdout = io.StringIO()
                    with redirect_stdout(stdout):
                        sdk.main(["--key"])
                    prepare.assert_not_called()
                    version.assert_called_with(tool, text=True)
                    sdk.main([])
                    _, _, _, platform_target, digest, _ = prepare.call_args.args
                    self.assertEqual(platform_target, target)
                    self.assertEqual(stdout.getvalue(), f"depth-{target}-{digest}\n")
                    keys.append(stdout.getvalue())
                self.assertNotEqual(keys[0], keys[1])
                self.assertEqual(keys[1], keys[2])

    @unittest.skipUnless(sys.platform == "darwin" and sys.version_info >= (3, 10),
                         "Needs a macOS build Python")
    def test_macos_cold_build_skips_xcode_python_and_recreates_incomplete_venv(self):
        xcode = self.root / "xcode"
        xcode.mkdir()
        old = xcode / "python3"
        old.write_text("#!/bin/sh\nexit 1\n")
        old.chmod(0o755)
        (self.root / "python3").symlink_to(sys.executable)
        venv = self.root / "venv"
        with patch.dict(os.environ, PATH=f"{xcode}:{self.root}", DEPTH_BUILD_PYTHON=""):
            for python in (old, Path(sys.executable)):
                with self.subTest(python=python):
                    (venv / "bin").mkdir(parents=True)
                    (venv / "pyvenv.cfg").write_text(f"home = {python.parent}\n")
                    (venv / "bin/python").symlink_to(python)
                    env = sdk.macos_build_env(self.root)
                    self.assertEqual(shutil.which("python3", path=env["PATH"]), str(self.root / "python3"))
                    self.assertFalse(venv.exists())
            with patch.dict(os.environ, DEPTH_BUILD_PYTHON=str(old)):
                with self.assertRaisesRegex(RuntimeError, "DEPTH_BUILD_PYTHON"):
                    sdk.macos_build_env(self.root)
                self.assertTrue(old.is_file())

    def test_windows_cold_build_prefers_pwsh_when_available(self):
        pwsh = self.root / "PowerShell 7" / "pwsh.exe"
        pwsh.parent.mkdir()
        pwsh.touch(mode=0o755)
        with patch.object(sdk, "sys", platform="win32"), \
                patch.dict(os.environ, LOCALAPPDATA=str(self.root)), \
                patch.object(subprocess, "check_output", return_value="cmake 4"), \
                patch.object(sdk, "prepare") as prepare, patch.object(subprocess, "run") as run:
            for path, expected in ((self.root, "powershell.exe"), (pwsh.parent, str(pwsh))):
                with self.subTest(shell=expected), patch.dict(os.environ, PATH=str(path)):
                    sdk.main([])
                    build = prepare.call_args.args[-1]
                    build()
                    command = run.call_args.args[0]
                    self.assertEqual(command[0], expected)
                    self.assertEqual(command[-2:], [sdk.RECIPE / "prepare-product-windows.ps1",
                                                    "-BuildSdkOnly"])

    def test_macos_architecture_and_symlink(self):
        source = self.prepare("a", self.first)
        binary = source / "lib/libonnxruntime.1.31.0.dylib"
        binary.write_text("library")
        (source / "lib/libonnxruntime.dylib").symlink_to(binary.name)
        with patch.object(subprocess, "check_output", return_value="arm64"), \
                patch.object(subprocess, "run"):
            with self.assertRaisesRegex(RuntimeError, "Expected macos-x86_64"):
                sdk.record_sdk(source, self.first, "macos-x86_64")
            sdk.record_sdk(source, self.first, "macos-arm64")
        self.assertTrue(sdk.valid(source, self.first, "macos-arm64"))
        (source / "lib/libonnxruntime.dylib").unlink()
        self.assertFalse(sdk.valid(source, self.first, "macos-arm64"))


class FjsCacheTest(NativeCacheTest):
    tools = {"host": "Darwin", "architecture": "arm64"}

    def archive(self, directory, key, arch="arm64"):
        directory.mkdir(parents=True, exist_ok=True)
        data = key.encode()
        checksum = hashlib.sha256(data).hexdigest()
        (directory / artifact.ARTIFACTS[0]).write_bytes(data)
        (directory / artifact.ARTIFACTS[1]).write_text(checksum)
        (directory / artifact.ARTIFACTS[2]).write_text(json.dumps({
            "key": key, "archive_sha256": checksum,
            "source": {"toolchain": dict(self.tools, architecture=arch)},
        }))

    def test_backfill_prune_and_restore(self):
        project = self.root / "project"
        old = self.cache / ("fjs-" + self.first)
        intel = self.cache / ("fjs-" + "3" * 64)
        self.archive(old, self.first)
        self.archive(intel, "3" * 64, "x86_64")
        self.archive(project, self.second)
        with patch.object(artifact, "BINARIES", project), patch.object(subprocess, "run") as build:
            artifact.prepare_archive(self.second, self.tools, self.cache)
            self.assertFalse(old.exists())
            self.assertTrue(intel.exists())
            shutil.rmtree(project)
            artifact.prepare_archive(self.second, self.tools, self.cache)
            self.assertTrue(artifact.verify(self.second, project))
            build.assert_not_called()

    def test_failed_rebuild_does_not_prune(self):
        old = self.cache / ("fjs-" + self.first)
        self.archive(old, self.first)
        with patch.object(artifact, "BINARIES", self.root / "project"), \
                patch.object(subprocess, "run", side_effect=RuntimeError("failed")), \
                self.assertRaisesRegex(RuntimeError, "failed"):
            artifact.prepare_archive(self.second, self.tools, self.cache)
        self.assertTrue(artifact.verify(self.first, old))


if __name__ == "__main__":
    unittest.main()
