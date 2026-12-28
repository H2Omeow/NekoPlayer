import gzip
import io
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import unittest
import zipfile
from unittest.mock import patch

import appimage
import arch_package
from check_artifact import TARGETS
from package_release import (INSTALLER_FILES, INSTALLER_LANGUAGES, LINUX_PACKAGE_ARCHITECTURES, appimage_launcher_script,
                             hotfix_patch, linux_launcher_script, release_version, stage_windows_runtime, windows_installer_script,
                             windows_packages, windows_zip)
from test_artifact import elf, pe


# The texts of Inno Setup 6.5.4 that our translations may replace, with what has to be kept in them.
INSTALLER_MESSAGES = {
    **dict.fromkeys("""SetupAppTitle UninstallAppTitle InformationTitle ConfirmTitle ErrorTitle LdrCannotCreateTemp
        LdrCannotExecTemp SetupFileCorrupt SetupFileCorruptOrWrongVer SetupAlreadyRunning WindowsVersionNotSupported
        AdminPrivilegesRequired PowerUserPrivilegesRequired ExitSetupTitle AboutSetupMenuItem AboutSetupTitle
        ButtonBack ButtonNext ButtonInstall ButtonOK ButtonCancel ButtonYes ButtonYesToAll ButtonNo ButtonNoToAll
        ButtonFinish ButtonBrowse ButtonWizardBrowse ButtonNewFolder SelectLanguageTitle SelectLanguageLabel ClickNext
        BrowseDialogTitle BrowseDialogLabel NewFolderName WizardSelectDir SelectDirBrowseLabel
        CannotInstallToNetworkDrive CannotInstallToUNCPath InvalidDrive DiskSpaceWarningTitle DirNameTooLong
        InvalidDirName DirExistsTitle DirDoesntExistTitle WizardSelectTasks SelectTasksDesc WizardSelectProgramGroup
        SelectStartMenuFolderDesc SelectStartMenuFolderBrowseLabel MustEnterGroupName GroupNameTooLong InvalidGroupName
        NoProgramGroupCheck2 WizardReady ReadyLabel2a ReadyLabel2b ReadyMemoDir ReadyMemoType ReadyMemoComponents
        ReadyMemoGroup ReadyMemoTasks WizardPreparing CannotContinue ApplicationsFound ApplicationsFound2
        CloseApplications DontCloseApplications ErrorCloseApplications WizardInstalling ClickFinish YesRadio NoRadio
        AbortRetryIgnoreSelectAction AbortRetryIgnoreRetry AbortRetryIgnoreIgnore AbortRetryIgnoreCancel
        RetryCancelSelectAction RetryCancelRetry RetryCancelCancel StatusClosingApplications StatusCreateDirs
        StatusExtractFiles StatusCreateIcons StatusCreateIniEntries StatusCreateRegistryEntries StatusRegisterFiles
        StatusSavingUninstall StatusRunProgram StatusRestartingApplications StatusRollback
        FileAbortRetryIgnoreSkipNotRecommended FileAbortRetryIgnoreIgnoreNotRecommended SourceIsCorrupted
        ExistingFileReadOnly2 ExistingFileReadOnlyRetry ExistingFileReadOnlyKeepExisting ErrorReadingExistingDest
        FileExistsSelectAction FileExists2 FileExistsOverwriteExisting FileExistsKeepExisting
        FileExistsOverwriteOrKeepAll ExistingFileNewerSelectAction ExistingFileNewer2
        ExistingFileNewerOverwriteExisting ExistingFileNewerKeepExisting ExistingFileNewerOverwriteOrKeepAll
        ErrorChangingAttr ErrorCreatingTemp ErrorReadingSource ErrorCopying ErrorReplacingExistingFile
        ErrorRestartReplace ErrorRenamingTemp UninstallDisplayNameMark32Bit UninstallDisplayNameMark64Bit
        UninstallDisplayNameMarkAllUsers UninstallDisplayNameMarkCurrentUser ErrorRestartingComputer
        UninstallOnlyOnWin64 OnlyAdminCanUninstall WizardUninstalling AdditionalIcons CreateDesktopIcon""".split(), ()),
    **dict.fromkeys("""UninstallAppFullTitle SetupLdrStartupMessage SetupFileMissing NotOnThisPlatform OnlyOnThisPlatform
        ErrorCreatingDir ErrorTooManyFilesInDir RunEntryExec RunEntryShellExec ErrorInternal2 ErrorFunctionFailedNoCode
        ErrorIniEntry SourceDoesntExist UninstallNotFound UninstallOpenError UninstallUnsupportedVer
        UninstallUnknownEntry ConfirmUninstall UninstallStatusLabel UninstalledAll UninstallDataCorrupted
        StatusUninstalling ShutdownBlockReasonInstallingApp ShutdownBlockReasonUninstallingApp ProgramOnTheWeb
        UninstallProgram LaunchProgram""".split(), ("%1",)),
    **dict.fromkeys("WindowsServicePackRequired WinVersionTooLowError WinVersionTooHighError ErrorFunctionFailed "
                    "NameAndVersion".split(), ("%1", "%2")),
    **dict.fromkeys("InvalidParameter OnlyOnTheseArchitectures SetupAppRunningError UninstallAppRunningError BadDirName32 "
                    "DirExists DirDoesntExist BadGroupName ErrorExecutingProgram UninstalledMost "
                    "UninstalledAndNeedsRestart".split(), ("%1", "%n")),
    **dict.fromkeys("DiskSpaceWarning ErrorRegOpenKey ErrorRegCreateKey ErrorRegWriteKey".split(), ("%1", "%2", "%n")),
    **dict.fromkeys("LastErrorMessage ErrorFunctionFailedWithMessage".split(), ("%1", "%2", "%3", "%n")),
    "AboutSetupMessage": ("%1", "%2", "%3", "%4", "%n"),
    **dict.fromkeys("ExitSetupMessage InvalidPath SetupAborted".split(), ("%n",)),
    **dict.fromkeys("""WelcomeLabel1 SelectDirDesc SelectDirLabel3 SelectTasksLabel2 ReadyLabel1 PreparingDesc
        InstallingLabel FinishedHeadingLabel FinishedLabelNoIcons FinishedLabel FinishedRestartLabel""".split(), ("[name]",)),
    **dict.fromkeys("PreviousInstallNotCompleted PrepareToInstallNeedsRestart FinishedRestartMessage".split(),
                    ("[name]", "%n")),
    "WelcomeLabel2": ("[name/ver]", "%n"),
    "DiskSpaceGBLabel": ("[gb]",),
    "DiskSpaceMBLabel": ("[mb]",),
    # Has no place for the name in English, "Setup will create the program's shortcuts in the following folder".
    "SelectStartMenuFolderLabel3": (),
}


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

    def test_fix_releases_come_with_a_hotfix_patch(self):
        for target, name, machine in (("linux-x64", "lib/libapp.so", 62), ("linux-arm", "lib/libapp.so", 40),
                                      ("windows-x64", "data/app.so", 62), ("windows-arm64", "data/app.so", 183)):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as temporary, \
                    patch("package_release.release_version", return_value="3.0.0-fix.2"):
                bundle, library = Path(temporary), Path(temporary) / name
                library.parent.mkdir()
                library.write_bytes(elf(machine) + b"code" * 1000)
                packed = hotfix_patch(target, bundle, bundle)
                self.assertEqual(packed.name, f"NekoPlayer-v3.0.0-fix.2-{target}.patch")
                first = packed.read_bytes()
                self.assertEqual(gzip.decompress(first), library.read_bytes())
                self.assertEqual(first[3:8], bytes(5), "no file name, no time")
                self.assertEqual(hotfix_patch(target, bundle, bundle).read_bytes(), first)
                library.write_bytes(elf(3))
                with self.assertRaisesRegex(ValueError, "was not compiled for"):
                    hotfix_patch(target, bundle, bundle)

    def test_other_releases_have_no_hotfix_patch(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            for target, version in (("linux-x64", "3.0.0"), ("windows-x64", "3.0.0-pre.2"),
                                    ("linux-x86", "3.0.0-fix"), ("windows-x86", "3.0.0-fix")):
                with self.subTest(target=target), patch("package_release.release_version", return_value=version):
                    self.assertIsNone(hotfix_patch(target, output / "missing", output))
            self.assertEqual(list(output.iterdir()), [])

    def test_hotfix_patch_respects_the_limits_of_the_app(self):
        source = (Path(__file__).resolve().parents[1] / "lib/update/hotfix.dart").read_text(encoding="utf-8")
        self.assertIn("maxPatchSize = 64 * 1024 * 1024", source)
        self.assertIn("maxLibrarySize = 160 * 1024 * 1024", source)
        with tempfile.TemporaryDirectory() as temporary, \
                patch("package_release.release_version", return_value="3.0.0-fix"):
            bundle = Path(temporary)
            (bundle / "lib").mkdir()
            (bundle / "lib/libapp.so").write_bytes(elf(62))
            for limit in ("PATCH_LIBRARY_LIMIT", "PATCH_LIMIT"):
                with self.subTest(limit=limit), patch(f"package_release.{limit}", 10), \
                        self.assertRaisesRegex(ValueError, "larger than the app accepts"):
                    hotfix_patch("linux-x64", bundle, bundle)

    def test_desktop_builds_keep_all_icons(self):
        # A hotfix brings code but no fonts: an icon that was cut from the font would be missing.
        root = Path(__file__).resolve().parents[2]
        workflow = (root / ".github/workflows/flutter-desktop.yml").read_text(encoding="utf-8")
        builds = re.findall(r"flutter build (?:linux|windows).*", workflow)
        self.assertEqual(len(builds), 2)
        for build in builds:
            self.assertIn("--no-tree-shake-icons", build)
        self.assertIn("-dTreeShakeIcons=false", (root / "desktop_flutter/tool/bundle_32.py").read_text(encoding="utf-8"))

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

    def test_installer_starts_with_a_language_page(self):
        with patch("package_release.release_version", return_value="3.0.0"):
            script = windows_installer_script("windows-x64", Path("payload"), Path("output"))
        languages = script.split("[Languages]\n")[1].split("[Messages]")[0].splitlines()
        # Without a match Setup takes the first language.
        self.assertTrue(languages[0].startswith('Name: "en"; MessagesFile: "compiler:Default.isl"'), languages[0])
        self.assertEqual(len(languages), len(INSTALLER_LANGUAGES))
        self.assertIn("ShowLanguageDialog=no\n", script)
        self.assertNotIn("@", script.split("[Code]")[1])
        for code, language in INSTALLER_LANGUAGES.items():
            with self.subTest(language=code):
                self.assertIn(f"{code}.SetupWindowTitle={language.title} v3.0.0\n", script)
                self.assertIn(f"AddLanguage('{code}', '{language.name}', '{language.title} v3.0.0', "
                              f"'{language.question}', '{language.proceed}');", script)
                for messages in language.messages:
                    self.assertTrue(messages.startswith("compiler:") or (INSTALLER_FILES / messages).is_file())

    def test_language_page_does_not_disturb_silent_updates(self):
        script = (INSTALLER_FILES / "language_page.pas").read_text(encoding="utf-8")
        self.assertIn("Result := not WizardSilent and (ExpandConstant('{param:LANG|}') = '');", script)
        self.assertIn("if LanguagePageShown then", script)

    def test_language_of_the_installer_is_left_for_the_program(self):
        with patch("package_release.release_version", return_value="3.0.0"):
            script = windows_installer_script("windows-x64", Path("payload"), Path("output"))
        self.assertIn('Filename: "{app}\\installer.ini"; Section: "NekoPlayer"; Key: "Language"; String: "{language}"; '
                      "Check: LanguageWasChosen\n", script)
        self.assertIn('[UninstallDelete]\nType: files; Name: "{app}\\installer.ini"\n', script)
        program = (INSTALLER_FILES.parents[1] / "lib/i18n/app_language.dart").read_text(encoding="utf-8")
        self.assertIn("installer.ini", program)

    def test_installer_translations_keep_the_placeholders(self):
        translations = {}
        for file in sorted(INSTALLER_FILES.glob("*.isl")):
            section, texts = "", {}
            self.assertFalse(file.read_bytes().startswith(b"\xef\xbb\xbf"), "Inno Setup wants no byte order mark here")
            for line in file.read_text(encoding="utf-8").splitlines():
                if line.startswith("["):
                    section = line
                elif line and not line.startswith(";"):
                    name, separator, value = line.partition("=")
                    self.assertTrue(separator and value, line)
                    if section != "[LangOptions]":
                        self.assertNotIn(name, texts)
                        texts[name] = value
            with self.subTest(file=file.name):
                self.assertEqual(texts.keys(), INSTALLER_MESSAGES.keys())
                for name, value in texts.items():
                    found = set(re.findall(r"%[1-4n]|\[(?:name|name/ver|gb|mb)\]", value))
                    self.assertEqual(found, set(INSTALLER_MESSAGES[name]), name)
                    self.assertEqual(value.count("&"), 1 if "(&" in value else 0, name)
            translations[file.stem] = texts
        self.assertEqual(set(translations), {"zh_CN", "zh_TW"})

    def test_32_bit_arm_windows_has_no_x86_installer(self):
        with patch("package_release.release_version", return_value="1.1.0"), self.assertRaises(KeyError):
            windows_installer_script("windows-arm", Path("payload"), Path("output"))

    def test_every_linux_target_has_package_architectures(self):
        self.assertEqual(set(LINUX_PACKAGE_ARCHITECTURES), {target for target in TARGETS if target.startswith("linux-")})
        self.assertEqual(LINUX_PACKAGE_ARCHITECTURES["linux-arm"], ("armhf", "armv7hl"))
        self.assertEqual(LINUX_PACKAGE_ARCHITECTURES["linux-x86"], ("i386", "i686"))

    def test_portable_windows_package_keeps_the_bundle_layout(self):
        with tempfile.TemporaryDirectory() as temporary:
            payload = Path(temporary) / "payload"
            (payload / "data").mkdir(parents=True)
            (payload / "NekoPlayer.exe").write_bytes(pe(0x1C4))
            (payload / "data/app.so").write_bytes(elf(40))
            with patch("package_release.release_version", return_value="1.1.0"):
                archive = windows_zip("windows-arm", payload, Path(temporary))
            self.assertEqual(archive.name, "NekoPlayer-v1.1.0-windows-arm-portable.zip")
            with zipfile.ZipFile(archive) as packed:
                self.assertIn("NekoPlayer/NekoPlayer.exe", packed.namelist())
                self.assertEqual(packed.read("NekoPlayer/data/app.so"), elf(40))
                note = packed.read("NekoPlayer/portable.txt")
        # Old versions of Notepad need both to show the text properly.
        self.assertTrue(note.startswith(b"\xef\xbb\xbf"))
        self.assertEqual(note.count(b"\n"), note.count(b"\r\n"))

    def test_portable_mode_is_switched_on_by_the_file_in_the_package(self):
        runner = Path(__file__).resolve().parents[1] / "windows/runner"
        self.assertIn('L"\\\\portable.txt"', (runner / "data_folder.cpp").read_text(encoding="utf-8"))
        # Everything outside Flutter has to ask for the folder there.
        for file in runner.glob("*.cpp"):
            if file.name != "data_folder.cpp":
                self.assertNotIn("FOLDERID_LocalAppData", file.read_text(encoding="utf-8"), file.name)

    def linux_tree(self, root):
        """What the packages install, in small, with the odd cases: a link, a program, a name with a space."""
        library = root / "usr/lib/nekoplayer"
        (library / "data").mkdir(parents=True)
        (library / "nekoplayer").write_text('#!/bin/sh\necho "started $*"\n')
        (library / "nekoplayer").chmod(0o755)
        (library / "data/nekoplayer.png").write_bytes(b"png")
        (library / "data/two words.txt").write_text("text")
        (root / "usr/bin").mkdir(parents=True)
        (root / "usr/bin/nekoplayer").symlink_to("../lib/nekoplayer/nekoplayer")
        applications = root / "usr/share/applications"
        applications.mkdir(parents=True)
        (applications / "top.nekoh2o.nekoplayer_desktop.desktop").write_text("[Desktop Entry]\n")
        icon = root / "usr/share/icons/hicolor/192x192/apps/nekoplayer.png"
        icon.parent.mkdir(parents=True)
        icon.write_bytes(b"png")
        return root

    def test_arch_versions_sort_like_ours(self):
        self.assertEqual([arch_package.arch_version(version) for version in ("3.0.0-pre.2", "3.0.0", "3.0.0-fix", "3.0.0-fix.2")],
                         ["3.0.0pre2", "3.0.0", "3.0.0.1", "3.0.0.2"])

    @unittest.skipIf(os.name == "nt", "Windows has no executable bit to pack")
    @unittest.skipUnless(shutil.which("zstd"), "zstd is not installed")
    def test_arch_package_has_what_pacman_reads(self):
        with tempfile.TemporaryDirectory() as temporary:
            tree = self.linux_tree(Path(temporary) / "tree")
            package = arch_package.build("linux-arm", tree, Path(temporary) / "a.pkg.tar.zst", name="nekoplayer",
                                         version="3.0.0", description="Music player", url="https://example.org", built=5)
            unpacked = subprocess.run(["zstd", "-dc", str(package)], check=True, capture_output=True).stdout
            with tarfile.open(fileobj=io.BytesIO(unpacked)) as archive:
                members = {member.name: member for member in archive}
                self.assertEqual(list(members)[:3], [".MTREE", ".INSTALL", ".PKGINFO"])
                self.assertEqual({(member.uid, member.gid) for member in members.values()}, {(0, 0)})
                self.assertEqual(members["usr/lib/nekoplayer/nekoplayer"].mode, 0o755)
                self.assertEqual(members["usr/bin/nekoplayer"].linkname, "../lib/nekoplayer/nekoplayer")
                information = archive.extractfile(".PKGINFO").read().decode()
                files = gzip.decompress(archive.extractfile(".MTREE").read()).decode().splitlines()
        self.assertIn("pkgname = nekoplayer\n", information)
        self.assertIn("pkgver = 3.0.0-1\n", information)
        self.assertIn("arch = armv7h\n", information)
        self.assertIn("depend = mpv\n", information)
        self.assertIn("builddate = 5\n", information)
        self.assertEqual(files[0], "#mtree")
        self.assertTrue(any(line.startswith("./usr/lib/nekoplayer/data/two\\040words.txt ") for line in files))
        self.assertTrue(any(line.startswith("./usr/bin/nekoplayer ") and line.endswith("type=link link=../lib/nekoplayer/nekoplayer")
                            for line in files))

    @unittest.skipIf(os.name == "nt", "Windows has no executable bit to pack")
    @unittest.skipUnless(shutil.which("mksquashfs"), "squashfs-tools is not installed")
    def test_appimage_is_the_runtime_followed_by_the_application(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            tree = self.linux_tree(root / "tree")
            runtime = root / "runtime"
            runtime.write_bytes(b"\x7fELF\2\1\1\0AI\2" + b"\0" * 53)
            result = appimage.build("linux-x64", tree, appimage_launcher_script(), root / "a.AppImage", root, runtime)
            content = result.read_bytes()
            self.assertEqual(content[:64], runtime.read_bytes())
            self.assertEqual(content[64:68], b"hsqs")
            self.assertTrue(result.stat().st_mode & 0o111)
            folder = root / "AppDir"
            self.assertEqual({entry.name for entry in folder.iterdir()},
                             {"AppRun", ".DirIcon", "nekoplayer.png", "top.nekoh2o.nekoplayer_desktop.desktop", "usr"})
            home = root / "home"
            home.mkdir()
            started = subprocess.run([str(folder / "AppRun"), "one", "two words"], capture_output=True, text=True,
                                     env={"PATH": "/usr/bin:/bin", "HOME": str(home), "APPIMAGE": '/tmp/My "App".AppImage'})
            self.assertEqual(started.stdout, "started one two words\n", started.stderr)
            entry = home / ".local/share/applications/top.nekoh2o.nekoplayer_desktop.desktop"
            self.assertIn('Exec="/tmp/My \\"App\\".AppImage" %U\n', entry.read_text())
            broken = root / "broken"
            broken.write_bytes(b"not a program")
            with self.assertRaisesRegex(ValueError, "Not an AppImage runtime"):
                appimage.build("linux-x64", tree, "", root / "b.AppImage", root / "again", broken)

    def test_every_linux_target_has_all_formats(self):
        targets = {target for target in TARGETS if target.startswith("linux-")}
        self.assertEqual(set(arch_package.ARCHITECTURES), targets)
        self.assertEqual(set(appimage.ARCHITECTURES), targets)
        self.assertEqual(set(appimage.ARCHITECTURES.values()), set(appimage.RUNTIME["sha256"]))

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

    def test_32_bit_installer_needs_no_visual_c_runtime(self):
        for target, staged in (("windows-x86", False), ("windows-x64", True)):
            with self.subTest(target=target), tempfile.TemporaryDirectory() as temporary, \
                    patch("package_release.stage_bundle", side_effect=lambda _, __, staging: staging), \
                    patch("package_release.windows_installer_script", return_value="script"), \
                    patch("package_release.verify_bundle"), patch("package_release.stage_windows_runtime") as runtime, \
                    patch("package_release.windows_zip"), patch("package_release.run") as compiler, \
                    patch.dict("os.environ", {"NEKO_ISCC": "ISCC.exe", "VCToolsRedistDir": temporary}):
                windows_packages(target, Path(temporary), Path(temporary))
                self.assertEqual(runtime.called, staged)
                self.assertEqual(compiler.call_args.args[0][0], "ISCC.exe")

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
