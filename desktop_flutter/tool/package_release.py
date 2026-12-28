import argparse
import gzip
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
from typing import NamedTuple
import zipfile

import appimage
import arch_package
from check_artifact import DESKTOP_EXCLUDED_LIBRARIES, JIT_TARGETS, TARGETS, architecture, verify_bundle


ROOT = Path(__file__).resolve().parents[1]
HOMEPAGE = "https://github.com/H2Omeow/NekoPlayer"


def release_version():
    match = re.search(r"^version: (\d+\.\d+\.\d+(?:-(?:pre|fix)(?:\.\d+)?)?)\+(\d+)$", (ROOT / "pubspec.yaml").read_text(encoding="utf-8"), re.MULTILINE)
    if not match:
        raise ValueError("A stable, prerelease, or fix Flutter version and build number are required")
    version, build = match.groups()
    android = dict(line.split("=", 1) for line in (ROOT.parent / "app/version.properties").read_text(encoding="utf-8").splitlines() if "=" in line)
    if android.get("versionName") != version or android.get("versionCode") != build:
        raise ValueError("Android and Flutter release versions must match")
    return version


def package_version(version):
    # DEB / RPM reject "-" in versions. "~" sorts prereleases before their
    # stable release; "+" keeps a fix release after the base version.
    if "-fix" in version:
        return version.replace("-fix", "+fix")
    return version.replace("-", "~")


def run(arguments):
    subprocess.run(list(map(str, arguments)), check=True)


def stage_bundle(target, bundle, staging):
    verify_bundle(target, bundle, require_decoders=True)
    shutil.copytree(bundle, staging, symlinks=True, ignore=shutil.ignore_patterns(*DESKTOP_EXCLUDED_LIBRARIES))
    verify_bundle(target, staging, require_decoders=True, packaged=True)
    (staging / "release-info.json").write_text(json.dumps({
        "version": release_version(), "target": target,
        "commit": os.environ.get("GITHUB_SHA", subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()),
        "desktop": "Flutter",
    }, indent=2) + "\n")
    for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
        source = ROOT.parent / name
        if source.is_file():
            shutil.copy2(source, staging / name)
    return staging


