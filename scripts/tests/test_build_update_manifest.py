"""Verify build-update-manifest.py embeds curated bilingual changelogs."""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/build-update-manifest.py"
CHANGELOG_SOURCE = SCRIPT.with_name("change_logs.json")

spec = importlib.util.spec_from_file_location("build_update_manifest", SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def _write_release(work_dir: Path, version: str) -> None:
    tag = f"v{version}"
    names = [
        f"reveric-{version}-macos-arm64.zip",
        f"reveric-{version}-macos-x86_64.zip",
        f"reveric-{version}-windows-setup.exe",
        f"reveric-{version}-linux.zip",
        f"reveric-android-arm64-v8a-v{version}.apk",
    ]
    release = {
        "tag_name": tag,
        "draft": False,
        "prerelease": False,
        "body": "- feat(telemetry): internal commit",
        "assets": [
            {
                "name": name,
                "state": "uploaded",
                "size": 1024,
                "browser_download_url": f"https://github.com/looplj/reveric/releases/download/{tag}/{name}",
            }
            for name in names
        ],
    }
    (work_dir / "release.json").write_text(json.dumps(release), encoding="utf-8")


class BuildUpdateManifestTests(unittest.TestCase):
    def test_embeds_only_the_released_versions_changelog_from_json(self):
        changelogs = json.loads(CHANGELOG_SOURCE.read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as tmp:
            work_dir = Path(tmp)
            _write_release(work_dir, "0.10.8")
            module.main("v0.10.8", work_dir)
            manifest = json.loads((work_dir / "latest.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["version"], "0.10.8")
            self.assertEqual(manifest["changelog"], changelogs["0.10.8"])
            self.assertEqual(manifest["release_notes"], "- feat(telemetry): internal commit")

    def test_curated_changelogs_have_bilingual_entries(self):
        changelogs = json.loads(CHANGELOG_SOURCE.read_text(encoding="utf-8"))
        self.assertTrue(changelogs)
        for version, changelog in changelogs.items():
            with self.subTest(version=version):
                items = [
                    item
                    for category in ("added", "improved", "fixed")
                    for item in changelog.get(category, [])
                ]
                self.assertTrue(items)
                if "summary" in changelog:
                    items.append(changelog["summary"])
                for item in items:
                    self.assertTrue(item["zh"].strip())
                    self.assertTrue(item["en"].strip())

    def test_omits_changelog_when_version_not_in_curated_table(self):
        with tempfile.TemporaryDirectory() as tmp:
            work_dir = Path(tmp)
            _write_release(work_dir, "99.0.0")
            module.main("v99.0.0", work_dir)
            manifest = json.loads((work_dir / "latest.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["version"], "99.0.0")
            self.assertNotIn("changelog", manifest)


if __name__ == "__main__":
    unittest.main()
