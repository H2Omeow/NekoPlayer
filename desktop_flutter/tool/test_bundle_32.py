import argparse
import json
from pathlib import Path
import tempfile
import unittest
from unittest import mock

import bundle_32 as tool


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


class Bundle32Test(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def test_reads_the_plugin_class(self):
        self.assertIsNone(tool.plugin_class("name: plain\n", "windows"))
        self.assertIsNone(tool.plugin_class("flutter:\n  plugin:\n    platforms:\n      windows:\n        pluginClass: none\n", "windows"))
        text = (plugin(self.root, "sample", "SamplePlugin") / "pubspec.yaml").read_text()
        self.assertEqual(tool.plugin_class(text, "windows"), "SamplePlugin")
        self.assertEqual(tool.plugin_class(text, "linux"), "Wrong")

    def test_only_plugins_with_native_code_are_built(self):
        entries = [
            {"name": "native", "path": str(plugin(self.root, "native", "NativePlugin"))},
            {"name": "skipped", "path": str(plugin(self.root, "skipped", "SkippedPlugin")), "native_build": False},
            {"name": "dart_only", "path": str(plugin(self.root, "dart_only", "none"))},
            {"name": "no_sources", "path": str(plugin(self.root, "no_sources", "MissingPlugin", windows=False))},
        ]
        dependencies = self.root / ".flutter-plugins-dependencies"
        dependencies.write_text(json.dumps({"plugins": {"windows": entries}}))
        self.assertEqual([(name, cls) for name, _, cls in tool.native_plugins(dependencies, "windows")], [("native", "NativePlugin")])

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

    def test_rejects_an_engine_for_another_target(self):
        (self.root / "BUILD-INFO.json").write_text('{"target": "linux-arm"}')
        self.assertEqual(tool.engine_package(argparse.Namespace(engine=self.root, target="linux-arm")), self.root.resolve())
        with self.assertRaisesRegex(ValueError, "is for linux-arm"):
            tool.engine_package(argparse.Namespace(engine=self.root, target="linux-x86"))

    def prepare_data(self):
        data = self.root / "bundle/data"
        (data / "flutter_assets").mkdir(parents=True)
        (data / "flutter_assets/AssetManifest.bin").write_text("assets")
        (data / "icudtl.dat").write_text("icu")
        (self.root / "app.dill").write_text("kernel")
        return data

    def test_arm_code_is_compiled_ahead_of_time(self):
        data = self.prepare_data()
        for target, name in (("linux-arm", "libapp.so"), ("windows-arm", "app.so")):
            arguments = argparse.Namespace(target=target, data=data, kernel=self.root / "app.dill", flutter=None)
            with self.subTest(target=target), mock.patch.object(tool, "run") as run:
                application, used = tool.dart_code(arguments, self.root / "engine", self.root / "build")
                self.assertEqual((application.name, used), (name, data.resolve()))
                self.assertIn("--snapshot_kind=app-aot-elf", run.call_args.args[0])
        arguments.kernel = None
        with self.assertRaisesRegex(ValueError, "--kernel is required"):
            tool.dart_code(arguments, self.root / "engine", self.root / "build")

    def test_x86_gets_the_kernel_file_and_leaves_the_64_bit_bundle_alone(self):
        data = self.prepare_data()
        arguments = argparse.Namespace(target="linux-x86", data=data, kernel=self.root / "app.dill", flutter=None)
        application, used = tool.dart_code(arguments, self.root / "engine", self.root / "build")
        self.assertEqual(application, "")
        self.assertEqual((used / "flutter_assets/kernel_blob.bin").read_text(), "kernel")
        self.assertTrue((used / "icudtl.dat").is_file())
        self.assertFalse((data / "flutter_assets/kernel_blob.bin").exists())


if __name__ == "__main__":
    unittest.main()