def linux_launcher_script(directory=".", command="$here/NekoPlayer", condition="[ -f nekoplayer ]"):
    """`directory` is where the program is, seen from the script; `command` starts this copy again."""
    return r'''#!/bin/sh
cd -- "$(dirname -- "$(readlink -f -- "$0")")/@DIRECTORY@" || exit 1

# The portable bundle is not installed system-wide. Register a per-user
# desktop entry and icon before starting so window managers can associate the
# running window with NekoPlayer, including on Wayland where the window icon
# is resolved through the .desktop file.
install_desktop_entry() {
  [ -n "${HOME:-}" ] || return 0
  [ "${NEKOPLAYER_NO_DESKTOP_INSTALL:-0}" = "1" ] && return 0
  @CONDITION@ && [ -f data/nekoplayer.png ] || return 0
  data_home=${XDG_DATA_HOME:-$HOME/.local/share}
  applications="$data_home/applications"
  icon_dir="$data_home/icons/hicolor/192x192/apps"
  desktop="$applications/top.nekoh2o.nekoplayer_desktop.desktop"
  icon="$icon_dir/nekoplayer.png"
  here=$(pwd -P)
  escaped=$(printf '%s' "@COMMAND@" | sed 's/\\/\\\\/g; s/"/\\"/g')
  content=$(cat <<EOF
[Desktop Entry]
Type=Application
Name=NekoPlayer
Comment=Music player
Exec="$escaped" %U
Icon=nekoplayer
Terminal=false
Categories=AudioVideo;Audio;Player;
StartupWMClass=top.nekoh2o.nekoplayer_desktop
MimeType=x-scheme-handler/nekoplayer;
EOF
)
  changed=0
  if [ ! -f "$desktop" ] || [ "$(cat "$desktop" 2>/dev/null)" != "$content" ]; then
    mkdir -p "$applications" "$icon_dir" 2>/dev/null || return 0
    printf '%s\n' "$content" > "$desktop" 2>/dev/null || return 0
    changed=1
  fi
  if [ ! -f "$icon" ] || ! cmp -s data/nekoplayer.png "$icon"; then
    mkdir -p "$icon_dir" 2>/dev/null && cp -f data/nekoplayer.png "$icon" 2>/dev/null || return 0
    changed=1
  fi
  if [ "$changed" -eq 1 ]; then
    if command -v update-desktop-database >/dev/null 2>&1; then
      update-desktop-database -q "$applications" >/dev/null 2>&1 || :
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
      gtk-update-icon-cache -q -t -f "$data_home/icons/hicolor" >/dev/null 2>&1 || :
    fi
    if command -v xdg-mime >/dev/null 2>&1; then
      xdg-mime default top.nekoh2o.nekoplayer_desktop.desktop x-scheme-handler/nekoplayer >/dev/null 2>&1 || :
    fi
  fi
}
install_desktop_entry

# Started from a file manager, a missing library would go unnoticed: nothing happens, and nobody sees why.
missing=$(ldd ./nekoplayer 2>/dev/null | sed -n 's/^[[:space:]]*\([^ ]*\) => not found.*/\1/p' | sort -u | tr '\n' ' ')
if [ -n "$missing" ]; then
  message="NekoPlayer 无法启动，系统里缺少这些库，请先用软件包管理器安装：
NekoPlayer cannot start. Please install these missing system libraries:

$missing"
  printf '%s\n' "$message" >&2
  if command -v zenity >/dev/null 2>&1; then zenity --error --title=NekoPlayer --text="$message"
  elif command -v kdialog >/dev/null 2>&1; then kdialog --title NekoPlayer --error "$message"
  elif command -v xmessage >/dev/null 2>&1; then xmessage -center "$message"
  elif command -v notify-send >/dev/null 2>&1; then notify-send -u critical NekoPlayer "$message"
  fi
  exit 1
fi
exec ./nekoplayer "$@"
'''.replace("@DIRECTORY@", directory).replace("@COMMAND@", command).replace("@CONDITION@", condition)


def appimage_launcher_script():
    # AppImageLauncher adds a menu entry of its own.
    return linux_launcher_script("usr/lib/nekoplayer", "$APPIMAGE",
                                 '[ -n "${APPIMAGE:-}" ] && ! command -v AppImageLauncher >/dev/null 2>&1')


# deb and rpm use different names for the same CPU.
LINUX_PACKAGE_ARCHITECTURES = {
    "linux-x64": ("amd64", "x86_64"),
    "linux-arm64": ("arm64", "aarch64"),
    "linux-x86": ("i386", "i686"),
    "linux-arm": ("armhf", "armv7hl"),
}


