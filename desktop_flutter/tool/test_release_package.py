from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile
from unittest.mock import patch

from check_artifact import TARGETS
from package_release import (LINUX_PACKAGE_ARCHITECTURES, release_version, stage_windows_runtime,
                             windows_installer_script, windows_zip)
from test_artifact import elf, pe


class ReleasePackageTests(unittest.TestCase):
    def test_android_and_desktop_versions_match(self):
        self.assertRegex(release_version(), r"^\d+\.\d+\.\d+(?:-(?:pre|fix)(?:\.\d+)?)?$")

    def test_prerelease_uses_tilde_for_linux_packages(self):
        from package_release import package_version
        self.assertEqual(package_version("1.2.0-pre"), "1.2.0~pre")
        self.assertEqual(package_version("1.2.0-pre.2"), "1.2.0~pre.2")
        self.assertEqual(package_version("1.2.0"), "1.2.0")

    def test_fix_release_sorts_after_linux_packages(self):
        from package_release import package_version
        self.assertEqual(package_version("1.2.4-fix"), "1.2.4+fix")
        self.assertEqual(package_version("1.2.4-fix.2"), "1.2.4+fix.2")

    def test_fix_release_versions_are_accepted(self):
        from package_release import release_version
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary) / "desktop_flutter"
            root.mkdir()
            (root / "pubspec.yaml").write_text("version: 1.2.4-fix.2+23\n", encoding="utf-8")
            (Path(temporary) / "app").mkdir()
            (Path(temporary) / "app/version.properties").write_text(
                "versionCode=23\nversionName=1.2.4-fix.2\n", encoding="utf-8"
            )
            with patch("package_release.ROOT", root):
                self.assertEqual(release_version(), "1.2.4-fix.2")

    def test_windows_installers_have_separate_native_architectures(self):
        for target, arch in (("windows-x64", "x64compatible"), ("windows-arm64", "arm64"),
                             ("windows-x86", "x86compatible")):
            with self.subTest(target=target), patch("package_release.release_version", return_value="1.1.0"):
                script = windows_installer_script(target, Path("payload"), Path("output"))
                self.assertIn(f"ArchitecturesAllowed={arch}\n", script)
                self.assertEqual("ArchitecturesInstallIn64BitMode" in script, target != "windows-x86")
                self.assertIn(f"OutputBaseFilename=NekoPlayer-v1.1.0-{target}-setup", script)
                self.assertIn("UninstallDisplayIcon={app}\\NekoPlayer.exe", script)
                self.assertNotIn("java", script.lower())

    def test_32_bit_arm_windows_has_no_x86_installer(self):
        with patch("package_release.release_version", return_value="1.1.0"), self.assertRaises(KeyError):
            windows_installer_script("windows-arm", Path("payload"), Path("output"))

    def test_every_linux_target_has_package_architectures(self):
        self.assertEqual(set(LINUX_PACKAGE_ARCHITECTURES), {target for target in TARGETS if target.startswith("linux-")})
        self.assertEqual(LINUX_PACKAGE_ARCHITECTURES["linux-arm"], ("armhf", "armv7hl"))
        self.assertEqual(LINUX_PACKAGE_ARCHITECTURES["linux-x86"], ("i386", "i686"))

    def test_portable_windows_package_keeps_the_bundle_layout(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle = Path(temporary) / "bundle"
            (bundle / "data").mkdir(parents=True)
            (bundle / "NekoPlayer.exe").write_bytes(pe(0x1C4))
            (bundle / "data/app.so").write_bytes(elf(40))
            with patch("package_release.verify_bundle") as verify, \
                    patch("package_release.release_version", return_value="1.1.0"):
                archive = windows_zip("windows-arm", bundle, Path(temporary))
            self.assertEqual(archive.name, "NekoPlayer-v1.1.0-windows-arm.zip")
            with zipfile.ZipFile(archive) as packed:
                self.assertIn("NekoPlayer/NekoPlayer.exe", packed.namelist())
                self.assertEqual(packed.read("NekoPlayer/data/app.so"), elf(40))
            self.assertTrue(verify.call_args.kwargs["require_decoders"])

    def test_windows_installer_relaunches_only_after_in_app_updates(self):
        with patch("package_release.release_version", return_value="1.1.0"):
            script = windows_installer_script("windows-x64", Path("payload"), Path("output"))
        run = script.split("[Run]\n")[1].split("[Code]")[0]
        self.assertIn("Flags: nowait postinstall skipifsilent\n", run)
        self.assertIn('Filename: "{app}\\NekoPlayer.exe"; Flags: nowait; Check: RelaunchAfterUpdate\n', run)
        self.assertIn("WizardSilent and (ExpandConstant('{param:relaunch|0}') = '1')", script)

    def test_linux_packages_declare_either_libmpv_soname(self):
        source = Path(__file__).with_name("package_release.py").read_text(encoding="utf-8")
        self.assertIn("libmpv2 | libmpv1", source)
        self.assertIn("(mpv-libs or libmpv2)", source)

    def test_linux_packages_recommend_status_notifier_backend(self):
        source = Path(__file__).with_name("package_release.py").read_text(encoding="utf-8")
        self.assertIn("libayatana-appindicator3-1", source)
        self.assertIn("libayatana-appindicator-gtk3", source)

    def test_portable_launcher_registers_desktop_entry(self):
        from package_release import linux_launcher_script
        script = linux_launcher_script()
        self.assertTrue(script.startswith("#!/bin/sh\n"))
        self.assertIn("top.nekoh2o.nekoplayer_desktop.desktop", script)
        self.assertIn("Icon=nekoplayer", script)
        self.assertIn('exec ./nekoplayer "$@"', script)
        self.assertIn("NEKOPLAYER_NO_DESKTOP_INSTALL", script)

    def test_linux_staging_drops_the_jni_helper(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle = Path(temporary) / "bundle"
            (bundle / "lib").mkdir(parents=True)
            (bundle / "lib/libdartjni.so").write_bytes(elf(62))
            (bundle / "lib/libkeep.so").write_bytes(elf(62))
            staged = []
            with patch("package_release.verify_bundle", side_effect=lambda *a, **k: staged.append(k.get("packaged", False))), \
                    patch("package_release.release_version", return_value="1.1.0"):
                from package_release import stage_bundle
                payload = stage_bundle("linux-x64", bundle, Path(temporary) / "staging")
            self.assertFalse((payload / "lib/libdartjni.so").exists())
            self.assertTrue((payload / "lib/libkeep.so").is_file())
            self.assertEqual(staged, [False, True])

    def runtime_fixture(self, root, arch, machine):
        runtime = root / arch / "Microsoft.VC145.CRT"
        runtime.mkdir(parents=True)
        for name in ("msvcp140.dll", "vcruntime140.dll"):
            (runtime / name).write_bytes(pe(machine))
        payload = root / "payload"
        payload.mkdir()
        (payload / "NekoPlayer.exe").write_bytes(pe(machine))
        return runtime, payload

    def test_windows_runtime_only_stages_native_architecture_and_checks_imports(self):
        for arch, machine in (("x64", 0x8664), ("arm64", 0xAA64), ("x86", 0x14C)):
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                runtime, payload = self.runtime_fixture(root, arch, machine)
                (runtime / "vcruntime140_1.dll").write_bytes(pe(0x8664))
                output = "    KERNEL32.dll\n    MSVCP140.dll\n    VCRUNTIME140.dll\n"
                with patch("package_release.subprocess.run", return_value=subprocess.CompletedProcess([], 0, output)) as inspect:
                    stage_windows_runtime("windows-" + arch, root, payload)
                self.assertEqual((payload / "vcruntime140_1.dll").exists(), arch == "x64")
                self.assertEqual(inspect.call_count, len(list(payload.glob("*"))))
                self.assertTrue((payload / "msvcp140.dll").is_file())

    def test_windows_runtime_rejects_unfulfilled_native_imports(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            runtime, payload = self.runtime_fixture(root, "arm64", 0xAA64)
            (runtime / "vcruntime140_1.dll").write_bytes(pe(0x8664))
            with patch("package_release.subprocess.run", return_value=subprocess.CompletedProcess([], 0, "    VCRUNTIME140_1.dll\n")):
                with self.assertRaisesRegex(ValueError, "requires missing.*vcruntime140_1.dll"):
                    stage_windows_runtime("windows-arm64", root, payload)

    def test_windows_runtime_rejects_wrong_architecture_core_libraries(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            runtime, payload = self.runtime_fixture(root, "arm64", 0xAA64)
            (runtime / "msvcp140.dll").write_bytes(pe(0x8664))
            with self.assertRaisesRegex(ValueError, "redistributables are missing"):
                stage_windows_runtime("windows-arm64", root, payload)


if __name__ == "__main__":
    unittest.main()
