#!/usr/bin/env python3
"""Regression tests for the i18n tooling (run with python3 -m unittest)."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import build  # noqa: E402
import scan  # noqa: E402


def kotlin(source: str) -> list[scan.Entry]:
    return scan.scan_kotlin(source, scan.ROOT / "app/src/main/java/Sample.kt")


def dart(source: str) -> list[scan.Entry]:
    return scan.scan_dart(source, scan.ROOT / "desktop_flutter/lib/sample.dart")


class UnescapeTest(unittest.TestCase):
    def test_plain_text_is_untouched(self):
        self.assertEqual(scan.unescape("播放 {count} 首"), "播放 {count} 首")

    def test_common_escapes_become_runtime_characters(self):
        self.assertEqual(scan.unescape(r"第一行\n第二行"), "第一行\n第二行")
        self.assertEqual(scan.unescape(r"他说\"好\""), '他说"好"')
        self.assertEqual(scan.unescape(r"价格 \$5"), "价格 $5")
        self.assertEqual(scan.unescape(r"路径 C:\\目录"), "路径 C:\\目录")

    def test_unicode_escapes(self):
        self.assertEqual(scan.unescape(r"\u4e2d文"), "中文")
        self.assertEqual(scan.unescape(r"\u{4e2d}文"), "中文")


class MissingWrappedTest(unittest.TestCase):
    catalog = {"已有文案": {}, "第一行\n第二行": {}, "共 {count} 首": {}}

    def missing(self, entries: list[scan.Entry]) -> list[str]:
        return [scan.unescape(entry.text) for entry in scan.missing_wrapped(entries, self.catalog)]

    def test_wrapped_literal_without_catalog_entry_is_reported(self):
        entries = kotlin('val a = tr("已有文案")\nval b = tr("漏翻文案")\n')
        self.assertEqual(self.missing(entries), ["漏翻文案"])

    def test_escaped_literal_matches_the_runtime_key(self):
        entries = dart("final a = tr('第一行\\n第二行');\n")
        self.assertEqual(self.missing(entries), [])

    def test_placeholder_templates_are_looked_up_verbatim(self):
        entries = kotlin('val a = tr("共 {count} 首", "count" to n)\n')
        self.assertEqual(self.missing(entries), [])

    def test_unwrapped_and_interpolated_strings_are_not_this_gates_job(self):
        entries = kotlin('val a = "未包裹"\nval b = tr("共 $n 首")\n')
        self.assertEqual(self.missing(entries), [])

    def test_generated_tables_are_not_scanned(self):
        files = scan.files_for("flutter", scan.DEFAULT_WEB)
        self.assertTrue(files)
        self.assertFalse([path for path in files if path.name.endswith(".g.dart")])

    def test_missing_web_checkout_scans_nothing(self):
        self.assertEqual(scan.files_for("web", Path("/nonexistent/neko-web")), [])


class RepositoryStateTest(unittest.TestCase):
    """The checks CI runs; kept here so they also run in local self-checks."""

    def run_tool(self, *args: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            [sys.executable, *args], cwd=scan.ROOT, capture_output=True, text=True
        )

    def test_generated_tables_match_the_catalog(self):
        result = self.run_tool("tools/i18n/build.py", "--check", "--no-web")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_every_wrapped_literal_has_a_catalog_entry(self):
        for platform in ("android", "flutter"):
            result = self.run_tool(
                "tools/i18n/scan.py", "--platform", platform, "--check-wrapped"
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_build_skips_a_missing_web_checkout(self):
        result = self.run_tool(
            "tools/i18n/build.py", "--check", "--web", "/nonexistent/neko-web"
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("/nonexistent/neko-web", result.stdout)

    def test_build_still_reports_a_stale_web_checkout(self):
        with tempfile.TemporaryDirectory() as web:
            result = self.run_tool("tools/i18n/build.py", "--check", "--web", web)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn(str(Path(web) / "i18n" / "en.json"), result.stdout)


class CatalogValidationTest(unittest.TestCase):
    def test_placeholder_mismatch_is_rejected(self):
        errors = build.validate(
            {"共 {count} 首": {"zh-TW": "共 {count} 首", "en": "{total} songs", "ja": "{count} 曲"}}
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("placeholders differ", errors[0])

    def test_catalog_file_is_valid(self):
        messages = json.loads(build.CATALOG.read_text(encoding="utf-8"))["messages"]
        self.assertEqual(build.validate(messages), [])


if __name__ == "__main__":
    unittest.main()