def linux_packages(target, bundle, output):
    version = release_version()
    deb_arch, rpm_arch = LINUX_PACKAGE_ARCHITECTURES[target]
    basename = f"NekoPlayer-v{version}-{target}"
    with tempfile.TemporaryDirectory(prefix="nekoplayer-package-") as temporary:
        work = Path(temporary)
        payload = stage_bundle(target, bundle, work / "NekoPlayer")
        (payload / "NekoPlayer").write_text(linux_launcher_script())
        (payload / "NekoPlayer").chmod(0o755)
        with tarfile.open(output / (basename + ".tar.gz"), "w:gz") as archive:
            archive.add(payload, arcname="NekoPlayer")
        package = work / "package"
        library = package / "usr/lib/nekoplayer"
        library.parent.mkdir(parents=True)
        shutil.copytree(payload, library, symlinks=True)
        launcher = package / "usr/bin/nekoplayer"
        launcher.parent.mkdir(parents=True)
        launcher.write_text('#!/bin/sh\nexec /usr/lib/nekoplayer/nekoplayer "$@"\n')
        launcher.chmod(0o755)
        desktop = package / "usr/share/applications/top.nekoh2o.nekoplayer_desktop.desktop"
        desktop.parent.mkdir(parents=True)
        desktop.write_text("[Desktop Entry]\nType=Application\nName=NekoPlayer\nComment=Music player\nExec=nekoplayer %U\nIcon=nekoplayer\nTerminal=false\nCategories=AudioVideo;Audio;Player;\nStartupWMClass=top.nekoh2o.nekoplayer_desktop\nMimeType=x-scheme-handler/nekoplayer;\n")
        icon = package / "usr/share/icons/hicolor/192x192/apps/nekoplayer.png"
        icon.parent.mkdir(parents=True)
        shutil.copy2(ROOT / "assets/app_icon.png", icon)
        control = package / "DEBIAN/control"
        control.parent.mkdir()
        # Debian 13 and Ubuntu 24.04 renamed two of these. On 32-bit ARM the new packages do not provide the old names.
        control.write_text(
            f"Package: nekoplayer\nVersion: {package_version(version)}\nArchitecture: {deb_arch}\n"
            "Maintainer: H2Omeow\nSection: sound\nPriority: optional\n"
            "Depends: libgtk-3-0 | libgtk-3-0t64, libmpv2 | libmpv1, libsecret-1-0, libepoxy0, libegl1, libgles2, "
            "libgnutls30 | libgnutls30t64, libgtk-layer-shell0\n"
            "Recommends: libwebkit2gtk-4.1-0, libayatana-appindicator3-1\n"
            f"Homepage: {HOMEPAGE}\nDescription: NekoPlayer Flutter music player\n"
        )
        postinst = package / "DEBIAN/postinst"
        postinst.write_text(
            "#!/bin/sh\n"
            "if command -v update-desktop-database >/dev/null 2>&1; then "
            "update-desktop-database -q /usr/share/applications || true; fi\n"
            "if command -v gtk-update-icon-cache >/dev/null 2>&1; then "
            "gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true; fi\n"
            "if command -v xdg-mime >/dev/null 2>&1; then "
            "xdg-mime default top.nekoh2o.nekoplayer_desktop.desktop x-scheme-handler/nekoplayer || true; fi\n"
            "exit 0\n"
        )
        postinst.chmod(0o755)
        run(["dpkg-deb", "--root-owner-group", "--build", package, output / (basename + ".deb")])
        shutil.rmtree(package / "DEBIAN")
        appimage.build(target, package, appimage_launcher_script(), output / (basename + ".AppImage"), work)
        pacman = work / "pacman"
        shutil.copytree(package, pacman, symlinks=True, copy_function=os.link)
        licence = pacman / "usr/share/licenses/nekoplayer/LICENSE"
        licence.parent.mkdir(parents=True)
        shutil.copy2(payload / "LICENSE", licence)
        arch_package.build(target, pacman, output / (basename + ".pkg.tar.zst"), name="nekoplayer", version=version,
                           description="NekoPlayer Flutter music player", url=HOMEPAGE)
        rpmbuild = work / "rpm"
        for directory in ("BUILD", "BUILDROOT", "RPMS", "SOURCES", "SPECS", "SRPMS"):
            (rpmbuild / directory).mkdir(parents=True)
        spec = rpmbuild / "SPECS/nekoplayer.spec"
        spec.write_text(
            f"Name: nekoplayer\nVersion: {package_version(version)}\nRelease: 1\nSummary: NekoPlayer Flutter music player\n"
            f"License: LicenseRef-NekoPlayer\nURL: {HOMEPAGE}\nAutoReqProv: no\n"
            "Requires: gtk3, (mpv-libs or libmpv2), libsecret, libepoxy, libglvnd-egl, libglvnd-gles, gnutls, gtk-layer-shell\n"
            "Recommends: webkit2gtk4.1, libayatana-appindicator-gtk3\n"
            "%description\nNekoPlayer Flutter music player.\n"
            f'%install\nmkdir -p "%{{buildroot}}"\ncp -a "{package}/usr" "%{{buildroot}}/"\n'
            "%post\n"
            "if command -v update-desktop-database >/dev/null 2>&1; then "
            "update-desktop-database -q /usr/share/applications || :; fi\n"
            "if command -v gtk-update-icon-cache >/dev/null 2>&1; then "
            "gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || :; fi\n"
            "if command -v xdg-mime >/dev/null 2>&1; then "
            "xdg-mime default top.nekoh2o.nekoplayer_desktop.desktop x-scheme-handler/nekoplayer || :; fi\n"
            "%files\n/usr/bin/nekoplayer\n/usr/lib/nekoplayer\n/usr/share/applications/top.nekoh2o.nekoplayer_desktop.desktop\n/usr/share/icons/hicolor/192x192/apps/nekoplayer.png\n"
        )
        run(["rpmbuild", "--define", f"_topdir {rpmbuild}", "--define", "__os_install_post %{nil}", "--define", "_build_id_links none", "--target", rpm_arch, "-bb", spec])
        packages = list((rpmbuild / "RPMS").rglob("*.rpm"))
        if len(packages) != 1:
            raise ValueError("Expected exactly one RPM")
        shutil.copy2(packages[0], output / (basename + ".rpm"))


