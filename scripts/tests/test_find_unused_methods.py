"""Exercise the unused-methods CLI against small, isolated Dart packages."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


class FindUnusedMethodsTest(unittest.TestCase):
    def scan(self, files, output="json"):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / "pubspec.yaml").write_text("name: sample\n")
            (root / ".dart_tool").mkdir()
            config = {
                "configVersion": 2,
                "packages": [{"name": "sample", "rootUri": "../", "packageUri": "lib/"}],
            }
            (root / ".dart_tool/package_config.json").write_text(json.dumps(config))
            for path, source in files.items():
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).write_text(source)
            dart = ["dart"] if os.environ.get("GITHUB_ACTIONS") else ["fvm", "dart"]
            return subprocess.run(
                [
                    *dart,
                    "--packages=.dart_tool/package_config.json",
                    "scripts/find_unused_methods.dart",
                    "--root", str(root),
                    "--format", output,
                ],
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=90,
            )

    def test_quoted_package_name_with_comment(self):
        result = self.scan({
            "pubspec.yaml": "name: 'sample' # local package\n",
            "lib/sample.dart": "void live() {} void unused() {}",
            "lib/main.dart": "import 'package:sample/sample.dart'; void main() => live();",
        })
        self.assertEqual(result.returncode, 0, result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual([d["name"] for d in report["zeroRef"]], ["unused"])

    def test_inherited_interface_implementation(self):
        result = self.scan({"lib/sample.dart": """
            abstract interface class Command { void run(); }
            class Base {
              void run() {}
              void unused() {}
            }
            class Worker extends Base implements Command {}
            void execute(Command command) => command.run();
            void main() => execute(Worker());
        """})
        self.assertEqual(result.returncode, 0, result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual([d["name"] for d in report["zeroRef"]], ["unused"])

    def test_dynamic_property_access(self):
        result = self.scan({"lib/sample.dart": """
            class Item {
              String get title => 'item';
              set label(String value) {}
              int get unused => 0;
            }
            extension Extra on int { String get title => 'number'; }
            void main() {
              dynamic item = Item();
              item.label = item.title;
            }
        """})
        self.assertEqual(result.returncode, 0, result.stderr)
        flags = {
            (d["owner"], d["name"]): d["maybeDynamic"]
            for d in json.loads(result.stdout)["zeroRef"]
        }
        self.assertTrue(flags["Item", "title"])
        self.assertTrue(flags["Item", "label"])
        self.assertFalse(flags["Item", "unused"])
        self.assertFalse(flags["Extra", "title"])

    def test_implicit_call_references_keep_their_origin(self):
        result = self.scan({
            "lib/sample.dart": """
                import 'dart:math'; // An unused import is only a warning.
                class Live { void call() {} }
                class Tested { void call() {} }
                class Dead { void call() {} }
                void Function() callback = Live();
            """,
            "test/sample_test.dart": """
                import 'package:sample/sample.dart';
                void Function() callback = Tested();
            """,
        })
        self.assertEqual(result.returncode, 0, result.stderr)
        report = json.loads(result.stdout)
        self.assertTrue(report["complete"])
        self.assertEqual([d["owner"] for d in report["zeroRef"]], ["Dead"])
        self.assertEqual([d["owner"] for d in report["testOnly"]], ["Tested"])
        self.assertEqual(report["testOnly"][0]["testRefs"], 1)

    def test_resolution_errors_fail_once_per_library(self):
        files = {
            "lib/sample.dart": "import 'missing.dart';\npart 'part.dart';",
            "lib/part.dart": "part of 'sample.dart';\nvoid broken() => missing();",
        }
        result = self.scan(files)
        self.assertEqual(result.returncode, 1, result.stderr)
        report = json.loads(result.stdout)
        self.assertFalse(report["complete"])
        self.assertEqual(report["failedLibraries"], 1)
        self.assertIn("lib/sample.dart:1:", result.stderr)
        self.assertIn("lib/part.dart:2:", result.stderr)
        text = self.scan(files, "text")
        self.assertEqual(text.returncode, 1, text.stderr)
        self.assertIn("INCOMPLETE", text.stdout)


if __name__ == "__main__":
    unittest.main()
