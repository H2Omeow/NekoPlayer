"""Unpack the headers and libraries of 32-bit Ubuntu 18.04 into a directory, for build_linux_32.py --sysroot.

Programs built against them run on every distribution with glibc 2.27 or newer: Debian 10, Ubuntu 18.04,
Raspberry Pi OS Buster. Nothing is installed or executed, so this needs neither root nor an emulator. The
release pocket of 18.04 never changes, so the package index is pinned by its checksum, and every package is
checked against the index.
"""
import argparse
import hashlib
import io
import lzma
from pathlib import Path
import posixpath
import re
import shutil
import sys
import tarfile

from download import fetch


SOURCES = {
    "linux-arm": ("armhf", "http://ports.ubuntu.com/ubuntu-ports", "defceac48ea878b1ea3fa5ff507625577c17f5f0dd35ed6181037a055f84e728"),
    "linux-x86": ("i386", "http://archive.ubuntu.com/ubuntu", "1110d4904c5f9ae6983b8b1c8ff79861f6866946480c89dca9c7f11946201b38"),
}
# GnuTLS is for build_decoder.py --linux-sysroot.
PACKAGES = ("libc6-dev", "libstdc++-7-dev", "libgtk-3-dev", "libepoxy-dev", "libfontconfig1-dev", "libsecret-1-dev", "libgnutls28-dev")
# Programs, scripts and data that the development packages ask for, but that only matter on a real system.
SKIPPED = re.compile(r"^(python|perl|dpkg|debconf|dconf|dbus|adwaita|humanity|hicolor|ubuntu-mono|systemd|init|glib-networking"
                     r"|ca-certificates|openssl|passwd|adduser|ucf|tar|sed|bash|tzdata|at-spi2-core|shared-mime-info|cpp|gcc-7$|gir1|fonts|icu-devtools|libllvm|libgl1-mesa-dri)"
                     r"|-(bin|bin-dev|data|common|daemon|doc|icon-cache|runtime|utils)$")

CONTENTS = ("lib", "usr/lib", "usr/include", "usr/share/pkgconfig")


def parse_index(text):
    """Packages by name, and the first package that provides each virtual name."""
    packages, provided = {}, {}
    for paragraph in text.split("\n\n"):
        fields = dict(re.findall(r"^([A-Za-z0-9-]+): (.*)$", paragraph, re.MULTILINE))
        name = fields.get("Package")
        if not name or name in packages:
            continue
        packages[name] = fields
        for (virtual,) in alternatives(fields.get("Provides", "")):
            provided.setdefault(virtual, name)
    return packages, provided


def alternatives(field):
    """Depends and Provides fields as lists of names: "a (>= 1), b:any | c" is [["a"], ["b", "c"]]."""
    return [[re.split(r"[ (:]", name.strip())[0] for name in entry.split("|")] for entry in field.split(",") if entry.strip()]


def resolve(packages, provided, wanted):
    selected, queue = {}, [[name] for name in wanted]
    while queue:
        choices = queue.pop()
        name = next((name if name in packages else provided[name] for name in choices if name in packages or name in provided), None)
        if name is None:
            raise ValueError(f"The index has no package {' or '.join(choices)}")
        if name in selected or (SKIPPED.search(name) and name not in wanted):
            continue
        selected[name] = packages[name]
        queue += alternatives(packages[name].get("Pre-Depends", "")) + alternatives(packages[name].get("Depends", ""))
    return dict(sorted(selected.items()))


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def download(url, destination, checksum):
    if not destination.exists():
        fetch(url, destination, timeout=60)
    if sha256(destination) != checksum:
        destination.unlink()
        raise ValueError(f"Checksum mismatch: {url}")
    return destination


def archive_member(package, prefix):
    """The contents of a member of a .deb file, which is an ar archive."""
    data, offset = package.read_bytes(), 8
    if not data.startswith(b"!<arch>\n"):
        raise ValueError(f"{package.name} is not a Debian package")
    while offset + 60 <= len(data):
        name, size = data[offset:offset + 16].decode().strip().rstrip("/"), int(data[offset + 48:offset + 58])
        if name.startswith(prefix):
            return data[offset + 60:offset + 60 + size]
        offset += 60 + size + size % 2
    raise ValueError(f"{package.name} has no {prefix}")


def sysroot_filter(member, destination):
    """Keep what a compiler needs, and turn absolute links into links inside the sysroot.

    Packages have links such as /usr/lib/arm-linux-gnueabihf/libdl.so -> /lib/arm-linux-gnueabihf/libdl.so.2.
    On the build computer that would be another library, or none. data_filter refuses all links that still
    leave the directory.
    """
    name = posixpath.normpath(member.name)
    if not name.startswith(CONTENTS):
        return None
    if member.issym() and member.linkname.startswith("/"):
        member = member.replace(linkname=posixpath.relpath(member.linkname, "/" + posixpath.dirname(name)))
    return tarfile.data_filter(member, destination)


def create(target, destination, cache):
    architecture, mirror, checksum = SOURCES[target]
    cache.mkdir(parents=True, exist_ok=True)
    index = download(f"{mirror}/dists/bionic/main/binary-{architecture}/Packages.xz", cache / f"Packages-{architecture}.xz", checksum)
    selected = resolve(*parse_index(lzma.decompress(index.read_bytes()).decode()), PACKAGES)
    shutil.rmtree(destination, ignore_errors=True)
    destination.mkdir(parents=True)
    for name, fields in selected.items():
        archive = download(f"{mirror}/{fields['Filename']}", cache / fields["Filename"].rsplit("/", 1)[1], fields["SHA256"])
        with tarfile.open(fileobj=io.BytesIO(archive_member(archive, "data.tar"))) as contents:
            contents.extractall(destination, filter=sysroot_filter)
    print(f"Unpacked {len(selected)} packages, {sum(int(fields['Size']) for fields in selected.values()) >> 20} MB, into {destination}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("target", choices=SOURCES)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--cache", type=Path, default=Path(__file__).resolve().parents[1] / "build/sysroot-packages")
    arguments = parser.parse_args()
    try:
        create(arguments.target, arguments.directory.resolve(), arguments.cache.resolve())
    except (OSError, ValueError, tarfile.TarError) as error:
        sys.exit(f"Could not make the sysroot: {error}")


if __name__ == "__main__":
    main()