# Inno Setup architecture identifiers. Setup itself is an x86 program, so there is no
# installer for windows-arm: 32-bit ARM Windows cannot run x86 programs.
INSTALLER_ARCHITECTURES = {"windows-x64": "x64compatible", "windows-arm64": "arm64", "windows-x86": "x86compatible"}
INSTALLER_FILES = ROOT / "windows/installer"


class InstallerLanguage(NamedTuple):
    name: str
    title: str
    question: str
    proceed: str
    messages: tuple


# In the order of the list on the first page. Inno Setup brings Japanese along, but no Chinese.
INSTALLER_LANGUAGES = {
    "zh_CN": InstallerLanguage("简体中文", "NekoPlayer 安装程序", "选择您的语言", "下一步", ("zh_CN.isl",)),
    "zh_TW": InstallerLanguage("繁體中文", "NekoPlayer 安裝程式", "選擇您的語言", "下一步", ("zh_TW.isl",)),
    "en": InstallerLanguage("English", "NekoPlayer Installer", "Choose your language", "Next", ()),
    "ja": InstallerLanguage("日本語", "NekoPlayer インストーラー", "言語を選択してください", "次へ",
                            (r"compiler:Languages\Japanese.isl",)),
}
# Setup falls back to the first one when Windows is in none of these languages.
INSTALLER_FALLBACK = "en"


def installer_languages():
    def files(language):
        ours = [name if name.startswith("compiler:") else str(INSTALLER_FILES / name) for name in language.messages]
        return ",".join(["compiler:Default.isl", *ours])

    order = sorted(INSTALLER_LANGUAGES, key=lambda code: code != INSTALLER_FALLBACK)
    return "".join(f'Name: "{code}"; MessagesFile: "{files(INSTALLER_LANGUAGES[code])}"\n' for code in order)


def installer_titles(version):
    return "".join(f"{code}.SetupAppTitle={language.title}\n{code}.SetupWindowTitle={language.title} v{version}\n"
                   for code, language in INSTALLER_LANGUAGES.items())


def installer_code(version):
    def quoted(value):
        return "'" + value.replace("'", "''") + "'"

    calls = "".join("  AddLanguage(" + ", ".join(map(quoted, (
        code, language.name, f"{language.title} v{version}", language.question, language.proceed))) + ");\n"
        for code, language in INSTALLER_LANGUAGES.items())
    source = (INSTALLER_FILES / "language_page.pas").read_text(encoding="utf-8")
    return source.replace("@ADD_LANGUAGES@", f"procedure AddLanguages;\nbegin\n{calls}end;")


