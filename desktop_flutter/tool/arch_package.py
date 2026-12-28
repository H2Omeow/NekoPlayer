"""Writes a package for pacman (Arch Linux and relatives) from a tree with /usr in it, without makepkg."""
import gzip
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
import tarfile
import time


ARCHITECTURES = {"linux-x64": "x86_64", "linux-arm64": "aarch64", "linux-x86": "i686", "linux-arm": "armv7h"}
DEPENDS = ("gtk3", "mpv", "libsecret", "libepoxy", "libglvnd", "gnutls", "gtk-layer-shell", "libayatana-appindicator")
OPTIONAL = ("webkit2gtk-4.1: embedded dynamic lyrics",)
INSTALL_SCRIPT = """post_install() {
  update-desktop-database -q /usr/share/applications 2>/dev/null || true
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
  xdg-mime default top.nekoh2o.nekoplayer_desktop.desktop x-scheme-handler/nekoplayer 2>/dev/null || true
}

post_upgrade() {
  post_install
}
"""


def arch_version(version):
    """pacman sorts letters directly after a number before the release itself, and a further number after it."""
    base, _, suffix = version.partition("-")
    if not suffix:
        return base
    kind, number = re.fullmatch(r"(pre|fix)(?:\.(\d+))?", suffix).groups()
    return f"{base}pre{number or 1}" if kind == "pre" else f"{base}.{number or 1}"


def entries(root):
    """Everything below root, parents first."""
    return sorted(root.rglob("*"), key=lambda path: path.relative_to(root).as_posix().encode())


def package_information(name, version, architecture, description, url, tree, built):
    size = sum(path.lstat().st_size for path in entries(tree) if path.is_file() and not path.is_symlink())
    lines = [
        ("pkgname", name), ("pkgbase", name), ("xdata", "pkgtype=pkg"), ("pkgver", f"{arch_version(version)}-1"),
        ("pkgdesc", description), ("url", url), ("builddate", built), ("packager", "H2Omeow"), ("size", size),
        ("arch", architecture), ("license", "LicenseRef-NekoPlayer"),
        # The PKGBUILD in linux/packaging/arch installs the same files.
        ("conflict", "nekoplayer-bin"), ("replaces", "nekoplayer-bin"),
        *(("depend", value) for value in DEPENDS), *(("optdepend", value) for value in OPTIONAL),
    ]
    return "".join(f"{key} = {value}\n" for key, value in lines)


def escaped(path):
    """mtree writes everything but plain printable characters as octal numbers."""
    return "".join(chr(byte) if 0x21 <= byte <= 0x7E and chr(byte) not in "#\\=*?[" else f"\\{byte:03o}"
                   for byte in path.encode())


def mtree(root, paths):
    lines = ["#mtree", "/set type=file uid=0 gid=0 mode=644"]
    for path in paths:
        info = path.lstat()
        fields = [f"./{escaped(path.relative_to(root).as_posix())}", f"time={int(info.st_mtime)}.0"]
        if path.is_symlink():
            fields += ["mode=777", "type=link", "link=" + escaped(os.readlink(path))]
        elif path.is_dir():
            fields += [f"mode={stat.S_IMODE(info.st_mode):o}", "type=dir"]
        else:
            with path.open("rb") as stream:
                digest = hashlib.file_digest(stream, "sha256").hexdigest()
            fields += [f"mode={stat.S_IMODE(info.st_mode):o}", f"size={info.st_size}", f"sha256digest={digest}"]
        lines.append(" ".join(fields))
    return "\n".join(lines) + "\n"


def owned_by_root(member):
    member.uid = member.gid = 0
    member.uname = member.gname = "root"
    return member


def build(target, tree, destination, *, name, version, description, url, built=None):
    """`tree` holds the files as they are installed; the package's own files are added next to them."""
    built = int(built if built is not None else time.time())
    (tree / ".PKGINFO").write_text(
        package_information(name, version, ARCHITECTURES[target], description, url, tree / "usr", built))
    (tree / ".INSTALL").write_text(INSTALL_SCRIPT)
    for path in (tree / ".PKGINFO", tree / ".INSTALL"):
        path.chmod(0o644)
    paths = entries(tree)
    (tree / ".MTREE").write_bytes(gzip.compress(mtree(tree, paths).encode(), mtime=0))
    with subprocess.Popen(["zstd", "-q", "-f", "-T0", "-16", "-o", str(destination)], stdin=subprocess.PIPE) as packer:
        with tarfile.open(fileobj=packer.stdin, mode="w|", format=tarfile.PAX_FORMAT) as archive:
            for path in [tree / ".MTREE", *paths]:
                archive.add(path, arcname=path.relative_to(tree).as_posix(), recursive=False, filter=owned_by_root)
        packer.stdin.close()
        if packer.wait() != 0:
            raise ValueError("zstd failed")
    return destination
