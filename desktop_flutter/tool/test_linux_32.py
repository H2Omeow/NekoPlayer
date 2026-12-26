import hashlib
import io
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest import mock

import build_linux_32 as tool
import linux_sysroot as sysroot


INDEX = """Package: libgtk-3-dev
Depends: libgtk-3-0 (= 3.22.30), libgl-dev | libgl1-mesa-dev, python3:any, libc-dev
Filename: pool/main/g/gtk.deb

Package: libgtk-3-0
Filename: pool/main/g/gtk0.deb

Package: libgl1-mesa-dev
Filename: pool/main/m/gl.deb

Package: libc6-dev
Provides: libc-dev
Depends: libgtk-3-0
Filename: pool/main/g/libc.deb

Package: python3
Filename: pool/main/p/python3.deb
"""


def deb(entries):
    """A .deb file whose data archive has the given files, and links given as tuples."""
    contents = io.BytesIO()
    with tarfile.open(fileobj=contents, mode="w:xz") as archive:
        for name, value in entries.items():
            member = tarfile.TarInfo(name)
            if isinstance(value, tuple):
                member.type, member.linkname = tarfile.SYMTYPE, value[0]
                archive.addfile(member)
            else:
                member.size = len(value)
                archive.addfile(member, io.BytesIO(value))
    package = b"!<arch>\n"
    for name, data in (("debian-binary", b"2.0\n"), ("control.tar.xz", b"odd"), ("data.tar.xz", contents.getvalue())):
        package += f"{name:<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(data):<10}`\n".encode() + data + b"\n" * (len(data) % 2)
    return package


class Linux32Test(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def test_registrant_uses_the_header_and_class_names(self):
        text = tool.registrant([("media_kit_video", Path("x"), "MediaKitVideoPlugin")])
        self.assertIn("#include <media_kit_video/media_kit_video_plugin.h>", text)
        self.assertIn('get_registrar_for_plugin(registry, "MediaKitVideoPlugin")', text)
        self.assertIn("media_kit_video_plugin_register_with_registrar(media_kit_video_registrar);", text)

    def test_resolves_alternatives_and_virtual_packages_without_programs(self):
        packages, provided = sysroot.parse_index(INDEX)
        selected = sysroot.resolve(packages, provided, ["libgtk-3-dev"])
        self.assertEqual(list(selected), ["libc6-dev", "libgl1-mesa-dev", "libgtk-3-0", "libgtk-3-dev"])
        with self.assertRaisesRegex(ValueError, "no package missing"):
            sysroot.resolve(packages, provided, ["missing"])

    def unpack(self, entries):
        with tarfile.open(fileobj=io.BytesIO(sysroot.archive_member(self.package(entries), "data.tar"))) as contents:
            contents.extractall(self.root / "out", filter=sysroot.sysroot_filter)

    def package(self, entries):
        path = self.root / "package.deb"
        path.write_bytes(deb(entries))
        return path

    def test_absolute_links_stay_inside_the_sysroot(self):
        self.unpack({
            "./lib/arm-linux-gnueabihf/libdl.so.2": b"library",
            "./usr/lib/arm-linux-gnueabihf/libdl.so": ("/lib/arm-linux-gnueabihf/libdl.so.2",),
            "./usr/bin/program": b"not needed",
        })
        link = self.root / "out/usr/lib/arm-linux-gnueabihf/libdl.so"
        self.assertEqual(link.readlink().as_posix(), "../../../lib/arm-linux-gnueabihf/libdl.so.2")
        self.assertEqual(link.read_bytes(), b"library")
        self.assertFalse((self.root / "out/usr/bin").exists())

    def test_refuses_links_that_leave_the_sysroot(self):
        with self.assertRaises(tarfile.FilterError):
            self.unpack({"./usr/lib/libevil.so": ("../../../../../etc/passwd",)})

    def test_refuses_a_package_that_does_not_match_the_index(self):
        def write(url, destination, timeout):
            Path(destination).write_bytes(b"tampered")
        with mock.patch.object(sysroot, "fetch", side_effect=write), self.assertRaisesRegex(ValueError, "Checksum mismatch"):
            sysroot.download("http://example.invalid/a.deb", self.root / "a.deb", hashlib.sha256(b"original").hexdigest())
        self.assertFalse((self.root / "a.deb").exists())


if __name__ == "__main__":
    unittest.main()