def windows_installer_script(target, payload, output):
    version = release_version()
    arch = INSTALLER_ARCHITECTURES[target]
    install_mode = "" if target == "windows-x86" else f"\nArchitecturesInstallIn64BitMode={arch}"
    return rf'''[Setup]
AppId=NekoPlayer
AppName=NekoPlayer
AppVersion={version}
AppPublisher=H2Omeow
AppPublisherURL={HOMEPAGE}
DefaultDirName={{localappdata}}\Programs\NekoPlayer
DefaultGroupName=NekoPlayer
PrivilegesRequired=lowest
ArchitecturesAllowed={arch}{install_mode}
OutputDir={output}
OutputBaseFilename=NekoPlayer-v{version}-{target}-setup
SetupIconFile={ROOT / "windows/runner/resources/app_icon.ico"}
UninstallDisplayIcon={{app}}\NekoPlayer.exe
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern
; The page in [Code] asks for the language.
ShowLanguageDialog=no
[Languages]
{installer_languages()}[Messages]
{installer_titles(version)}[Tasks]
Name: "desktopicon"; Description: "{{cm:CreateDesktopIcon}}"; Flags: unchecked
[Files]
Source: "{payload}\*"; DestDir: "{{app}}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{{group}}\NekoPlayer"; Filename: "{{app}}\NekoPlayer.exe"
Name: "{{autodesktop}}\NekoPlayer"; Filename: "{{app}}\NekoPlayer.exe"; Tasks: desktopicon
[INI]
Filename: "{{app}}\installer.ini"; Section: "NekoPlayer"; Key: "Language"; String: "{{language}}"; Check: LanguageWasChosen
[Registry]
Root: HKCU; Subkey: "Software\Classes\nekoplayer"; ValueType: string; ValueName: ""; ValueData: "URL:NekoPlayer protocol"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\nekoplayer"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\nekoplayer\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{{app}}\NekoPlayer.exe,0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\nekoplayer\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{{app}}\NekoPlayer.exe"" ""%1"""; Flags: uninsdeletekey
[Run]
Filename: "{{app}}\NekoPlayer.exe"; Description: "{{cm:LaunchProgram,NekoPlayer}}"; Flags: nowait postinstall skipifsilent
; In-app updates run Setup with /SILENT /relaunch=1 and expect the new version to open.
Filename: "{{app}}\NekoPlayer.exe"; Flags: nowait; Check: RelaunchAfterUpdate
[UninstallDelete]
Type: files; Name: "{{app}}\installer.ini"
[Code]
{installer_code(version)}'''


def stage_windows_runtime(target, redist, payload):
    arch = target.split("-")[1]
    libraries = {
        library.name.lower(): library
        for library in sorted((redist / arch).glob("Microsoft.VC*.CRT/*.dll"))
        if architecture(library) == TARGETS[target]
    }
    required = {"msvcp140.dll", "vcruntime140.dll"}
    if not required <= libraries.keys():
        raise ValueError(f"Native Visual C++ runtime redistributables are missing: {required - libraries.keys()}")
    for library in libraries.values():
        shutil.copy2(library, payload / library.name)
    for binary in payload.rglob("*"):
        if binary.suffix.lower() not in (".dll", ".exe"):
            continue
        output = subprocess.run(["dumpbin.exe", "/nologo", "/dependents", str(binary)],
                                check=True, capture_output=True, text=True, errors="replace").stdout
        dependencies = set(re.findall(r"^\s+((?:vcruntime|msvcp|concrt|vccorlib)[\w.-]*\.dll)\s*$",
                                      output.lower(), re.MULTILINE))
        missing = dependencies - libraries.keys()
        if missing:
            raise ValueError(f"{binary.name} requires missing native Visual C++ runtime libraries: {sorted(missing)}")


