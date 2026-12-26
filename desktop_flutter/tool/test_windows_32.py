import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest import mock

import build_windows_32 as tool


def plugin(root, name, cls, windows=True):
    directory = root / name
    directory.mkdir(parents=True)
    (directory / "pubspec.yaml").write_text(
        f"name: {name}\nflutter:\n  plugin:\n    platforms:\n      linux:\n        pluginClass: Wrong\n"
        f"      windows:\n        pluginClass: {cls}\n        dartPluginClass: AlsoWrong\n"
    )
    if windows:
        (directory / "windows").mkdir()
    return directory


class Windows32Test(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def test_reads_the_windows_plugin_class(self):
        self.assertIsNone(tool.plugin_class("name: plain\n"))
        self.assertIsNone(tool.plugin_class("flutter:\n  plugin:\n    platforms:\n      windows:\n        pluginClass: none\n"))
        text = (plugin(self.root, "sample", "SamplePlugin") / "pubspec.yaml").read_text()
        self.assertEqual(tool.plugin_class(text), "SamplePlugin")

    def test_only_plugins_with_native_windows_code_are_built(self):
        entries = [
            {"name": "native", "path": str(plugin(self.root, "native", "NativePlugin"))},
            {"name": "skipped", "path": str(plugin(self.root, "skipped", "SkippedPlugin")), "native_build": False},
            {"name": "dart_only", "path": str(plugin(self.root, "dart_only", "none"))},
            {"name": "no_sources", "path": str(plugin(self.root, "no_sources", "MissingPlugin", windows=False))},
        ]
        dependencies = self.root / ".flutter-plugins-dependencies"
        dependencies.write_text(json.dumps({"plugins": {"windows": entries}}))
        self.assertEqual([(name, cls) for name, _, cls in tool.native_plugins(dependencies)], [("native", "NativePlugin")])

    def test_registrant_uses_the_header_and_class_names(self):
        text = tool.registrant([("media_kit_video", Path("x"), "MediaKitVideoPluginCApi")])
        self.assertIn("#include <media_kit_video/media_kit_video_plugin_c_api.h>", text)
        self.assertIn('MediaKitVideoPluginCApiRegisterWithRegistrar(\n      registry->GetRegistrarForPlugin("MediaKitVideoPluginCApi"));', text)

    def test_libmpv_comes_from_the_engine_package(self):
        rules = tool.plugin_rules([("media_kit_libs_windows_video", Path("libs"), "A"), ("url_launcher_windows", Path("launcher"), "B")])
        self.assertIn("${NEKO_ENGINE_DIR}/libmpv/libmpv-2.dll", rules)
        self.assertNotIn("plugins/media_kit_libs_windows_video", rules)
        self.assertIn('add_subdirectory("launcher/windows" plugins/url_launcher_windows)', rules)

    @unittest.skipUnless(shutil.which("patch"), "needs the patch command")
    def test_patches_a_copy_and_leaves_the_package_cache_alone(self):
        original = plugin(self.root, "broken", "BrokenPlugin")
        source = original / "windows/plugin.cpp"
        source.write_text("one\ntwo\nthree\n")
        support = self.root / "support"
        (support / "patches").mkdir(parents=True)
        (support / "patches/broken.patch").write_text(
            "--- a/windows/plugin.cpp\n+++ b/windows/plugin.cpp\n@@ -1,3 +1,3 @@\n one\n-two\n+2\n three\n"
        )
        untouched = plugin(self.root, "fine", "FinePlugin")
        with mock.patch.object(tool, "SUPPORT", support), mock.patch("builtins.print"):
            for _ in range(2):  # a second build must not fail on the copy that the first one patched
                result = tool.patched([("broken", original, "BrokenPlugin"), ("fine", untouched, "FinePlugin")], self.root / "copies")
        self.assertEqual(source.read_text(), "one\ntwo\nthree\n")
        self.assertEqual((result[0][1] / "windows/plugin.cpp").read_text(), "one\n2\nthree\n")
        self.assertEqual(result[1][1], untouched)

    def test_the_shipped_patches_are_complete(self):
        patches = sorted((tool.SUPPORT / "patches").glob("*.patch"))
        self.assertTrue(patches)
        for patch in patches:
            with self.subTest(patch=patch.name):
                text = patch.read_text()
                self.assertTrue(text.startswith("--- a/"))
                self.assertTrue(text.endswith("\n"))

    def test_forwards_header_names_that_only_differ_in_case(self):
        system = self.root / "system"
        (system / "winrt").mkdir(parents=True)
        for name in ("windows.h", "winrt/base.h", "Same.h"):
            (system / name).write_text("")
        sources = self.root / "sources"
        sources.mkdir()
        (sources / "a.cpp").write_text('#include <Windows.h>\n # include "Same.h"\n#include <WinRT/Base.h>\n#include <own.h>\n')
        created = tool.case_headers([sources], system, self.root / "case")
        self.assertEqual(sorted(created), ["WinRT/Base.h", "Windows.h"])
        self.assertEqual((self.root / "case/WinRT/Base.h").read_text(), "#include <winrt/base.h>\n")

    def test_x86_kernel_is_compiled_for_the_jit(self):
        front_end = self.root / "bin/cache/artifacts/engine/windows-x64/frontend_server_aot.dart.snapshot"
        destination = self.root / "data/flutter_assets/kernel_blob.bin"
        with self.assertRaisesRegex(ValueError, "has no front end"):
            tool.compile_kernel(self.root, destination)
        front_end.parent.mkdir(parents=True)
        front_end.write_text("")
        with mock.patch.object(tool, "run") as run:
            tool.compile_kernel(self.root, destination)
        command = [str(argument) for argument in run.call_args.args[0]]
        self.assertIn(str(front_end), command)
        self.assertEqual(command[command.index("--output-dill") + 1], str(destination))
        # Both belong to ahead-of-time builds; the front end even refuses --target-os without --aot.
        self.assertFalse({"--aot", "--tfa", "--target-os"} & set(command))

    def test_finds_the_flutter_sdk_from_the_program_on_path(self):
        (self.root / "bin").mkdir()
        (self.root / "bin/flutter").write_text("")
        with mock.patch.object(tool.shutil, "which", return_value=str(self.root / "bin/flutter")):
            self.assertEqual(tool.flutter_sdk(None), self.root.resolve())
        with mock.patch.object(tool.shutil, "which", return_value=None), self.assertRaisesRegex(ValueError, "--flutter"):
            tool.flutter_sdk(None)

    def test_version_comes_from_the_pubspec(self):
        full, major, minor, patch, build = tool.flutter_version()
        self.assertEqual(full, f"{major}.{minor}.{patch}+{build}")


if __name__ == "__main__":
    unittest.main()
