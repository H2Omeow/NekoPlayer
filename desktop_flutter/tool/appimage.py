"""Writes an AppImage: a small program that mounts the compressed folder behind it and starts AppRun in there."""
import json
from pathlib import Path
import shutil
import subprocess

from download import fetch_verified


ROOT = Path(__file__).resolve().parents[1]
ARCHITECTURES = {"linux-x64": "x86_64", "linux-arm64": "aarch64", "linux-x86": "i686", "linux-arm": "armhf"}
RUNTIME = json.loads((ROOT / "native/appimage_runtime.json").read_text(encoding="utf-8"))


def runtime(target, directory):
    architecture = ARCHITECTURES[target]
    directory.mkdir(parents=True, exist_ok=True)
    return fetch_verified(RUNTIME["url"].format(architecture=architecture),
                          directory / f"appimage-runtime-{architecture}", RUNTIME["sha256"][architecture])


def application_folder(tree, launcher, folder):
    """`tree` holds /usr as in the other packages."""
    shutil.copytree(tree / "usr", folder / "usr", symlinks=True)
    # The system's own menu entry would start a program that is not there; the launcher makes one that works.
    entry = next((folder / "usr/share/applications").glob("*.desktop"))
    shutil.copy2(entry, folder / entry.name)
    shutil.copy2(next((folder / "usr/share/icons").rglob("nekoplayer.png")), folder / "nekoplayer.png")
    (folder / ".DirIcon").symlink_to("nekoplayer.png")
    (folder / "AppRun").write_text(launcher)
    (folder / "AppRun").chmod(0o755)
    return folder


def build(target, tree, launcher, destination, work, runtime_file=None):
    folder = application_folder(tree, launcher, work / "AppDir")
    image = work / "content.squashfs"
    subprocess.run(["mksquashfs", str(folder), str(image), "-root-owned", "-noappend", "-quiet", "-no-progress",
                    "-comp", "zstd", "-Xcompression-level", "19", "-b", "256K"], check=True)
    program = Path(runtime_file or runtime(target, ROOT / "build/appimage")).read_bytes()
    if program[:4] != b"\x7fELF" or program[8:11] != b"AI\x02":
        raise ValueError("Not an AppImage runtime")
    with destination.open("wb") as output, image.open("rb") as content:
        output.write(program)
        shutil.copyfileobj(content, output)
    destination.chmod(0o755)
    return destination