# Next to NekoPlayer.exe this file turns on the portable mode, see windows/runner/main.cpp.
PORTABLE_NOTE = """NekoPlayer 便携版

双击 NekoPlayer.exe 就能用，不用安装。
设置、登录信息和缓存都放在旁边的 UserData 文件夹里，移动或备份时把整个文件夹一起带走。
登录信息按 Windows 账号加密，换一台电脑或换一个账号后要重新登录。
更新时退出软件，把新版压缩包解压到这里覆盖，UserData 不会动。
删掉这个文件，数据就改放到 Windows 的用户文件夹里，和安装版共用。


NekoPlayer portable

Run NekoPlayer.exe, there is nothing to install.
Settings, sign-ins and caches are kept in the UserData folder next to it. Move or back up the whole folder.
Sign-ins are encrypted for your Windows account; sign in again on another computer or account.
To update, close NekoPlayer and unpack the new archive over this folder. UserData is left alone.
Without this file the data goes to your Windows user folder, shared with the installed version.
"""


def windows_payload(target, bundle, directory):
    payload = stage_bundle(target, bundle, directory)
    if target in ("windows-x64", "windows-arm64"):  # llvm-mingw links the C++ runtime of the others statically
        stage_windows_runtime(target, Path(os.environ["VCToolsRedistDir"]), payload)
    verify_bundle(target, payload, require_decoders=True)
    return payload


def windows_installer(target, payload, output, work):
    source = work / "setup.iss"
    source.write_text(windows_installer_script(target, payload, output), encoding="utf-8-sig")
    run([os.environ["NEKO_ISCC"], source])


def windows_zip(target, payload, output):
    (payload / "portable.txt").write_text(PORTABLE_NOTE, encoding="utf-8-sig", newline="\r\n")
    destination = output / f"NekoPlayer-v{release_version()}-{target}-portable.zip"
    with zipfile.ZipFile(destination, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted(payload.rglob("*")):
            if path.is_file():
                archive.write(path, Path("NekoPlayer") / path.relative_to(payload))
    return destination


def windows_packages(target, bundle, output, installer=True):
    with tempfile.TemporaryDirectory(prefix="nekoplayer-package-") as temporary:
        payload = windows_payload(target, bundle, Path(temporary) / "NekoPlayer")
        if installer and target in INSTALLER_ARCHITECTURES:
            windows_installer(target, payload, output, Path(temporary))
        windows_zip(target, payload, output)


# What lib/update/hotfix.dart accepts.
ELF_MACHINES = {name.split("-")[1]: machine for name, (kind, machine) in TARGETS.items() if kind == "elf"}
PATCH_LIMIT = 64 * 1024 * 1024
PATCH_LIBRARY_LIMIT = 160 * 1024 * 1024


def hotfix_patch(target, bundle, output):
    """For a fix release: the compiled Dart code, which an installed copy can load instead of its own.

    The same code always gives the same file. Returns None where there is nothing to patch.
    """
    version = release_version()
    if "-fix" not in version or target in JIT_TARGETS:
        return None
    library = bundle / ("lib/libapp.so" if target.startswith("linux-") else "data/app.so")
    # An ELF file on Windows, too.
    if architecture(library) != ("elf", ELF_MACHINES[target.split("-")[1]]):
        raise ValueError(f"{library} was not compiled for {target}")
    if library.stat().st_size > PATCH_LIBRARY_LIMIT:
        raise ValueError(f"{library} is larger than the app accepts")
    destination = output / f"NekoPlayer-v{version}-{target}.patch"
    with destination.open("wb") as raw, gzip.GzipFile(filename="", mode="wb", compresslevel=9, fileobj=raw, mtime=0) as packed:
        with library.open("rb") as source:
            shutil.copyfileobj(source, packed)
    if destination.stat().st_size > PATCH_LIMIT:
        raise ValueError(f"{destination.name} is larger than the app accepts")
    return destination


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("target", choices=TARGETS)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=ROOT / "build/dist")
    parser.add_argument("--no-installer", action="store_true",
                        help="Windows only: just the portable ZIP, which needs no Windows to make")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if args.target.startswith("linux-"):
        linux_packages(args.target, args.bundle.resolve(), output)
    else:
        windows_packages(args.target, args.bundle.resolve(), output, installer=not args.no_installer)
    hotfix_patch(args.target, args.bundle.resolve(), output)


if __name__ == "__main__":
    main()
