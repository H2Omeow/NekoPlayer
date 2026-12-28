import contextlib
import gzip
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock
from zipfile import ZIP_STORED, ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import android_patch
import plan


class PlanTest(unittest.TestCase):
    def test_only_older_versions_with_the_same_number(self):
        tags = ['v2.0.0', 'v3.0.0-pre', 'v3.0.0', 'v3.0.0-fix', 'v3.0.0-fix.2', 'v3.0.0-fix.10', 'v3.0.1', 'android4.4-v3.0.0', 'vx']
        self.assertEqual(plan.bases('3.0.0-fix.10', tags), ['3.0.0', '3.0.0-fix', '3.0.0-fix.2'])
        self.assertEqual(plan.bases('3.0.0-fix', tags), ['3.0.0'])
        self.assertEqual(plan.bases('3.0.0', tags), [])
        self.assertEqual(plan.bases('3.0.1', tags), [])
        self.assertEqual(plan.bases('3.0.1-pre', tags), [])

    def test_code_can_be_patched_everything_else_cannot(self):
        code = ['app/src/main/java/a/B.kt', 'app/src/main/assets/i18n/en.json', 'desktop_flutter/lib/main.dart', 'i18n/catalog.json',
                'docs/RELEASE_v3.0.0-fix.md', 'app/version.properties', 'desktop_flutter/lib/i18n/string_tables.g.dart']
        self.assertEqual(plan.blocking('android', code), [])
        self.assertEqual(plan.blocking('desktop', code), [])
        for path in ('app/src/main/res/values/strings.xml', 'app/src/main/AndroidManifest.xml', 'app/src/main/cpp/a.cpp', 'native_audio/a.h',
                     'app/build.gradle.kts', 'gradle/libs.versions.toml', 'native_plugins/vm.cpp', 'shared_assets/assets/frames/a.webp',
                     'something/new.txt'):
            self.assertEqual(plan.blocking('android', [path]), [path])
        for path in ('desktop_flutter/windows/runner/main.cpp', 'desktop_flutter/linux/CMakeLists.txt', 'desktop_flutter/pubspec.lock',
                     'desktop_flutter/pubspec.yaml', 'shared_assets/assets/music_plugins/runtime.js', 'desktop_flutter/assets/gbk.bin', 'desktop_flutter/native/listen.cpp',
                     'desktop_flutter/tool/package_release.py', 'native_plugins/vm.cpp', 'native_audio/a.h', '.github/workflows/flutter-desktop.yml'):
            self.assertEqual(plan.blocking('desktop', [path]), [path])

    def test_index_lists_what_is_there_and_drops_the_rest(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            for target in ('android', 'windows-x64', 'linux-arm'):
                (folder / f'NekoPlayer-v3.0.0-fix.2-{target}.patch').write_bytes(target.encode())
            (folder / 'NekoPlayer-v3.0.0-fix.2-android.patch.from').write_text('3.0.0-fix\n')
            names = plan.write_index('3.0.0-fix.2', folder, {'android': ['3.0.0', '3.0.0-fix'], 'desktop': ['3.0.0']})
            index = json.loads((folder / 'hotfix.json').read_text())
            self.assertEqual(index['version'], '3.0.0-fix.2')
            self.assertEqual(index['android']['from'], ['3.0.0-fix'])
            self.assertEqual(index['linux-arm'] | {'sha256': ''}, {'from': ['3.0.0'], 'name': 'NekoPlayer-v3.0.0-fix.2-linux-arm.patch', 'size': 9, 'sha256': ''})
            self.assertEqual(names, {path.name for path in folder.iterdir()})
            self.assertEqual(plan.write_index('3.0.0-fix.2', folder, {'android': [], 'desktop': []}), set())
            self.assertEqual([path.name for path in folder.glob('*.patch')], [])

    def test_a_normal_release_has_no_index(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(plan.write_index('3.0.1', folder, {'android': [], 'desktop': []}), set())
            self.assertEqual(list(Path(folder).iterdir()), [])


class AndroidPatchTest(unittest.TestCase):
    FILES = {'AndroidManifest.xml': b'm', 'resources.arsc': b'ids', 'classes.dex': b'old', 'res/a.xml': b'a', 'lib/x86/a.so': b'so',
             'assets/i18n/en.json': b'{}', 'assets/fonts/big.otf': b'font', 'META-INF/CERT.RSA': b'sig', 'META-INF/services/x': b's'}

    def apk(self, folder, name, **changes):
        path = Path(folder) / name
        with ZipFile(path, 'w') as out:
            for entry, data in {**self.FILES, **{key.replace('__', '/').replace('_dot_', '.'): value for key, value in changes.items()}}.items():
                out.writestr(entry, data)
        return path

    def build(self, folder, new, **bases):
        target = Path(folder) / 'out.patch'
        with mock.patch.object(android_patch, 'manifest', lambda path: ZipFile(path).read('AndroidManifest.xml')), \
                mock.patch.object(android_patch, 'sign', lambda source, out: out.write_bytes(source.read_bytes())), \
                contextlib.redirect_stderr(io.StringIO()) as log, contextlib.redirect_stdout(io.StringIO()):
            android_patch.main(str(new), str(target), *(f'{name}={path}' for name, path in bases.items()))
        return target, log.getvalue()

    def test_patch_has_the_code_and_only_changed_assets(self):
        with tempfile.TemporaryDirectory() as folder:
            new = self.apk(folder, 'new', classes_dot_dex=b'new', assets__i18n__en_dot_json=b'{1}')
            target, _ = self.build(folder, new, one=self.apk(folder, 'one'), two=self.apk(folder, 'two'))
            with ZipFile(io.BytesIO(gzip.decompress(target.read_bytes()))) as patch:
                self.assertEqual(set(patch.namelist()), {'AndroidManifest.xml', 'resources.arsc', 'classes.dex', 'assets/i18n/en.json',
                                                         'META-INF/services/x', 'hotfix-from'})
                self.assertEqual(patch.read('classes.dex'), b'new')
                self.assertEqual(patch.getinfo('classes.dex').compress_type, ZIP_STORED)
                self.assertEqual(patch.read('hotfix-from'), b'one\ntwo\n')
            self.assertEqual((Path(folder) / 'out.patch.from').read_text(), 'one\ntwo\n')

    def test_versions_with_other_resources_are_left_out(self):
        with tempfile.TemporaryDirectory() as folder:
            new = self.apk(folder, 'new', classes_dot_dex=b'new')
            bad = {'ids': self.apk(folder, 'ids', resources_dot_arsc=b'other'), 'icon': self.apk(folder, 'icon', res__a_dot_xml=b'b'),
                   'lib': self.apk(folder, 'lib', lib__x86__b_dot_so=b''), 'manifest': self.apk(folder, 'manifest', AndroidManifest_dot_xml=b'n')}
            target, log = self.build(folder, new, good=self.apk(folder, 'good'), **bad)
            with ZipFile(io.BytesIO(gzip.decompress(target.read_bytes()))) as patch:
                self.assertEqual(patch.read('hotfix-from'), b'good\n')
            for name in bad:
                self.assertIn(f'{name} needs a full install', log)
            target.unlink()
            target, _ = self.build(folder, new, **bad)
            self.assertFalse(target.exists())


if __name__ == '__main__':
    unittest.main()
